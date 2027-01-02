import LocalAuthentication
import Security
import SwiftUI

/// What the phone knows its owner by, if it knows any such thing.
var knownBy: String? {
    let context = LAContext()
    // Asked for the answer only: the kind is known after it.
    _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    return switch context.biometryType {
    case .faceID: "Face ID"
    case .touchID: "Touch ID"
    default: nil
    }
}

private extension LAError {
    /// The person has given it up, or something has come over the question: nothing to say about that.
    nonisolated var turnedDown: Bool { [.userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed].contains(code) }
}

extension Latch {
    /// The password lies in the keychain of this phone, and no copy of it leaves it. The secure chip gives it out only after the
    /// face or the finger, and destroys it as soon as another one is added to the phone or the passcode is taken off.
    static let keychain = Latch(
        has: { name in
            let silent = LAContext()
            silent.interactionNotAllowed = true
            return [errSecSuccess, errSecInteractionNotAllowed].contains(SecItemCopyMatching(item(name, [kSecUseAuthenticationContext: silent]), nil))
        },
        keep: { name, password in
            SecItemDelete(item(name))
            // Seen once by the one who turns it on: that it works, and that the program may.
            let context: LAContext
            switch await confirmed() {
            case .success(let now): context = now
            case .failure(let error): return error.turnedDown ? .refused : error.code == .biometryLockout ? .tired : .barred
            }
            guard let guarded = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { return .barred }
            var secret = Data(password.utf8)
            defer { secret.resetBytes(in: 0..<secret.count) }
            return SecItemAdd(item(name, [kSecValueData: secret, kSecAttrAccessControl: guarded, kSecUseAuthenticationContext: context]), nil) == errSecSuccess ? .kept : .barred
        },
        read: { name in
            let context: LAContext
            switch await confirmed() {
            case .success(let now): context = now
            // No face and no finger is known to the phone any more: with the last one the password has gone too.
            case .failure(let error) where error.code == .biometryNotEnrolled: return .lost
            case .failure(let error) where error.turnedDown: return .refused
            case .failure(let error) where error.code == .biometryLockout: return .tired
            // Forbidden to us in the settings of the phone.
            case .failure: return .barred
            }
            var found: CFTypeRef?
            switch SecItemCopyMatching(item(name, [kSecReturnData: true, kSecUseAuthenticationContext: context]), &found) {
            case errSecSuccess: return (found as? Data).flatMap { String(data: $0, encoding: .utf8) }.map(Found.password) ?? .lost
            case errSecItemNotFound, errSecAuthFailed: return .lost
            default: return .refused
            }
        },
        forget: { name in SecItemDelete(item(name)) }
    )

    private static func item(_ name: String, _ more: [CFString: Any] = [:]) -> CFDictionary {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "latch", kSecAttrAccount: name].merging(more) { $1 } as CFDictionary
    }

    /// The dialog of the system.
    private static func confirmed() async -> Result<LAContext, LAError> {
        let context = LAContext()
        context.localizedFallbackTitle = said("by_password")
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: said("latch_ask")) ? .success(context) : .failure(LAError(.authenticationFailed))
        } catch {
            return .failure(error as? LAError ?? LAError(.authenticationFailed))
        }
    }
}

/// Opens by itself, once after each time the program was away.
private struct Opens: ViewModifier {
    let over: Bool
    let work: () -> Void
    @Environment(Core.self) private var core
    @State private var asked: Int?

    func body(content: Self.Content) -> some View {
        // Either the page of the entrance or the lock over an open database: the other one may lie under it or be leaving.
        content.onChange(of: core.latched && (core.session != nil) == over && core.hidden == over && !core.covered && !core.taken && !core.byHand && !core.entering && !core.asking && core.checking == 0, initial: true) { _, may in
            guard may, asked != core.departures else { return }
            asked = core.departures
            work()
        }
    }
}

extension View {
    /// `over`: the lock over an open database, otherwise the page of the entrance.
    func opensByItself(over: Bool, _ work: @escaping () -> Void) -> some View { modifier(Opens(over: over, work: work)) }
}

/// Opening with the face or the finger. To keep the password, it has to be entered once more.
struct Fastening: View {
    let duress: Bool
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var trouble = ""
    @State private var busy = false
    @FocusState private var at: Int?

    var body: some View {
        let by = knownBy ?? "Face ID"
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: by == "Touch ID" ? "touchid" : "faceid").font(.system(size: 64)).foregroundStyle(Ink.primary).symbolEffect(.bounce, value: busy).accessibilityHidden(true)
                    Text(said("latch_password", by)).foregroundStyle(Ink.faint).multilineTextAlignment(.center)
                    if duress { Warning(said("latch_duress", by)) }
                    Secret(said("password"), $password, $at, done: keep)
                    if !trouble.isEmpty { Wrong(trouble) }
                    Main(said("save"), busy: busy, enabled: !password.isEmpty, action: keep)
                }
                .padding(24)
            }
            .page(said("latch", by))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() }.disabled(busy) } }
        }
        .interactiveDismissDisabled(busy)
        .presentationDetents([.medium, .large])
        // Whoever comes back is not told of a mistake that was made before.
        .onChange(of: core.covered) { if core.covered { (password, trouble) = ("", "") } }
    }

    private func keep() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        Task {
            // Taken once: the field may be edited while it is being checked.
            let (typed, before) = (password, core.departures)
            let answer = await core.ask(typed) { try $0.checkPassword(password: $1) }
            if case .wrong(let what) = answer, before == core.departures { trouble = what }
            // Left meanwhile, our question would meet that of the curtain. The sheet is still here for another attempt.
            if answer == .done, !core.closed {
                switch await core.fasten(typed) {
                case .kept:
                    // It is turned on for the sake of the question at the entrance.
                    if core.settings.askAfter < 0 { core.settings.askAfter = 0 }
                    dismiss()
                case .barred:
                    core.say(said("latch_none", knownBy ?? "Face ID"))
                    dismiss()
                case .tired:
                    core.say(said("latch_tired", knownBy ?? "Face ID"))
                    dismiss()
                // Turned down by the person, who may press once more.
                case .refused: break
                }
            }
            busy = false
        }
    }
}

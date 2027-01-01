import SwiftUI

@main
struct PwngerApp: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            Root().environment(delegate.core).tint(Ink.primary)
        }
    }
}

@MainActor
final class Delegate: NSObject, UIApplicationDelegate {
    let core = Core()
    private lazy var shade = Shade(core)

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        core.grace = { stop in
            var task = UIBackgroundTaskIdentifier.invalid
            let giveBack: @MainActor () -> Void = {
                application.endBackgroundTask(task)
                task = .invalid
            }
            task = application.beginBackgroundTask {
                stop()
                giveBack()
            }
            return giveBack
        }
        shade.watch()
        return true
    }

    /// The keyboards of other programs see every letter that is typed.
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier point: UIApplication.ExtensionPointIdentifier) -> Bool {
        point != .keyboard
    }
}

/// A window above everything else, sheets and menus too: the cover for the pictures of the system and the lock of the messages.
@MainActor
private final class Shade {
    private let core: Core
    private var window: UIWindow?

    init(_ core: Core) { self.core = core }

    func watch() {
        let center = NotificationCenter.default
        // Not with the phase of the scene that SwiftUI tells: it comes a turn later, and the system may have taken its picture.
        center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.change(note.object) { $0.cover() } }
        }
        center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.change(note.object) { $0.leave() } }
        }
        center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.change(note.object) { $0.comeBack() } }
        }
    }

    private func change(_ scene: Any?, _ what: (Core) -> Void) {
        what(core)
        guard let scene = scene as? UIWindowScene else { return }
        if window == nil {
            let host = UIHostingController(rootView: Curtain().environment(core).tint(Ink.primary))
            host.view.backgroundColor = .clear
            let new = Veiling(windowScene: scene)
            new.rootViewController = host
            new.windowLevel = .alert + 1
            new.isHidden = false
            window = new
        }
        // Before this turn ends, not with the next frame.
        window?.layoutIfNeeded()
    }
}

/// Lets the touches through where the curtain shows nothing.
private final class Veiling: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === rootViewController?.view ? nil : hit
    }
}

/// Covers the messages while the program is not in front, while the screen is being recorded and until the password is typed.
/// The database under it is open.
struct Curtain: View {
    @Environment(Core.self) private var core
    @Environment(\.isSceneCaptured) private var captured
    @State private var password = ""
    @State private var trouble = ""
    @State private var busy = false

    private var taken: Bool { captured && core.settings.noShots && core.session != nil }

    var body: some View {
        ZStack {
            if core.covered || core.hidden || taken {
                Ink.ground.ignoresSafeArea()
                VStack(spacing: 20) {
                    Emblem(mood: busy ? .seeking : .resting).frame(width: 168)
                    if core.hidden, !core.covered {
                        Secret(said("password"), $password, done: open)
                        if !trouble.isEmpty { Wrong(trouble) }
                        Main(said("unlock"), busy: busy, enabled: !password.isEmpty, action: open)
                    } else if taken, !core.covered {
                        Text(said("screen_taken")).font(.headline).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: 420)
                .padding(24)
            }
        }
        // It comes at once and goes softly.
        .animation(core.covered || core.hidden || taken ? nil : .glide, value: core.covered)
        .onChange(of: core.covered) { (password, trouble) = ("", "") }
    }

    private func open() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        Task {
            trouble = await core.uncover(password) ?? ""
            if trouble.isEmpty { password = "" }
            busy = false
        }
    }
}

struct Root: View {
    @Environment(Core.self) private var core

    var body: some View {
        ZStack {
            Ink.ground.ignoresSafeArea()
            if core.session == nil {
                StartPage().transition(.opacity.combined(with: .scale(scale: 1.04)))
            } else {
                Inside().transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.glide, value: core.session == nil)
        .overlay(alignment: .top) { Notice(text: core.notice) }
        .onOpenURL { link in
            core.arrived = link.absoluteString
            if core.session != nil { core.go(.open) }
        }
    }
}

/// What the program has to say, for a few seconds.
private struct Notice: View {
    let text: String?

    var body: some View {
        ZStack {
            if let text {
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(text)
            }
        }
        .animation(.leap, value: text)
        .onChange(of: text) { if let text { AccessibilityNotification.Announcement(text).post() } }
    }
}

private struct Inside: View {
    @Environment(Core.self) private var core
    @Namespace private var space

    var body: some View {
        @Bindable var core = core
        NavigationStack(path: $core.pages) {
            HomePage(space: space).navigationDestination(for: Page.self) { page in
                switch page {
                case .chat(let id, let at): ChatPage(id: id, at: at)
                case .about(let id): AboutPage(id: id)
                case .invite: InvitePage()
                case .open: OpenPage()
                case .newGroup: NewGroupPage()
                case .newChannel: NewChannelPage()
                case .link: LinkPage().navigationTransition(.zoom(sourceID: HomePage.beacon, in: space))
                case .network: NetworkPage()
                case .settings: SettingsPage()
                case .profile: ProfilePage()
                case .password: PasswordPage()
                case .duress: DuressPage()
                case .words: WordsPage()
                }
            }
        }
        .fullScreenCover(isPresented: Binding { core.fresh != nil } set: { if !$0 { core.fresh = nil } }) { FreshWords() }
        .task { if core.arrived != nil { core.go(.open) } }
    }
}

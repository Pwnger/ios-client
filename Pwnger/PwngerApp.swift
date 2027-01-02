import SwiftUI

@main
struct PwngerApp: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            // The writing tools would read the 24 words and the passwords that are shown.
            Root().environment(delegate.core).environment(delegate.player).environment(delegate.cinema).tint(Ink.primary).writingToolsBehavior(.disabled)
        }
    }
}

@MainActor
final class Delegate: NSObject, UIApplicationDelegate {
    #if DEBUG
    /// The tests begin anew every time.
    let core = ProcessInfo.processInfo.environment["PWNGER_FOLDER"].map { Core(folder: URL(filePath: $0, directoryHint: .isDirectory)) } ?? Core()
    #else
    let core = Core()
    #endif
    private(set) lazy var player = Player(core)
    private(set) lazy var cinema = Cinema(core, player)
    private lazy var shade = Shade(core)

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        core.grace = { stop in
            var task = UIBackgroundTaskIdentifier.invalid
            let giveBack: @MainActor () -> Void = {
                if task != .invalid { application.endBackgroundTask(task) }
                task = .invalid
            }
            task = application.beginBackgroundTask {
                stop()
                giveBack()
            }
            return giveBack
        }
        core.studio.listen = Microphone.open
        core.studio.film = { Filmer() }
        core.studio.press = Press.make
        core.latch = .keychain
        #if DEBUG
        // The machines of the tests have no microphone.
        if ProcessInfo.processInfo.environment["PWNGER_TONE"] != nil { core.studio.listen = tone }
        #endif
        // The end of the program may have broken off a save or a choice.
        Core.setAside()
        Core.clean()
        shade.watch()
        return true
    }

    /// The keyboards of other programs see every letter that is typed.
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier point: UIApplication.ExtensionPointIdentifier) -> Bool {
        point != .keyboard
    }
}

#if DEBUG
/// Something like speech, without end.
nonisolated private func tone() async -> Hearing? {
    let (pieces, into) = AsyncStream<Data>.makeStream()
    let work = Task {
        for at in 0... {
            let piece = (0..<Sound.step).map { i in
                let time = Double(at * Sound.step + i) / Double(Sound.rate)
                return Int16(12_000 * sin(time * 1100) * pow(sin(time * 5.3), 2) * (0.6 + 0.4 * sin(time * 1.7)))
            }
            into.yield(piece.withUnsafeBytes { Data($0) })
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return into.finish() }
        }
    }
    return Hearing(pieces: pieces) { work.cancel() }
}
#endif

/// A window above everything else, sheets and menus too: the cover for the pictures of the system and the lock of the messages.
@MainActor
private final class Shade: NSObject {
    private let core: Core
    private var window: UIWindow?

    init(_ core: Core) { self.core = core }

    func watch() {
        let center = NotificationCenter.default
        // Not with the phase of the scene that SwiftUI tells: it comes a turn later, and the system may have taken its picture.
        center.addObserver(self, selector: #selector(cover), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(leave), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(comeBack), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(part), name: UIScene.didDisconnectNotification, object: nil)
    }

    @objc private func cover(_ note: Notification) { change(note.object) { $0.cover() } }

    @objc private func leave(_ note: Notification) {
        // The keyboard would come back before the lock does, and the password would be typed into a letter.
        if let scene = note.object as? UIWindowScene { scene.windows.forEach { $0.endEditing(true) } }
        change(note.object) { $0.leave() }
    }

    @objc private func comeBack(_ note: Notification) { change(note.object) { $0.comeBack() } }

    /// The system may take a scene away and bring another one while the program lives on.
    @objc private func part(_ note: Notification) {
        if window?.windowScene === note.object as? UIWindowScene { window = nil }
    }

    private func change(_ scene: Any?, _ what: (Core) -> Void) {
        what(core)
        guard let scene = scene as? UIWindowScene else { return }
        if window?.windowScene !== scene {
            let host = UIHostingController(rootView: Curtain().environment(core).tint(Ink.primary).writingToolsBehavior(.disabled))
            host.view.backgroundColor = .clear
            let new = Veiling(windowScene: scene)
            new.core = core
            new.rootViewController = host
            new.windowLevel = .alert + 1
            new.isHidden = false
            window = new
        }
        // Before this turn ends, not with the next frame.
        window?.layoutIfNeeded()
    }
}

/// Lets the touches through while the curtain is open. Closed it takes all of them, and nothing under it can be read aloud.
private final class Veiling: UIWindow {
    weak var core: Core?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        core?.closed == true ? super.hitTest(point, with: event) ?? self : nil
    }

    override var accessibilityViewIsModal: Bool {
        get { core?.closed == true }
        set {}
    }
}

/// Covers the messages while the program is not in front, while the screen is being recorded and until the password is typed.
/// The database under it is open.
struct Curtain: View {
    @Environment(Core.self) private var core
    @Environment(\.isSceneCaptured) private var captured
    @State private var password = ""
    @State private var trouble = ""
    @FocusState private var at: Int?
    @State private var busy = false
    @State private var typing = false

    var body: some View {
        ZStack {
            if core.closed {
                Ink.ground.ignoresSafeArea()
                // With the keyboard open on its side the phone has no room for all of it.
                ScrollView {
                    VStack(spacing: 20) {
                        Emblem(mood: busy ? .seeking : .resting).frame(width: 168)
                        // The one who records would see the password too.
                        if core.covered {
                        } else if core.taken {
                            Text(said("screen_taken")).font(.headline).multilineTextAlignment(.center)
                        } else if core.hidden {
                            if core.latched { Main(said("latch_go", knownBy ?? "Face ID"), busy: busy && !typing, enabled: core.checking == 0 && !core.entering, action: unlatch) }
                            if core.latched, !typing { Quiet(said("by_password")) { typing = true } } else {
                                Secret(said("password"), $password, $at, done: open)
                                Main(said("unlock"), busy: busy, enabled: !password.isEmpty && core.session != nil, action: open)
                            }
                            if !trouble.isEmpty { Wrong(trouble) }
                        }
                    }
                    .frame(maxWidth: 420)
                    .padding(24)
                    .containerRelativeFrame(.horizontal)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // In this window it is above the sheets too.
        .overlay(alignment: .top) { if !core.closed { Notice(text: core.notice) } }
        // It comes at once and goes softly.
        .animation(core.closed ? nil : .glide, value: core.closed)
        // The dialog of the system covers us too, and what came of it has to be seen.
        .onChange(of: core.covered) { if core.covered { (password, trouble) = ("", "") } }
        // An answer may come after the cover and before the program is away.
        .onChange(of: core.departures) { (password, trouble) = ("", "") }
        .onChange(of: core.hidden) { typing = false }
        .background { if core.hidden { Color.clear.opensByItself(over: true, unlatch) } }
        .onChange(of: captured, initial: true) { core.captured = captured }
        // A field under the curtain would still take what is typed.
        .onChange(of: core.taken) { if core.taken { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) } }
    }

    private func unlatch() {
        guard !busy else { return }
        busy = true
        Task {
            trouble = await core.unlatch() ?? ""
            busy = false
        }
    }

    private func open() {
        // While other chats open in place of these there is nobody to ask.
        guard !busy, !password.isEmpty, core.session != nil else { return }
        busy = true
        Task {
            let before = core.departures
            let wrong = await core.uncover(password)
            busy = false
            // Left and back again meanwhile, they may be typing already.
            guard before == core.departures else { return }
            trouble = wrong ?? ""
            if wrong == nil { password = "" }
        }
    }
}

struct Root: View {
    @Environment(Core.self) private var core

    var body: some View {
        ZStack {
            Ink.ground.ignoresSafeArea()
            if core.session != nil {
                Inside().transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if !core.hidden {
                // Under the curtain one database only takes the place of another: this page would tell it as the curtain lifts.
                StartPage().transition(.opacity.combined(with: .scale(scale: 1.04)))
            }
        }
        .animation(.glide, value: core.session == nil)
        .onOpenURL { link in
            if link.isFileURL { return core.offer(link) }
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
    @Environment(Cinema.self) private var cinema
    @Environment(Player.self) private var player
    @Namespace private var space

    var body: some View {
        @Bindable var core = core
        NavigationStack(path: $core.pages) {
            HomePage(space: space).navigationDestination(for: Page.self) { page in
                switch page {
                case .chat(let id, let at): ChatPage(id: id, at: at).id(page)
                case .about(let id): AboutPage(id: id)
                case .media(let chat, let kind): MediaPage(chat: chat, kind: kind)
                case .photo(let chat, let seq, let blob): PhotoPage(chat: chat, seq: seq, blob: blob).navigationTransition(.zoom(sourceID: blob, in: space))
                case .portrait(_, let photo): PortraitPage(photo: photo).navigationTransition(.zoom(sourceID: photo.blob, in: space))
                case .watch(let chat, let seq, let blob): WatchPage(chat: chat, seq: seq, blob: blob).navigationTransition(.zoom(sourceID: blob, in: space))
                case .once(let chat, let seq, let what): OncePage(chat: chat, seq: seq, what: what)
                case .tales(let contact): TalesPage(contact: contact).navigationTransition(.zoom(sourceID: -contact, in: space))
                case .own: OwnPage()
                case .mine(let seq): MinePage(seq: seq)
                case .viewers(let seq): ViewersPage(seq: seq)
                case .shoot: ShootPage()
                case .audience: AudiencePage()
                case .roster(let id): RosterPage(id: id)
                case .backup: BackupPage()
                case .tongues: TonguesPage()
                case .languages(let sought): LanguagesPage(sought: sought)
                case .invite: InvitePage()
                case .open: OpenPage()
                case .share: SharePage()
                case .newGroup: NewGroupPage()
                case .newChannel: NewChannelPage()
                case .link: LinkPage().navigationTransition(.zoom(sourceID: HomePage.beacon, in: space))
                case .network: NetworkPage()
                case .nearby: NearbyPage()
                case .settings: SettingsPage()
                case .profile: ProfilePage()
                case .password: PasswordPage()
                case .duress: DuressPage()
                case .words: WordsPage()
                }
            }
        }
        .environment(\.flights, space)
        .fullScreenCover(isPresented: Binding { core.fresh != nil } set: { if !$0 { core.fresh = nil } }) { FreshWords() }
        .task {
            if core.arrived != nil { core.go(.open) }
            if !core.offered.isEmpty { core.go(.share) }
        }
        .modifier(OnAir())
        .modifier(Lacking())
        .onChange(of: core.closed) {
            guard core.closed else { return }
            cinema.pause()
            player.stop()
        }
        // It holds the database it reads from.
        .onChange(of: core.session.map(ObjectIdentifier.init)) { cinema.stop() }
        .onDisappear { cinema.stop() }
    }
}

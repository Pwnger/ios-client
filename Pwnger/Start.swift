import SwiftUI

/// Sign-in: a password, a new identity, or an old one by the 24 words.
struct StartPage: View {
    private enum Way {
        case unlock, create, restore
        var title: String { self == .unlock ? "enter_password" : self == .create ? "password_new" : "restoring" }
        var about: String { self == .unlock ? "unlock_about" : self == .create ? "password_about" : "restore_about" }
        var go: String { self == .unlock ? "unlock" : self == .create ? "create" : "restore" }
        var other: String { self == .unlock ? "forgot" : self == .create ? "have_words" : "create_identity" }
    }

    @Environment(Core.self) private var core
    @State private var way: Way?
    @State private var password = ""
    @State private var again = ""
    @State private var words = ""
    /// A backup to take the chats from, and whether it is being chosen.
    @State private var copy: Gift?
    @State private var choosing = false
    /// The backup that is being fetched.
    @State private var copying: UUID?
    @State private var trouble = ""
    @State private var shake = 0
    @State private var asked = false
    /// The phone is looking at its owner.
    @State private var asking = false
    @State private var erasing = false
    @FocusState private var at: Int?

    private var now: Way { way ?? (core.exists ? .unlock : .create) }
    private var busy: Bool { core.entering || copying != nil }

    var body: some View {
        @Bindable var core = core
        let first = now == .create
        VStack(spacing: 0) {
            // The last quarter is the password and then the words.
            if first { Steps(done: core.me.step < Me.passwordStep ? Double(core.me.step) + 1 : 3.5, back: (core.me.step > 0 || core.exists) && !core.entering ? { back() } : nil) }
            if now == .restore, core.exists { Backward { change(nil) }.disabled(core.entering).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.horizontal, 20) }
            ZStack {
                if first, core.me.step < Me.passwordStep {
                    Welcome(me: $core.me) { change(.restore) }
                        .id(core.me.step)
                        .transition(.push(from: .trailing))
                } else {
                    form.transition(.push(from: .trailing))
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.glide, value: core.me.step)
            .animation(.glide, value: way)
        }
        .confirmationDialog(said("start_over_title"), isPresented: $asked, titleVisibility: .visible) {
            // The core puts the old database aside by itself when the new one is made.
            Button(said("keep_old")) { change(.restore) }
            Button(said("delete_for_good"), role: .destructive) { erasing = true }
            Button(said("cancel"), role: .cancel) {}
        } message: {
            Text(said("start_over_about"))
        }
        // Whoever comes here next must not find it typed. The words of an identity that is being made or restored stay.
        .onChange(of: core.covered) { if core.covered { forget() } }
        // An answer may come after the cover and before the program is away.
        .onChange(of: core.departures) { forget() }
        .sure(said("delete_all_title"), said("delete_all_about"), said("delete_for_good"), $erasing, then: erase)
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: 20) {
                Emblem(mood: core.entering ? .seeking : .resting).frame(width: 168)
                VStack(spacing: 10) {
                    Text(said(now.title)).font(.loud(26)).accessibilityAddTraits(.isHeader)
                    Text(said(now.about)).foregroundStyle(Ink.faint)
                }
                .multilineTextAlignment(.center)
                // A wrong password is visible without reading: the field shakes its head.
                fields.keyframeAnimator(initialValue: 0.0, trigger: shake) { $0.offset(x: $1) } keyframes: { _ in
                    KeyframeTrack {
                        for x in [14.0, -12, 9, -6, 3, 0] { SpringKeyframe(x, duration: 0.07) }
                    }
                }
            }
            .frame(maxWidth: 420)
            .padding(24)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(.center)
        .animation(.glide, value: trouble)
    }

    private var fields: some View {
        VStack(spacing: 12) {
            if now == .restore {
                // Nothing that learns from what is typed may see the words.
                TextField(said("words_field"), text: $words, axis: .vertical)
                    .lineLimit(3...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .boxed()
                    .disabled(busy)
                HStack {
                    Button(said(copy == nil ? "choose_copy" : "copy_chosen"), systemImage: copy == nil ? "square.and.arrow.down" : "checkmark") { choosing = true }
                        .contentTransition(.symbolEffect(.replace)).buttonStyle(.glass).controlSize(.large)
                    if copy != nil { Button(said("remove"), systemImage: "xmark") { copy = nil }.labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).transition(.scale.combined(with: .opacity)) }
                }
                .disabled(busy)
                .animation(.leap, value: copy == nil)
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { if let file = try? $0.get() { copy = Gift(file) } }
            }
            // What is being made has its password already: another one typed now would be lost.
            Secret(said("password"), $password, $at, 0, done: now == .unlock ? { submit() } : nil).disabled(busy && now != .unlock)
            if now != .unlock { Secret(said("password_again"), $again, $at, 1, done: submit).disabled(busy) }
            if !trouble.isEmpty { Wrong(trouble).transition(.opacity) }
            Main(said(now.go), busy: busy, action: submit).padding(.top, 8)
            if now == .unlock, core.latched {
                Button(said("latch_go", knownBy ?? "Face ID"), systemImage: knownBy == "Touch ID" ? "touchid" : "faceid", action: unlatch)
                    .buttonStyle(.glass).controlSize(.large).disabled(core.entering || asking || core.checking > 0)
                    .opensByItself(over: false, unlatch)
            }
            if now == .restore {
                Text(said("agree_restoring")).font(.footnote).foregroundStyle(Ink.faint).multilineTextAlignment(.center)
                Papers()
            }
            if now != .create { Quiet(said(now.other)) { if now == .unlock { asked = true } else { begin() } }.disabled(core.entering || asking) }
        }
        // A large copy takes minutes.
        .awake(busy)
    }

    private func unlatch() {
        guard !core.entering, !asking else { return }
        asking = true
        Task {
            trouble = await core.unlatch() ?? ""
            asking = false
        }
    }

    private func erase() {
        Task {
            await core.destroy()
            change(nil)
        }
    }

    /// What was typed for one way is not carried over into another.
    private func change(_ to: Way?) {
        // It may not even let itself be broken off: the door is free at once.
        if copying != nil { copy?.stop() }
        copying = nil
        (password, again, words, trouble, copy) = ("", "", "", "", nil)
        way = to
    }

    /// A new identity from its first page, also where an old one is kept.
    private func begin() {
        core.me.step = 0
        change(.create)
    }

    private func back() {
        guard core.me.step > 0 else { return change(nil) }
        trouble = ""
        core.me.step -= 1
    }

    private func forget() {
        if now == .unlock { (password, trouble) = ("", "") }
    }

    private func submit() {
        guard !busy else { return }
        trouble = now == .unlock ? "" : problem(password, again).map { said($0) } ?? ""
        // At once: the keyboard and the button may both ask for it, and only the first one is to be heard.
        Task.immediate {
            if trouble.isEmpty {
                let before = core.departures
                var near: URL?
                if now == .restore, let copy {
                    let own = UUID()
                    copying = own
                    near = await core.near(copy)
                    // Given up meanwhile.
                    guard copying == own else { return near.map(Core.takeBack) ?? () }
                    copying = nil
                    guard near != nil else {
                        trouble = said("file_failed")
                        shake += 1
                        return
                    }
                }
                let wrong = await (now == .unlock ? core.unlock(password) : core.create(password, words: now == .restore ? words : nil, copy: near, before: before))
                // Left meanwhile: a mistake is not told to whoever is there now, and they may be typing already.
                if now == .unlock, core.session == nil, core.departures != before { return }
                trouble = wrong ?? ""
                if trouble.isEmpty { return change(nil) }
            }
            shake += 1
        }
    }
}

private struct Backward: View {
    let go: () -> Void

    var body: some View {
        Button(said("back"), systemImage: "chevron.backward", action: go).labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
    }
}

/// How far the first start has come.
struct Steps: View {
    let done: Double
    let back: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let back { Backward(go: back).transition(.scale.combined(with: .opacity)) }
            Capsule().fill(Ink.primarySoft).frame(height: 8).overlay(alignment: .leading) {
                GeometryReader { room in Capsule().fill(Ink.primary).frame(width: room.size.width * done / 4) }
            }
            .accessibilityElement()
            .accessibilityLabel(said("step_of", Int(done.rounded(.up)), 4))
        }
        .frame(height: 56)
        .padding(.horizontal, 20)
        .animation(.leap, value: done)
    }
}

/// The 24 words of a new identity: they must be written down, and they are shown once.
struct FreshWords: View {
    @Environment(Core.self) private var core
    @State private var written = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Steps(done: 4, back: nil).padding(.horizontal, -24)
                Text(said("words_title")).font(.loud(26)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                Text(said("words_about")).foregroundStyle(Ink.faint).multilineTextAlignment(.center)
                Worded(words: core.fresh ?? "")
                Toggle(said("words_written"), isOn: $written).padding(.horizontal, 4)
                Main(said("go_on"), enabled: written) { core.fresh = nil }
            }
            .frame(maxWidth: 480)
            .padding(24)
            .containerRelativeFrame(.horizontal)
        }
        .background(Ink.ground)
        .interactiveDismissDisabled()
    }
}

/// The words in two columns, each with its number. They come up one after another.
struct Worded: View {
    let words: String
    @ScaledMetric(relativeTo: .body) private var column = 136.0
    @ScaledMetric(relativeTo: .caption) private var number = 22.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: 8)], spacing: 8) {
            ForEach(Array(words.split(separator: " ").enumerated()), id: \.offset) { i, word in
                HStack {
                    Text("\(i + 1)").foregroundStyle(Ink.faint).font(.caption.monospacedDigit()).frame(minWidth: number, alignment: .trailing)
                    Text(word).font(.body.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 8)
                .background(Ink.card, in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .arrives(i / 3)
            }
        }
    }
}

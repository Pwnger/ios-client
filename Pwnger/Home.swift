import SwiftUI

/// The list of chats. What comes up over it, comes out of it.
struct HomePage: View {
    /// Where the page of the connection grows from.
    static let beacon = "beacon"

    let space: Namespace.ID
    @Environment(Core.self) private var core
    @State private var typed = ""
    /// The words that were the password of hidden chats.
    @State private var opened: String?
    @State private var found: [Finding]?
    @State private var hiding: Talk?
    @State private var deleting: Talk?
    @State private var tales: [Int64: [Bool]] = [:]
    @State private var own: [Own] = []

    private var words: String { typed.trimmingCharacters(in: .whitespaces) }

    /// While there is no connection, its state stands in for the title: it is what matters here first.
    private var title: String {
        guard let status = core.status else { return "" }
        return status.link == .ready ? said("chats") : status.words.main
    }

    var body: some View {
        ZStack {
            if !words.isEmpty {
                results
            } else if let talks = core.talks {
                if talks.isEmpty { Nobody().transition(.opacity) } else { list(talks) }
            } else {
                Emblem(mood: .seeking).frame(width: 64)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.ground)
        .navigationTitle(title)
        .navigationSubtitle(core.status?.words.more ?? "")
        .toolbarTitleDisplayMode(.inlineLarge)
        .searchable(text: $typed, prompt: said("search"))
        // Passwords of hidden chats are typed here too.
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { core.go(.link) } label: {
                    Beacon(mood: core.status?.mood ?? .resting, done: core.status?.done).frame(width: 40, height: 40)
                }
                .accessibilityLabel(said("link_and_settings"))
                .accessibilityIdentifier("beacon")
            }
            .matchedTransitionSource(id: Self.beacon, in: space)
            .sharedBackgroundVisibility(.hidden)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { create }
        }
        // Hiding a chat changes who has seen them, too.
        .task(id: core.concealed) { await core.watch(Core.tales) { Dictionary(grouping: try $0.stories(), by: \.contact).mapValues { $0.map(\.seen) } } then: { now in withAnimation(.leap) { tales = now } } }
        .task(id: core.concealed) { await core.watch(Core.tales) { try $0.ownStories() } then: { now in withAnimation(.glide) { own = now } } }
        .sheet(item: $hiding) { Hiding(chat: $0.id) }
        .erasing($deleting)
        .task(id: words) { await search() }
        .onChange(of: [core.concealed, core.departures]) {
            (typed, opened, found, deleting) = ("", nil, nil, nil)
        }
        .onChange(of: core.concealed) { (tales, own) = ([:], []) }
    }

    private func list(_ talks: [Talk]) -> some View {
        List {
            if let wrong { Warning(wrong).plainRow() }
            if let last = own.last { Button { core.go(.own) } label: { Ours(last: last) }.plainRow() }
            ForEach(talks) { entry($0) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .animation(.glide, value: talks.map(\.id))
        .animation(.glide, value: wrong)
    }

    private var wrong: String? {
        switch core.status?.link {
        case .blocked where core.status?.carried == false: said("blocked")
        // Letters may leave through the neighbours meanwhile.
        case .offline where core.status?.offline == false: said("offline")
        default: nil
        }
    }

    private func entry(_ talk: Talk) -> some View {
        let seen = tales[talk.id] ?? []
        return Button { core.go(.chat(talk.id)) } label: { Entry(talk: talk, ringed: !seen.isEmpty) }
            // Beside the row and not in it: a button inside of another one would get no taps.
            .overlay(alignment: .leading) { if !seen.isEmpty { Halo(seen: seen, label: said("stories_of", talk.title)) { core.go(.tales(talk.id)) }.flies(-talk.id, space).padding(.leading, 13).transition(.scale.combined(with: .opacity)) } }
            .contextMenu { actions(talk) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions(talk) }
            .plainRow()
    }

    /// What to do with a chat without opening it.
    @ViewBuilder private func actions(_ talk: Talk) -> some View {
        Button(said(talk.pinned ? "unpin" : "pin"), systemImage: talk.pinned ? "pin.slash" : "pin") {
            core.tell { try $0.pin(chat: talk.id, on: !talk.pinned) }
        }
        .tint(Ink.primary)
        if talk.hidden {
            Button(said("unhide"), systemImage: "eye") { core.tell { try $0.hide(chat: talk.id, password: nil) } }.tint(Ink.warm)
        } else {
            Button(said("hide"), systemImage: "eye.slash") { hiding = talk }.tint(Ink.warm)
        }
        // Without the role that the system gives such a button: the row would leave before the question is answered.
        Button(said("delete"), systemImage: "trash") { deleting = talk }.tint(Ink.error)
    }

    private var create: some View {
        Menu {
            Button(said("invite"), systemImage: "person.badge.plus") { core.go(.invite) }
            Button(said("open_link"), systemImage: "qrcode.viewfinder") { core.go(.open) }
            Button(said("new_group"), systemImage: "person.3") { core.go(.newGroup) }
            Button(said("new_channel"), systemImage: "megaphone") { core.go(.newChannel) }
            Button(said("new_story"), systemImage: "circle.dashed.inset.filled") { core.go(.own) }
        } label: {
            Label(said("add"), systemImage: "plus")
        }
        .tint(Ink.signal)
        .accessibilityIdentifier("add")
    }

    // MARK: The search through all chats

    private var results: some View {
        let chats = (core.talks ?? []).filter { opened == words && $0.hidden || $0.title.localizedStandardContains(words) }
        return List {
            ForEach(chats) { entry($0) }
            ForEach(found ?? [], id: \.self) { hit in
                if let talk = core.talks?.first(where: { $0.id == hit.chat }) {
                    Button { core.go(.chat(talk.id, at: hit.letter.seq)) } label: { Hit(talk: talk, found: hit, words: words) }.plainRow()
                }
            }
            if chats.isEmpty, found?.isEmpty == true {
                ContentUnavailableView(said("not_found"), systemImage: "magnifyingglass").plainRow()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .animation(.glide, value: found)
    }

    private func search() async {
        // Before the pause: whoever leaves during it has typed this before.
        let veils = core.session?.veils() ?? 0
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        guard !words.isEmpty else {
            found = nil
            return
        }
        // Neither the answer nor its time shows whether there are hidden chats.
        let words = words
        // As it was typed first: on another phone the chat may have been hidden with such quotes and dashes in the password.
        var found = await core.reveal(words, veils: veils)
        if !found, !Task.isCancelled, words != words.straight { found = await core.reveal(words.straight, veils: veils) }
        if found { opened = words }
        await core.watch(nil) { [words] in try $0.search(words: words, chat: nil) } then: {
            self.found = $0
            // A file on its way is news many times a second.
            await core.rest { core.pages.isEmpty }
        }
    }
}

private extension View {
    /// A row of a list that looks like the page itself.
    func plainRow() -> some View {
        buttonStyle(.plain).listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(.init(top: 3, leading: 12, bottom: 3, trailing: 12))
    }
}

private struct Nobody: View {
    @Environment(Core.self) private var core

    var body: some View {
        VStack(spacing: 12) {
            Text(said("nobody")).font(.loud(26)).accessibilityAddTraits(.isHeader).arrives(0)
            Text(said("nobody_about")).foregroundStyle(Ink.faint).arrives(1)
            Main(said("invite")) { core.go(.invite) }.padding(.top, 12).arrives(2)
            Quiet(said("open_link")) { core.go(.open) }.arrives(3)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(32)
    }
}

/// A conversation in the list.
private struct Entry: View {
    let talk: Talk
    /// A ring of stories lies around the face.
    let ringed: Bool

    private var line: String {
        if case .crowd(let g) = talk.kind, g.standing == .invited { return talk.standing }
        return talk.last?.summary ?? talk.standing
    }

    var body: some View {
        HStack(spacing: 14) {
            Face(talk: talk, size: ringed ? 42 : 52).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Named(talk: talk).font(.headline)
                Text(line).font(.subheadline).foregroundStyle(Ink.faint).lineLimit(1).contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                if let last = talk.last { Text(clock(last.timeMs)).font(.caption2) }
                HStack(spacing: 6) {
                    if talk.hidden { Image(systemName: "eye.slash").accessibilityLabel(said("hidden_chat")) }
                    if talk.pinned { Image(systemName: "pin.fill").accessibilityLabel(said("pinned")) }
                    Badge(count: talk.unread)
                }
                .font(.caption)
            }
            .foregroundStyle(Ink.faint)
        }
        .padding(14)
        .background(Ink.card, in: .rect(cornerRadius: 24, style: .continuous))
        .contentShape(.rect(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The name, and for a verified contact a closed lock too.
struct Named: View {
    let talk: Talk

    var body: some View {
        HStack(spacing: 6) {
            Text(talk.title).lineLimit(1)
            if talk.contact?.verified == true {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(Ink.primary).accessibilityLabel(said("verified"))
            }
        }
    }
}

/// How many are unread: a new number rolls in.
private struct Badge: View {
    let count: Int32

    var body: some View {
        ZStack {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.caption.weight(.semibold))
                    .contentTransition(.numericText(value: Double(count)))
                    .foregroundStyle(Ink.onSignal)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Ink.signal, in: .capsule)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                    .accessibilityLabel(said("unread", Int(count)))
            }
        }
        .animation(.leap, value: count)
    }
}

/// A message found: whose, when, and the place with the words.
private struct Hit: View {
    let talk: Talk
    let found: Finding
    let words: String

    var body: some View {
        let author = found.letter.outgoing ? said("you") : found.letter.from
        HStack(spacing: 14) {
            Face(talk: talk, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Named(talk: talk).font(.subheadline.weight(.semibold))
                Text(marked(author.map { "\($0): \(found.excerpt)" } ?? found.excerpt, words))
                    .font(.subheadline).foregroundStyle(Ink.faint).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(clock(found.letter.timeMs)).font(.caption2).foregroundStyle(Ink.faint)
        }
        .padding(14)
        .background(Ink.card, in: .rect(cornerRadius: 24, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The password of a hidden chat. Not the same as the app's: it is typed into an open search field.
private struct Hiding: View {
    let chat: Int64
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var again = ""
    @State private var trouble = ""
    @FocusState private var at: Int?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text(said("hide_how")).foregroundStyle(Ink.faint).frame(maxWidth: .infinity, alignment: .leading)
                    Secret(said("hidden_password"), $password, $at, 0)
                    Secret(said("password_again"), $again, $at, 1, done: hide)
                    if !trouble.isEmpty { Wrong(trouble) }
                    Main(said("hide"), busy: busy, enabled: !password.isEmpty, action: hide).padding(.top, 8)
                }
                .padding(24)
            }
            .navigationTitle(said("hide"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("cancel"), role: .cancel) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // Left meanwhile, the page says which chat is to be hidden.
        .onChange(of: core.covered) { if core.covered { dismiss() } }
    }

    private func hide() {
        // What has been compared is what hides the chat, whatever is typed meanwhile.
        let secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let least = shortestHidden()
        trouble = secret.unicodeScalars.count < least ? said("hidden_short", least) : !same(password, again) ? said("password_differs") : ""
        guard trouble.isEmpty, !busy else { return }
        busy = true
        Task {
            if await core.hide(chat, secret) {
                core.say(said("hidden_now"))
                dismiss()
            }
            busy = false
        }
    }
}

/// The question before a chat is erased. The same one from the list and from the details.
private struct Erasing: ViewModifier {
    @Binding var talk: Talk?
    @Environment(Core.self) private var core
    /// The groups we have in common with this contact: the question waits for them, for it is about them too.
    @State private var shared: (contact: Int64, groups: [String])?

    private var ready: Bool { talk?.contact.map { $0.id == shared?.contact } ?? (talk != nil) }

    private var words: (title: String, about: String) {
        switch talk?.kind {
        case .person, nil: ("delete_contact_title", "delete_contact_about")
        case .crowd(let g): ("delete_group_title", g.leads ? "delete_group_leader" : "delete_group_about")
        case .feed(let c): ("delete_channel_title", c.mine ? "delete_channel_owner" : "delete_channel_about")
        }
    }

    func body(content: Self.Content) -> some View {
        let groups = ready && talk?.contact != nil ? shared?.groups ?? [] : []
        let more = groups.isEmpty ? "" : "\n\n\(said("shared_groups")): \(groups.joined(separator: ", "))"
        content
            .sure(said(words.title), said(words.about) + more, said("delete"), Binding { ready } set: { if !$0 { talk = nil } }) {
                if let talk { core.erase(talk) }
            }
            .task(id: talk?.id) {
                shared = nil
                guard let id = talk?.contact?.id else { return }
                let groups = await core.ask { try $0.sharedGroups(contact: id) }
                guard !Task.isCancelled else { return }
                // Without them the question would be half of the truth.
                if let groups { shared = (id, groups) } else { talk = nil }
            }
    }
}

extension View {
    func erasing(_ talk: Binding<Talk?>) -> some View { modifier(Erasing(talk: talk)) }
}

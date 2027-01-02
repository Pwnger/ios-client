import SwiftUI

/// Connection: how it is now, what happened and how to start over.
struct LinkPage: View {
    @Environment(Core.self) private var core
    @State private var journal: [Step] = []

    var body: some View {
        let words = core.status?.words
        Form {
            Section {
                VStack(spacing: 8) {
                    Beacon(mood: core.status?.mood ?? .resting, done: core.status?.done).frame(width: 168, height: 168)
                    Text(words?.main ?? "").font(.title2.weight(.semibold)).contentTransition(.numericText()).accessibilityAddTraits(.updatesFrequently)
                    if let more = words?.more, !more.isEmpty { Text(more).foregroundStyle(Ink.faint) }
                    // Without a network there is nothing to begin again.
                    if core.status?.link != .offline { Main(said("reconnect")) { core.tell { $0.reconnect() } }.padding(.top, 8) }
                }
                .multilineTextAlignment(.center)
                .animation(.glide, value: words?.main)
                .bare()
            }
            Section {
                line(.settings, "settings", "settings_about", "gearshape")
                line(.network, "network_settings", "network_settings_about", "globe")
                line(.nearby, "nearby", "nearby_line", "dot.radiowaves.left.and.right")
            }
            if !journal.isEmpty {
                Section {
                    ScrollView {
                        // Not lazy: only what exists can be selected and copied, and there are 200 steps at most.
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(journal.enumerated()), id: \.offset) { i, step in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(Date(timeIntervalSince1970: Double(step.timeMs) / 1000).formatted(date: .omitted, time: .standard))
                                        .font(.caption.monospacedDigit()).foregroundStyle(Ink.faint)
                                    Text(step.text).font(.subheadline.weight(i == 0 ? .semibold : .regular))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    }
                    .frame(height: 240)
                } header: {
                    Text(said("journal"))
                } footer: {
                    Text(said("journal_about"))
                }
            }
        }
        .page(said("network"))
        .task(id: core.closed) {
            while !Task.isCancelled, !core.closed {
                if let now = await core.ask({ Array($0.journal().reversed()) }), now != journal { journal = now }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func line(_ page: Page, _ title: String, _ about: String, _ icon: String) -> some View {
        Button { core.go(page) } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(said(title)).foregroundStyle(Color.primary)
                    Text(said(about)).font(.caption).foregroundStyle(Ink.faint)
                }
            } icon: {
                Image(systemName: icon)
            }
        }
        .accessibilityIdentifier(title)
    }
}

struct NetworkPage: View {
    @Environment(Core.self) private var core
    @State private var net: Network?
    @State private var kept: Network?

    var body: some View {
        Form {
            if let now = Binding($net) {
                Section {
                    field(now.mailbox, "mailbox_link")
                    Toggle(said("only_mailbox"), isOn: Binding { !now.direct.wrappedValue } set: { now.direct.wrappedValue = !$0 })
                    Finder { code, _ in
                        if code.hasPrefix("msgrbox:") { now.mailbox.wrappedValue = code } else { core.say(said("no_code_there")) }
                    }
                } header: {
                    Text(said("mailbox"))
                } footer: {
                    Text("\(said("mailbox_about"))\n\n\(said("only_mailbox_about"))")
                }
                Section {
                    field(now.bridges, "bridges", lines: 3...8)
                    Toggle(said("only_bridges"), isOn: now.onlyBridges)
                    Finder { code, _ in
                        let found = bridges(text: code)
                        guard !found.isEmpty else { return core.say(said("no_code_there")) }
                        // Line by line: a list in brackets is read only when nothing stands beside it. What is not read yet waits to
                        // be corrected.
                        let typed = now.bridges.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), before = bridges(text: typed)
                        now.bridges.wrappedValue = ((before.isEmpty && !typed.isEmpty ? [typed] : before) + found).joined(separator: "\n")
                    }
                } header: {
                    Text(said("bridges"))
                } footer: {
                    Text("\(said("bridges_about"))\n\n\(said("only_bridges")). \(said("only_bridges_about"))")
                }
                Section {
                    Toggle(said("cover"), isOn: now.cover)
                } header: {
                    Text(said("cover_title"))
                } footer: {
                    Text(said("cover_about"))
                }
                Section {
                    NavigationLink {
                        // All the pages may go at once, and then this one has no second chance.
                        Countries(chosen: now.avoidEntry).onDisappear(perform: save)
                    } label: {
                        LabeledContent(said("avoid_entry"), value: now.avoidEntry.wrappedValue.isEmpty ? said("no_countries") : "\(now.avoidEntry.wrappedValue.count)")
                    }
                } header: {
                    Text(said("countries"))
                } footer: {
                    Text(said("countries_about"))
                }
            }
        }
        .page(said("network_settings"))
        .task {
            guard net == nil else { return }
            net = await core.inLine { try $0.network() }
            kept = net
        }
        // There is no button: leaving the page keeps the changes.
        .onDisappear(perform: save)
    }

    private func field(_ text: Binding<String>, _ label: String, lines: ClosedRange<Int> = 1...3) -> some View {
        TextField(said(label), text: text, axis: .vertical)
            .lineLimit(lines)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
    }

    private func save() {
        guard let new = net, new != kept else { return }
        let old = kept
        kept = new
        Task {
            if let lacking = await core.inLine({ try $0.setNetwork(new: new) }) {
                core.say(lacking.isEmpty ? said("saved") : said("no_transport", lacking.joined(separator: ", ")))
            } else if kept == new {
                kept = old
            }
        }
    }
}

/// The countries whose computers we do not enter Tor through.
private struct Countries: View {
    @Binding var chosen: [String]
    @State private var typed = ""
    /// The alliance whose countries are about to be added.
    @State private var asked: Int32?

    private static let all: [(code: String, name: String)] = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }
        .map { ($0, name($0)) }
        .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }

    private static func name(_ code: String) -> String { Locale.current.localizedString(forRegionCode: code) ?? code }

    var body: some View {
        List {
            if typed.isEmpty {
                Section {
                    ForEach([5, 9, 14] as [Int32], id: \.self) { count in
                        let group = eyes(count: count)
                        let on = Set(group).isSubset(of: chosen)
                        Button(said("eyes", Int(count)), systemImage: on ? "checkmark.circle.fill" : "circle") {
                            if on { chosen.removeAll(where: group.contains) } else { asked = count }
                        }
                    }
                }
            }
            ForEach(Self.all.filter { typed.isEmpty || $0.name.localizedStandardContains(typed) }, id: \.code) { code, name in
                let on = chosen.contains(code)
                Button {
                    chosen = on ? chosen.filter { $0 != code } : (chosen + [code]).sorted()
                } label: {
                    HStack {
                        // A flag is two letters of its own alphabet.
                        Text(code.unicodeScalars.reduce(into: "") { $0.unicodeScalars.append(UnicodeScalar(0x1F1A5 + $1.value) ?? $1) })
                        Text(name).foregroundStyle(Color.primary)
                        Spacer()
                        if on { Image(systemName: "checkmark").transition(.scale) }
                    }
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .page(said("avoid_entry"))
        .searchable(text: $typed, prompt: said("search"))
        .animation(.leap, value: chosen)
        .alert(said("eyes", Int(asked ?? 5)), isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { count in
            Button(said("exclude")) { chosen = Set(chosen + eyes(count: count)).sorted() }
            Button(said("cancel"), role: .cancel) {}
        } message: { count in
            Text(said("eyes_about", eyes(count: count).map(Self.name).sorted().joined(separator: ", ")))
        }
    }
}

struct SettingsPage: View {
    @Environment(Core.self) private var core
    @Environment(\.openURL) private var open
    @State private var leaving = false
    @State private var duress = false
    @State private var fastening = false
    /// The hidden chats that are about to be deleted.
    @State private var dropping: [Int64]?

    var body: some View {
        @Bindable var settings = core.settings
        Form {
            Section {
                Picker(selection: $settings.askAfter) {
                    ForEach([(-1, "never"), (0, "at_once"), (1, "minute"), (5, "minutes5"), (15, "minutes15"), (60, "hour")], id: \.0) { Text(said($0.1)).tag($0.0) }
                } label: {
                    Label(said("ask_after"), systemImage: "lock")
                }
                Button(said("lock"), systemImage: "rectangle.portrait.and.arrow.right") { core.lock() }
            } header: {
                Text(said("locking"))
            } footer: {
                Text(said("locking_about"))
            }
            Section(said("protection")) {
                if let by = knownBy {
                    Toggle(isOn: Binding { core.latched } set: { if $0 { fastening = true } else { core.unfasten() } }) { about(said("latch", by), said("latch_about"), by == "Touch ID" ? "touchid" : "faceid") }
                }
                Toggle(isOn: $settings.noShots) { about(said("no_recording"), said("no_recording_about"), "record.circle") }
                Toggle(isOn: $settings.blur) { about(said("blur"), said("blur_about"), "eye.slash") }
                Button { core.go(.duress) } label: { about(said("duress"), said(duress ? "duress_on" : "duress_off"), "exclamationmark.shield") }
                Button { Task { dropping = await core.ask { try $0.veiled() } } } label: { about(said("drop_hidden"), said("drop_hidden_about"), "trash") }
            }
            Section(said("seen_by_others")) { line(.profile, "profile", "person.crop.circle") }
            Section(said("identity")) {
                line(.words, "words_title", "key")
                Button { core.go(.backup) } label: { about(said("backup"), said("backup_line"), "externaldrive") }
                line(.password, "change_password", "ellipsis.rectangle")
                Button { core.go(.tongues) } label: { about(said("translation"), said("translation_line"), "translate") }
                Button(said("language"), systemImage: "globe") { if let own = URL(string: UIApplication.openSettingsURLString) { open(own) } }
                Button(said("farewell"), systemImage: "trash", role: .destructive) { leaving = true }.tint(Ink.error)
            }
            Papers().bare()
        }
        .page(said("settings"))
        .sheet(isPresented: $leaving) { Farewell() }
        .sheet(isPresented: $fastening) { Fastening(duress: duress) }
        .sure(said("drop_hidden"), said("drop_hidden_sure"), said("delete"), Binding { dropping != nil } set: { if !$0 { dropping = nil } }) {
            guard let chats = dropping else { return }
            Task {
                let done: Void? = await core.ask { try $0.dropHidden(chats: chats) }
                if done != nil { core.say(said("drop_hidden_done")) }
            }
        }
        // Again after every return to this page.
        .onAppear { Task { duress = await core.ask { try $0.hasDuress() } ?? false } }
    }

    private func about(_ title: String, _ more: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).foregroundStyle(Color.primary)
                Text(more).font(.caption).foregroundStyle(Ink.faint)
            }
        } icon: {
            Image(systemName: icon)
        }
    }

    private func line(_ page: Page, _ title: String, _ icon: String) -> some View {
        Button(said(title), systemImage: icon) { core.go(page) }
    }
}

/// The end of the account on this phone.
private struct Farewell: View {
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var trouble = ""
    @FocusState private var at: Int?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text(said("farewell_about")).frame(maxWidth: .infinity, alignment: .leading)
                    Warning(said("farewell_warning"))
                    // Not by the key of the keyboard: whoever has only typed the password has not decided yet.
                    Secret(said("password"), $password, $at)
                    if !trouble.isEmpty { Wrong(trouble) }
                    Main(said("delete_for_good"), busy: busy, enabled: !password.isEmpty, action: erase).tint(Ink.error)
                }
                .padding(24)
            }
            .page(said("farewell"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("cancel"), role: .cancel) { dismiss() }.disabled(busy) } }
        }
        // Once the password is being checked there is no way back, and it must not look as if there were.
        .interactiveDismissDisabled(busy)
        // Whoever comes back is not told of a mistake that was made before.
        .onChange(of: core.covered) { if core.covered { trouble = "" } }
    }

    private func erase() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        Task { [before = core.departures] in
            let answer = await core.ask(password) { try $0.checkPassword(password: $1) }
            busy = false
            if case .wrong(let what) = answer, before == core.departures { trouble = what }
            guard answer == .done else { return }
            dismiss()
            await core.destroy()
        }
    }
}

struct ProfilePage: View {
    @Environment(Core.self) private var core
    @State private var card: Card?
    @State private var name = ""
    @State private var about = ""
    @State private var photo: Data?
    @State private var busy = false

    var body: some View {
        Form {
            Section { Text(said("profile_about")).foregroundStyle(Ink.faint).bare() }
            if let card {
                Section { Likeness(photo: photo, busy: $busy, change: change).bare() }
                Section {
                    Limited(label: said("your_name"), text: $name, most: Int(longestName()))
                    Limited(label: said("about_yourself"), text: $about, most: Int(longestAbout()), wraps: true)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                Main(said("save"), busy: busy, enabled: name != card.name || about != card.about) { save() }.bare()
            }
        }
        .page(said("profile"))
        .task {
            guard card == nil, let now = await core.inLine({ try $0.card() }) else { return }
            (name, about) = (now.name, now.about)
            if let blob = now.photo?.blob, let image = await core.picture(blob, side: 512) { photo = UIImage(cgImage: image).jpegData(compressionQuality: 0.9) }
            card = now
        }
    }

    private func change(_ new: Data?) {
        let old = photo
        photo = new
        Task {
            let done: Void? = await core.inLine { try $0.setPhoto(file: new) }
            // Not written: the contacts still see the former one.
            if done == nil, photo == new { photo = old }
        }
    }

    private func save() {
        busy = true
        Task {
            // As it has been cleaned, that is how others see it.
            let (sent, told) = (name, about)
            let clean = await core.inLine {
                try $0.setName(text: sent)
                try $0.setAbout(text: told)
                return try $0.card()
            }
            busy = false
            guard let clean else { return }
            card = clean
            // What has been typed meanwhile stays.
            if name == sent { name = clean.name }
            if about == told { about = clean.about }
        }
    }
}

struct PasswordPage: View {
    @Environment(Core.self) private var core
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var trouble = ""
    @FocusState private var at: Int?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // What is typed after the press would go with the page.
                SwiftUI.Group {
                    Secret(said("old_password"), $old, $at, 0)
                    Secret(said("new_password"), $new, $at, 1)
                    Secret(said("new_password_again"), $again, $at, 2, done: change)
                }
                .disabled(busy)
                if !trouble.isEmpty { Wrong(trouble) }
                Main(said("change"), busy: busy, enabled: !old.isEmpty, action: change)
            }
            .padding(24)
        }
        .page(said("change_password"))
        // Left now, nobody would put the new one behind the face.
        .navigationBarBackButtonHidden(busy)
    }

    private func change() {
        trouble = problem(new, again).map { said($0) } ?? ""
        guard !busy, trouble.isEmpty else { return }
        busy = true
        let (visit, login) = (core.visits, core.logins)
        Task { [old, new] in
            let answer = await core.ask(old) { try $0.changePassword(old: $1, new: new) }
            defer { busy = false }
            if case .wrong(let what) = answer {
                // The page may go under the curtain, and they must not believe that the new one is in force.
                if core.visits == visit, !core.closed { trouble = what } else { await core.sayOnReturn(what, since: login, aloud: false) }
            }
            guard answer == .done || answer == .late else { return }
            // A link may have laid another page over this one.
            (self.old, self.new, again) = ("", "", "")
            // The old one lies behind the face or the finger.
            var off = core.latched
            // Left meanwhile, the question of the curtain would meet ours.
            if off, answer == .late || core.closed || core.visits != visit { core.unfasten() } else if off { off = await core.fasten(new) != .kept }
            // Opened anew meanwhile, it is another one, with something else typed in it.
            if core.visits == visit, core.pages.last == .password { core.pages.removeLast() }
            // The page may be left before the answer comes, and the person still has to know which password is right now.
            await core.sayOnReturn(said("password_changed") + (off ? ". \(said("latch_off", knownBy ?? "Face ID"))" : ""), since: login, aloud: true)
        }
    }
}

/// A password that opens an empty database and erases this one.
struct DuressPage: View {
    @Environment(Core.self) private var core
    @State private var real = ""
    @State private var new = ""
    @State private var again = ""
    @State private var trouble = ""
    @State private var on = false
    @FocusState private var at: Int?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(said("duress_about")).foregroundStyle(Ink.faint).frame(maxWidth: .infinity, alignment: .leading)
                Warning(said("duress_warning"))
                if core.latched { Text(said("duress_latch", knownBy ?? "Face ID")).foregroundStyle(Ink.faint).frame(maxWidth: .infinity, alignment: .leading) }
                SwiftUI.Group {
                    Secret(said("real_password"), $real, $at, 0)
                    Secret(said("duress"), $new, $at, 1)
                    Secret(said("duress_again"), $again, $at, 2, done: save)
                }
                .disabled(busy)
                if !trouble.isEmpty { Wrong(trouble) }
                Main(said("save"), busy: busy, enabled: !real.isEmpty && !new.isEmpty, action: save)
                if on { Quiet(said("duress_remove")) { if real.isEmpty { trouble = said("real_password_needed") } else { set(nil) } } }
            }
            .padding(24)
        }
        .page(said("duress"))
        // Left now, the settings would still tell what was before.
        .navigationBarBackButtonHidden(busy)
        .task { on = await core.ask { try $0.hasDuress() } ?? false }
    }

    private func save() {
        trouble = problem(new, again).map { said($0) } ?? ""
        if trouble.isEmpty { set(new) }
    }

    private func set(_ password: String?) {
        guard !busy else { return }
        busy = true
        let (visit, login) = (core.visits, core.logins)
        Task {
            let answer = await core.ask(real) { try $0.setDuress(password: $1, duress: password) }
            defer { busy = false }
            if case .wrong(let what) = answer {
                // The page may go under the curtain, and they must not believe that the new one is in force.
                if core.visits == visit, !core.closed { trouble = what } else { await core.sayOnReturn(what, since: login, aloud: false) }
            }
            guard answer == .done || answer == .late else { return }
            (real, new, again) = ("", "", "")
            on = password != nil
            // A face or a finger would open the real messages, and forcing one is easier than forcing a password.
            if password != nil { core.unfasten() }
            if core.visits == visit, core.pages.last == .duress { core.pages.removeLast() }
            await core.sayOnReturn(said(password == nil ? "duress_removed" : "duress_set"), since: login, aloud: false)
        }
    }
}

/// The 24 words, by the password.
struct WordsPage: View {
    @Environment(Core.self) private var core
    @State private var password = ""
    @State private var words: String?
    @State private var trouble = ""
    @FocusState private var at: Int?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(said("words_about")).foregroundStyle(Ink.faint)
                if let words {
                    Worded(words: words)
                } else {
                    Secret(said("password"), $password, $at, done: show)
                    if !trouble.isEmpty { Wrong(trouble) }
                    Main(said("show"), busy: busy, enabled: !password.isEmpty, action: show)
                }
            }
            .padding(24)
        }
        .page(said("words_title"))
        .animation(.glide, value: words)
        // Left in sight of whoever takes the phone next, they would give away everything.
        .onChange(of: core.covered) { if core.covered { (words, password, trouble) = (nil, "", "") } }
    }

    private func show() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        Task {
            let (box, before) = (Box(), core.departures)
            let answer = await core.ask(password) { box.words = try $0.words(password: $1) }
            busy = false
            // Left meanwhile: whoever comes back may be somebody else.
            guard before == core.departures, !core.closed else { return }
            if case .wrong(let what) = answer { trouble = what }
            guard answer == .done else { return }
            (words, password) = (box.words, "")
        }
    }

    /// Written once on another thread and read after that has ended.
    private final class Box: @unchecked Sendable { var words: String? }
}

/// A copy of all messages as a file.
struct BackupPage: View {
    @Environment(Core.self) private var core
    @State private var busy = false
    @State private var lent: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(said("backup_about"))
                Main(said("save_backup"), busy: busy) {
                    busy = true
                    Task {
                        lent = await core.lendBackup()
                        busy = false
                    }
                }
                SwiftUI.Group {
                    Text(said("backup_restore"))
                    Text(said("backup_limits"))
                }
                .font(.subheadline)
                .foregroundStyle(Ink.faint)
            }
            .padding(24)
        }
        .page(said("backup"))
        .awake(busy)
        .modifier(Saving(file: $lent, done: "backup_saved"))
    }
}

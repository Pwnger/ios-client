import SwiftUI

/// Conversation details: everything that can be done with it besides messaging.
struct AboutPage: View {
    let id: Int64
    @Environment(Core.self) private var core
    @State private var deleting: Talk?
    @State private var blocking = false
    @State private var complaining = false

    var body: some View {
        if let talk = core.talks?.first(where: { $0.id == id }) {
            Form {
                Section { Heading(talk: talk).bare() }
                Section { Shelves(chat: id).bare() }
                switch talk.kind {
                case .person(let c): if c.confirmed { Fading(id: id, ours: !c.blocked, why: "person_blocked") }
                case .crowd(let g): Crowd(group: g, trouble: talk.trouble)
                case .feed(let c): Feed(channel: c)
                }
                if talk.hears { Translated(chat: id) }
                Section {
                    if let c = talk.contact, c.confirmed || c.blocked {
                        Button(said(c.blocked ? "unblock" : "block"), systemImage: "hand.raised") {
                            if c.blocked { core.tell { [id] in try $0.block(contact: id, on: false) } } else { blocking = true }
                        }
                        .blocks($blocking) { core.tell { [id] in try $0.block(contact: id, on: true) } }
                    }
                    if talk.hears || talk.contact != nil { Button(said("report"), systemImage: "exclamationmark.bubble") { complaining = true }.complaining($complaining) }
                }
                Section {
                    Button(said(Self.deletion(talk)), systemImage: "trash", role: .destructive) { deleting = talk }.tint(Ink.error)
                }
            }
            .page(said("details"))
            .animation(.glide, value: talk)
            .erasing($deleting)
        }
    }

    private static func deletion(_ talk: Talk) -> String {
        switch talk.kind {
        case .person: "delete_contact"
        case .crowd: "delete_group"
        case .feed: "delete_channel"
        }
    }
}

private extension View {
    func blocks(_ asked: Binding<Bool>, then: @escaping () -> Void) -> some View {
        sure(said("block_title"), said("block_about"), said("block"), asked, then: then)
    }
}

private struct Heading: View {
    let talk: Talk
    @Environment(Core.self) private var core
    @Environment(\.flights) private var flights
    @State private var renaming = false
    @State private var name = ""
    @State private var comparing = false

    var body: some View {
        VStack(spacing: 8) {
            if let photo = talk.contact?.photo {
                Button { core.go(.portrait(talk.id, photo)) } label: { Face(talk: talk, size: 112).flies(photo.blob, flights) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(said("open_photo"))
            } else {
                Face(talk: talk, size: 112)
            }
            if let c = talk.contact {
                // The name is changed where it is seen: by tapping it.
                Button {
                    (name, renaming) = (c.name, true)
                } label: {
                    HStack(spacing: 8) {
                        Text(c.name).font(.loud(26))
                        Image(systemName: "pencil").foregroundStyle(Ink.faint)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint(said("rename"))
                if c.confirmed {
                    if let calls = c.calls { Text(said("calls_themselves", calls)).font(.caption).foregroundStyle(Ink.faint) }
                    checked(c)
                    if !c.about.isEmpty { Text(c.about) }
                } else {
                    Text(talk.standing).foregroundStyle(Ink.faint)
                }
                if let photo = c.photo { Since(photo: photo).foregroundStyle(Ink.faint) }
            } else {
                Text(talk.title).font(.loud(26))
                Text(talk.standing).foregroundStyle(Ink.faint)
            }
        }
        .multilineTextAlignment(.center)
        .alert(said("rename"), isPresented: $renaming) {
            TextField(said("contact_name"), text: $name)
            Button(said("save")) {
                // Everything was erased: the old name stays. Nothing was changed: a name of their own may have come meanwhile.
                if !name.isBlank, name != talk.name { core.tell { [name, id = talk.id] in try $0.rename(contact: id, name: name) } }
            }
            Button(said("cancel"), role: .cancel) {}
        }
        .sheet(isPresented: $comparing) { SafetyCode(id: talk.id) }
    }

    /// Whether the code was compared, and by a tap the code itself.
    private func checked(_ c: Contact) -> some View {
        Button { comparing = true } label: {
            Label {
                Text([talk.standing, c.verified ? said("verified") : ""].filter { !$0.isEmpty }.joined(separator: " · "))
            } icon: {
                Image(systemName: c.verified ? "lock.fill" : "lock.open.trianglebadge.exclamationmark").contentTransition(.symbolEffect(.replace))
            }
            .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.glass)
        .accessibilityHint(said("safety_code"))
        .accessibilityIdentifier("safety")
    }
}

/// The code that both sides compare, over the chat.
struct SafetyCode: View {
    let id: Int64
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var mark: String?
    @State private var shown = false
    @State private var same = false
    @State private var wrong = ""
    @State private var busy = false
    @ScaledMetric(relativeTo: .title3) private var column = 72.0

    var body: some View {
        // Hidden again, the chat has nothing to show here.
        let c = core.talks?.first { $0.id == id }?.contact
        NavigationStack {
            Form {
                if let c, let code {
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: column))], spacing: 8) {
                            ForEach(Array(code.split(separator: " ").enumerated()), id: \.offset) { Text($1).font(.title3.monospacedDigit()) }
                        }
                        .accessibilityElement()
                        .accessibilityLabel(Text(code).speechSpellsOutCharacters())
                        Text(said("code_about")).font(.subheadline).foregroundStyle(Ink.faint)
                    }
                    if !wrong.isEmpty { Warning(wrong).bare() }
                    // Once the code matches there is nothing left to compare.
                    if c.verified {
                        if same { Section { Label(said("code_same"), systemImage: "checkmark.seal.fill").foregroundStyle(Ink.primary) } }
                    } else {
                        Section {
                            Finder(live: true) { seen, _ in compare(seen) }
                            Button(said(shown ? "hide_code" : "show_code"), systemImage: "qrcode") { shown.toggle() }
                            if shown, let mark { Code(text: mark).padding(.vertical, 8).frame(maxWidth: .infinity) }
                        }
                    }
                    Section {
                        Toggle(said("code_matches"), isOn: Binding { c.verified } set: { on in
                            (same, wrong) = (false, "")
                            core.tell { try $0.verify(contact: id, verified: on) }
                        })
                    }
                }
            }
            .disabled(busy)
            .page(said("safety_code"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
            .animation(.glide, value: shown)
            .animation(.glide, value: c?.verified)
        }
        .task {
            code = await core.ask { try $0.safetyCode(contact: id) } ?? nil
            mark = await core.ask { try $0.safetyMark(contact: id) } ?? nil
        }
        .onChange(of: core.concealed) { dismiss() }
    }

    private func compare(_ seen: String) {
        busy = true
        Task {
            // It may be a code of another kind: what the core says of it belongs right here, a notice would be under this sheet.
            let done: (Bool, String)? = await core.ask {
                do { return (try $0.compare(contact: id, scanned: seen), "") } catch Trouble.Said(let message) { return (false, message) }
            }
            if let done {
                same = done.0
                wrong = done.0 ? "" : done.1.isEmpty ? said("code_differs") : done.1
            }
            busy = false
        }
    }
}

/// The lifetime of new messages in the conversation.
private struct Fading: View {
    let id: Int64
    let ours: Bool
    /// Who sets it, if not we.
    var why = "fading_led"
    @Environment(Core.self) private var core
    @State private var now: Int32 = 0

    var body: some View {
        Section {
            if ours {
                Picker(selection: Binding { now } set: { seconds in core.tell { try $0.setTimer(chat: id, seconds: seconds) } }) {
                    // Another client could set a lifetime that is not in our list.
                    ForEach(Set(usualSpans() + [now]).sorted(), id: \.self) { Text($0 == 0 ? said("off") : span($0)).tag($0) }
                } label: {
                    Label(said("fading_after"), systemImage: "timer")
                }
            } else {
                LabeledContent(said(why), value: now == 0 ? said("off") : span(now))
            }
        } header: {
            Text(said("fading"))
        } footer: {
            Text(said("fading_about"))
        }
        .task { await core.watch(id) { [id] in try $0.timer(chat: id) } then: { now = $0 } }
    }
}

private struct Crowd: View {
    let group: Group
    let trouble: String?
    @Environment(Core.self) private var core
    @State private var removing: Member?
    @State private var blocking: Member?
    @State private var leaving = false

    private var leads: Bool { group.leads && group.standing == .member }

    var body: some View {
        if let trouble { Warning(trouble).bare() }
        if group.unsure {
            Section {
                Text(said("group_unsure_about"))
                Button(said("group_confirm")) { core.tell { [id = group.id] in try $0.confirmGroup(group: id) } }
            }
        }
        Section(said("members_title")) { ForEach(group.members, id: \.peer) { line($0) } }
            .sure(said("remove_who", removing?.name ?? ""), said("remove_about"), said("remove"), Binding { removing != nil } set: { if !$0 { removing = nil } }) {
                if let m = removing { core.tell { [id = group.id] in try $0.removeMember(group: id, peer: m.peer) } }
            }
            .blocks(Binding { blocking != nil } set: { if !$0 { blocking = nil } }) {
                if let m = blocking { core.tell { [peer = m.peer] in try $0.blockMember(peer: peer, on: true) } }
            }
        if leads {
            if !group.invited.isEmpty { Section(said("not_answered")) { ForEach(group.invited, id: \.peer) { line($0) } } }
            let inside = (group.members + group.invited).compactMap(\.contact)
            let free = (core.talks ?? []).compactMap(\.contact).filter { $0.confirmed && !inside.contains($0.id) }
            Section(said("call")) {
                if free.isEmpty { Text(said("call_nobody")).foregroundStyle(Ink.faint) }
                ForEach(free, id: \.id) { c in
                    HStack {
                        Face(talk: Talk(kind: .person(c)), size: 36)
                        VStack(alignment: .leading) {
                            Text(c.name)
                            if !c.verified { Text(said("unverified")).font(.caption).foregroundStyle(Ink.faint) }
                        }
                        Spacer()
                        Button(said("call_who", c.name), systemImage: "person.badge.plus") {
                            core.tell { [id = group.id] in try $0.callToGroup(group: id, contact: c.id) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        if group.standing == .member { Fading(id: group.id, ours: leads) }
        if group.standing != .out {
            Section {
                Button(said(group.leads ? "dissolve_group" : "leave_group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { leaving = true }
                    .tint(Ink.error)
                    .sure(
                        said(group.leads ? "dissolve_title" : "leave_title"), said(group.leads ? "dissolve_about" : "leave_about"),
                        said(group.leads ? "dissolve" : "leave"), $leaving
                    ) {
                        core.tell { [group] in
                            if group.standing == .invited { _ = try $0.declineGroup(group: group.id) } else { try $0.leaveGroup(group: group.id) }
                        }
                    }
            }
        }
    }

    private func line(_ m: Member) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(m.name)
                Text(said(m.me ? "you" : m.blocked ? "person_blocked" : m.contact == nil ? "not_met" : m.verified ? "verified" : "unverified") + (m.leader ? " · \(said("leader"))" : ""))
                    .font(.caption).foregroundStyle(Ink.faint)
            }
            Spacer()
            if let contact = m.contact, !m.me {
                Button(said("write_who", m.name), systemImage: "paperplane") { write(contact) }
            }
            if !m.me {
                Button(said(m.blocked ? "unblock" : "block"), systemImage: m.blocked ? "arrow.uturn.backward" : "hand.raised") {
                    if m.blocked { core.tell { [peer = m.peer] in try $0.blockMember(peer: peer, on: false) } } else { blocking = m }
                }
            }
            if leads, !m.me { Button(said("remove_who", m.name), systemImage: "xmark") { removing = m } }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private func write(_ contact: Int64) {
        let then = core.concealed
        Task {
            // Left meanwhile, and the contact may be hidden again.
            guard await core.ask({ try $0.showContact(contact: contact) }) != nil, core.concealed == then, core.pages.last == .about(group.id) else { return }
            core.visit(contact)
        }
    }
}

private struct Feed: View {
    let channel: Channel
    @Environment(Core.self) private var core

    var body: some View {
        if channel.broken { Warning(said("broken_about")).bare() }
        Section { Shared(link: channel.link).bare() } footer: { Text(said("channel_link_about")) }
        if channel.mine {
            Section {
                Toggle(isOn: Binding { channel.reactions } set: { on in core.tell { [id = channel.id] in try $0.setChannelReactions(channel: id, on: on) } }) {
                    Label {
                        VStack(alignment: .leading) {
                            Text(said("channel_react"))
                            Text(said("channel_react_about")).font(.caption).foregroundStyle(Ink.faint)
                        }
                    } icon: {
                        Image(systemName: "face.smiling")
                    }
                }
            } footer: {
                Text(said("channel_counts_about"))
            }
        }
    }
}

import SwiftUI

/// How many letters to show at once and how many to add on the way up.
private let portion: Int32 = 60

/// A chat. `at` is the letter to open it at.
struct ChatPage: View {
    let id: Int64
    let at: Int64?
    @Environment(Core.self) private var core
    @State private var rows: [Row]?
    @State private var limit = portion
    @State private var place = ScrollPosition(idType: Int64.self, edge: .bottom)
    @State private var visible: Set<Int64> = []
    @State private var read: Set<Int64> = []
    @State private var low: Int64?
    @State private var timer: Int32 = 0
    @State private var pins: [Letter] = []
    /// The letter being answered.
    @State private var reply: Letter?
    /// The letter whose actions are open, the one about to be deleted and the one that is pointed at.
    @State private var chosen: Int64?
    @State private var deleting: Letter?
    @State private var reacting: Letter?
    @State private var lit: Int64?
    /// Letters whose hidden words have been uncovered, and long ones shown in full.
    @State private var bare: Set<Int64> = []
    @State private var whole: Set<Int64> = []
    @State private var leaving: URL?

    private var atEnd: Bool { rows?.last.map { visible.contains($0.id) } ?? true }

    var body: some View {
        if let talk = core.talks?.first(where: { $0.id == id }) {
            page(talk)
                .toolbar {
                    ToolbarItem(placement: .principal) { top(talk) }
                    if timer > 0 {
                        ToolbarItem(placement: .topBarTrailing) { Button(said("fading"), systemImage: "timer") { core.go(.about(id)) } }
                    }
                }
                .toolbarTitleDisplayMode(.inline)
                .task(id: limit) { await core.watch(id) { [id, limit] in try $0.messages(chat: id, limit: limit) } then: { take($0) } }
                .task { await core.watch(id) { [id] in try $0.timer(chat: id) } then: { now in withAnimation(.leap) { timer = now } } }
                .task { await core.watch(id) { [id] in try $0.pinned(chat: id) } then: { now in withAnimation(.glide) { pins = now } } }
                .task { if let at { await aim(at) } }
                .onChange(of: Watching(seen: visible, rows: rows, here: !core.covered && !core.hidden), initial: true) { report() }
        }
    }

    private func page(_ talk: Talk) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows ?? []) { row in
                    line(row, talk)
                        .background(Ink.warmSoft.opacity(lit == row.id ? 0.7 : 0), in: .rect(cornerRadius: 20, style: .continuous))
                        // A letter grows out of the corner it came from.
                        .transition(.scale(scale: 0.4, anchor: row.letter.outgoing ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($place, anchor: .bottom)
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.1) { now in
            visible = Set(now)
            // Older ones are fetched before the person gets to the edge.
            if let rows, rows.count >= Int(limit), rows.prefix(10).contains(where: { visible.contains($0.id) }) { limit += portion }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Ink.ground)
        .overlay { if rows?.isEmpty == true { Quietness(talk: talk).transition(.opacity) } }
        .overlay(alignment: .bottomTrailing) {
            if !atEnd {
                Button(said("to_latest"), systemImage: "chevron.down") { withAnimation(.glide) { place.scrollTo(edge: .bottom) } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .padding(16)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.leap, value: atEnd)
        .safeAreaBar(edge: .top) {
            if let pin = pins.last { Pin(letter: pin, count: pins.count) { Task { await aim(pin.seq) } } off: { core.tell { [id] in try $0.pinLetter(chat: id, seq: pin.seq, on: false) } } }
        }
        .safeAreaBar(edge: .bottom) { Bottom(talk: talk, reply: $reply) }
        .environment(\.openURL, OpenURLAction { url in
            leaving = url
            return .handled
        })
        .onChange(of: leaving) {
            // Our own links lead to a page of ours.
            guard let link = leaving?.absoluteString, link.hasPrefix("msgr") else { return }
            (leaving, core.arrived) = (nil, link)
            core.go(.open)
        }
        .alert(said("open_site"), isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving) { site in
            Button(said("open")) { UIApplication.shared.open(site) }
            Button(said("copy")) { core.copy(site.absoluteString) }
            Button(said("cancel"), role: .cancel) {}
        } message: { site in
            // The address may be long, so it comes last.
            Text([said("site_about"), name(of: site).map { said("site_name", $0) }, site.absoluteString].compactMap(\.self).joined(separator: "\n\n"))
        }
        .sheet(item: $reacting) { m in
            Board(marked: Set(m.reactions.filter(\.mine).map(\.emoji))) { core.react(id, m, $0) }
        }
        .sure(said("delete_here"), said(deletion(talk)), said("delete"), Binding { deleting != nil } set: { if !$0 { deleting = nil } }) {
            if let m = deleting { core.tell { [id] in try $0.removeLetter(chat: id, seq: m.seq) } }
        }
    }

    /// The letters that an address is written with may look like those of another one.
    private func name(of site: URL) -> String? {
        for case .text(_, let links, _, _) in (rows ?? []).map(\.letter.content) {
            if let link = links.first(where: { URL(string: $0.address) == site }) { return link.name }
        }
        return nil
    }

    private func deletion(_ talk: Talk) -> String {
        if case .feed(let c) = talk.kind, c.mine { return "delete_post" }
        return deleting?.outgoing == true && deleting?.fate != .delivered ? "delete_going" : "delete_here_about"
    }

    private func top(_ talk: Talk) -> some View {
        Button { core.go(.about(id)) } label: {
            HStack(spacing: 10) {
                Face(talk: talk, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(talk.title).font(.headline).lineLimit(1)
                    if !talk.standing.isEmpty {
                        Text(talk.standing).font(.caption2).foregroundStyle(Ink.faint).lineLimit(1).contentTransition(.opacity).animation(.glide, value: talk.standing)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(said("details"))
        .accessibilityIdentifier("top")
    }

    @ViewBuilder private func line(_ row: Row, _ talk: Talk) -> some View {
        let m = row.letter
        VStack(spacing: 0) {
            if let day = row.day {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(Ink.theirs, in: .capsule)
                    .padding(.vertical, 12)
            }
            if m.content.isEvent {
                let who = m.from ?? (m.outgoing ? said("you") : talk.title)
                Button {
                    if case .pinned(let seq, _) = m.content { Task { await aim(seq) } }
                } label: {
                    Text("\(who): \(m.content.gist)").font(.caption.weight(.medium)).foregroundStyle(Ink.faint).multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 8)
            } else {
                Bubble(
                    row: row, talk: talk, bare: bare.contains(m.seq), whole: whole.contains(m.seq),
                    pinned: pins.contains { $0.seq == m.seq }, open: Binding { chosen == m.seq } set: { chosen = $0 ? m.seq : nil }
                ) { deed in
                    switch deed {
                    case .reply: reply = m
                    case .delete: deleting = m
                    case .react: reacting = m
                    case .uncover: bare.insert(m.seq)
                    case .whole: withAnimation(.glide) { _ = whole.insert(m.seq) }
                    case .original: if let quote = m.quote { Task { await aim(quote.seq) } }
                    }
                }
                .padding(.top, row.first ? 10 : 3)
            }
        }
    }

    private func take(_ letters: [Letter]) {
        let new = Row.all(letters)
        guard let old = rows else { return rows = new }
        // Only what comes while we watch moves. Our own letter is always gone to, another one only from the end of the chat.
        let end = old.last?.id ?? 0
        let ours = new.contains { $0.letter.outgoing && $0.id > end }
        let follows = ours || atEnd
        withAnimation(.leap) { rows = new }
        if follows, new.last?.id != old.last?.id { withAnimation(.glide) { place.scrollTo(edge: .bottom) } }
    }

    /// Shows a letter, however far above it is.
    private func aim(_ seq: Int64) async {
        guard let depth = await core.ask({ [id] in try $0.depth(chat: id, seq: seq) }), depth > 0 else { return core.say(said("no_original")) }
        if depth > limit { limit = depth + portion }
        // The rows come with the next reading.
        for _ in 0..<50 where rows?.contains(where: { $0.id == seq }) != true { try? await Task.sleep(for: .milliseconds(40)) }
        withAnimation(.glide) { place.scrollTo(id: seq, anchor: .center) }
        withAnimation(.easeIn(duration: 0.3)) { lit = seq }
        try? await Task.sleep(for: .seconds(1))
        withAnimation(.easeOut(duration: 0.6)) { lit = nil }
    }

    // MARK: What has been read

    private struct Watching: Equatable {
        let seen: Set<Int64>
        let rows: [Row]?
        let here: Bool
    }

    /// Only what has been on the screen counts as read: letters below stay new and do not start to fade.
    private func report() {
        guard let rows, !core.covered, !core.hidden, rows.news(visible, before: read, low: low) else { return }
        let now = rows.filter { visible.contains($0.id) }.map(\.id)
        let (end, last) = (now.last ?? 0, max(read.max() ?? 0, now.max() ?? 0))
        Task {
            guard await core.ask({ [id] in try $0.markRead(chat: id, seen: end, newest: last, shown: now) }) != nil else { return }
            // Without those that are gone: a chat may stay open for days.
            read = Set(rows.map(\.id)).intersection(read.union(now))
            low = end
        }
    }
}

extension Core {
    /// Words of a letter go to the clipboard of this phone only, and not for long.
    func copy(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
        say(said("copied"))
    }
}

/// An empty conversation says what to do next.
private struct Quietness: View {
    let talk: Talk

    private var text: String? {
        switch talk.kind {
        case .person(let c): said(c.expired ? "expired" : c.confirmed ? "empty_chat" : "empty_awaiting")
        case .crowd(let g): g.standing == .member ? said("empty_chat") : nil
        case .feed(let c): said(c.mine ? "empty_mine" : "empty_channel")
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Face(talk: talk, size: 96).arrives(0)
            if let text { Text(text).foregroundStyle(Ink.faint).arrives(1) } else { Text(talk.name).font(.loud(26)).arrives(1) }
        }
        .multilineTextAlignment(.center)
        .padding(40)
    }
}

/// The pinned letter over the chat.
private struct Pin: View {
    let letter: Letter
    let count: Int
    let go: () -> Void
    let off: () -> Void
    @State private var asked = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: go) {
                HStack(spacing: 10) {
                    Image(systemName: "pin.fill").foregroundStyle(Ink.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(count > 1 ? said("pinned_letter_of", count, count) : said("pinned_letter")).font(.caption.weight(.semibold)).foregroundStyle(Ink.primary)
                        Text(letter.content.gist).font(.subheadline).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            Button(said("unpin_letter"), systemImage: "xmark") { asked = true }.labelStyle(.iconOnly).foregroundStyle(Ink.faint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        .sure(said("unpin_sure"), said("unpin_about"), said("unpin_letter"), $asked, then: off)
    }
}

/// What a person does with a letter.
private enum Deed { case reply, delete, react, uncover, whole, original }

private struct Bubble: View {
    let row: Row
    let talk: Talk
    let bare: Bool
    let whole: Bool
    let pinned: Bool
    @Binding var open: Bool
    let act: (Deed) -> Void
    @Environment(Core.self) private var core
    @State private var pulled = 0.0
    @State private var foot = 0.0

    private static let edge = 56.0

    private var m: Letter { row.letter }
    private var ink: Color { m.outgoing ? Ink.onPrimarySoft : Color.primary }

    private var shape: UnevenRoundedRectangle {
        let (big, small) = (20.0, 7.0)
        let (up, down) = (row.first ? big : small, row.last ? big : small)
        return m.outgoing
            ? UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: big, bottomTrailingRadius: down, topTrailingRadius: up, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: up, bottomLeadingRadius: down, bottomTrailingRadius: big, topTrailingRadius: big, style: .continuous)
    }

    var body: some View {
        VStack(alignment: m.outgoing ? .trailing : .leading, spacing: -5) {
            letter
            if !m.reactions.isEmpty { Reactions(letter: m, chat: talk.id, ours: talk.reacts).padding(.horizontal, 8).zIndex(1) }
        }
        .frame(maxWidth: 320, alignment: m.outgoing ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: m.outgoing ? .trailing : .leading)
        .offset(x: pulled)
        .overlay(alignment: .trailing) {
            let part = min(-pulled / Self.edge, 1)
            Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(Ink.primary).opacity(part).scaleEffect(part).accessibilityHidden(true)
        }
        .contentShape(.rect)
        .gesture(Pull { by in
            let next = max(by * 0.7, -Self.edge * 1.3)
            // A click under the finger: it can be let go from here.
            if (pulled > -Self.edge) != (next > -Self.edge) { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            pulled = next
        } ended: {
            if pulled <= -Self.edge { act(.reply) }
            withAnimation(.leap) { pulled = 0 }
        }, isEnabled: talk.reacts)
        .animation(.leap, value: m.reactions)
    }

    private var letter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if row.first, !m.outgoing, let from = m.from { Text(from).font(.caption.weight(.semibold)).foregroundStyle(Ink.primary) }
            if let tale = m.tale { Text(m.about(tale)).font(.caption).foregroundStyle(Ink.faint) }
            if let quote = m.quote {
                Quoted(who: quote.outgoing ? said("you") : quote.from ?? talk.title, what: quote.content.gist).onTapGesture { act(.original) }
            } else if m.answers {
                Quoted(who: "", what: said("no_original"))
            }
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(ink)
        .background(m.outgoing ? Ink.primarySoft : Ink.theirs, in: shape)
        .contentShape(shape)
        .onTapGesture { if veiled { act(.uncover) } }
        .onLongPressGesture(minimumDuration: 0.3) { open = true }
        .sensoryFeedback(.impact, trigger: open) { _, now in now }
        .popover(isPresented: $open) { Deeds(letter: m, talk: talk, pinned: pinned, veiled: veiled, close: { open = false }, act: act).presentationCompactAdaptation(.popover) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: said("actions")) { open = true }
        .accessibilityAction(named: said("reply")) { if talk.reacts { act(.reply) } }
    }

    private var veiled: Bool { if case .text(let words, _, _, _) = m.content { !bare && words.marks.contains(where: \.hidden) } else { false } }

    private var spoken: String {
        let who = m.outgoing ? said("you") : m.from ?? talk.title
        let what = if bare, case .text(let words, _, _, _) = m.content { words.text } else { m.content.gist }
        return "\(who): \(what), \(time)" + (m.outgoing ? ", \(said(m.fate.name))" : "")
    }

    private var time: String { Date(timeIntervalSince1970: Double(m.timeMs) / 1000).formatted(date: .omitted, time: .shortened) }

    @ViewBuilder private var content: some View {
        switch m.content {
        case .text(let words, let links, _, let short):
            let cut = whole ? nil : short
            ZStack(alignment: .bottomTrailing) {
                Lettering(words: cut ?? words, links: links, bare: bare, foot: cut == nil ? foot + 8 : 0, ink: ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: foot, alignment: .leading)
                if cut == nil { footing }
            }
            if cut != nil {
                HStack {
                    Button(said("in_full")) { act(.whole) }.font(.subheadline.weight(.semibold))
                    Spacer()
                    footing
                }
            }
        default:
            // shortcut: only text is opened here so far, of the rest the line tells what it is; the next step shows them.
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Label(m.content.gist, systemImage: m.content.sign).font(.subheadline)
                footing
            }
        }
    }

    private var footing: some View {
        HStack(spacing: 4) {
            if m.lasts > 0 { Ring(letter: m) }
            if m.missed > 0 { Text(said("missed", m.missed)) }
            Text(time)
            if m.outgoing { Ticks(fate: m.fate) }
        }
        .font(.caption2)
        .foregroundStyle(ink.opacity(0.65))
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { foot = $0 }
    }
}

private extension Content {
    var sign: String {
        switch self {
        case .photo: "photo"
        case .voice: "waveform"
        case .video: "film"
        case .circle: "video.circle"
        case .file: "doc"
        case .spot, .place: "mappin.and.ellipse"
        case .checklist: "checklist"
        case .sticker, .ownSticker, .pack: "face.smiling"
        default: "text.bubble"
        }
    }
}

private extension Fate {
    var name: String {
        switch self {
        case .waiting, .received: "waiting"
        case .sent: "sent"
        case .delivered: "delivered"
        case .failed: "failed"
        case .cancelled: "given_up"
        }
    }
}

/// The message being answered: whose and what about.
private struct Quoted: View {
    let who: String
    let what: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if !who.isEmpty { Text(who).font(.caption.weight(.semibold)).foregroundStyle(Ink.primary).lineLimit(1) }
            Text(what).font(.caption).lineLimit(2).opacity(0.8)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .overlay(alignment: .leading) { Rectangle().fill(Ink.primary).frame(width: 3) }
        .background(Ink.ground.opacity(0.5))
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
    }
}

/// How far a letter has got. The ticks are drawn as by a pen.
private struct Ticks: View {
    let fate: Fate

    var body: some View {
        ZStack {
            switch fate {
            case .waiting: Image(systemName: "clock").transition(.scale.combined(with: .opacity))
            case .failed, .cancelled: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Ink.error).transition(.scale)
            case .sent, .delivered, .received:
                Tick().trim(to: 1).stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).transition(.opacity)
            }
            Tick().trim(to: fate == .delivered ? 1 : 0).stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).offset(x: 5)
        }
        .frame(width: 17, height: 11, alignment: .leading)
        .animation(.easeOut(duration: 0.45), value: fate)
        .accessibilityHidden(true)
    }
}

private struct Tick: SwiftUI.Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 1, y: rect.midY + 0.5))
            path.addLine(to: CGPoint(x: 4, y: rect.midY + 3.5))
            path.addLine(to: CGPoint(x: 10.5, y: rect.midY - 4))
        }
    }
}

/// How long a letter has left: the ring melts along with the time.
private struct Ring: View {
    let letter: Letter

    var body: some View {
        TimelineView(.periodic(from: .now, by: min(max(Double(letter.lasts) / 100, 1), 60))) { time in
            let left = letter.dueMs.map { (Double($0) / 1000 - time.date.timeIntervalSince1970) / Double(letter.lasts) } ?? 1
            Circle().trim(to: min(max(left, 0), 1)).stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: left)
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

/// Reactions under a letter: one's own is highlighted, a tap puts the same one or removes one's own.
private struct Reactions: View {
    let letter: Letter
    let chat: Int64
    let ours: Bool
    @Environment(Core.self) private var core

    var body: some View {
        HStack(spacing: 4) {
            ForEach(letter.reactions, id: \.emoji) { r in
                Button { core.react(chat, letter, r.emoji) } label: {
                    HStack(spacing: 4) {
                        Text(r.emoji)
                        if r.count > 1 { Text("\(r.count)").font(.caption.weight(.medium)).contentTransition(.numericText(value: Double(r.count))) }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(r.mine ? Ink.warmSoft : Ink.card, in: .capsule)
                    .overlay(Capsule().stroke(Ink.ground, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .disabled(!ours)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
                .accessibilityLabel("\(said("react")): \(r.emoji) \(r.count)")
            }
        }
    }
}

extension Core {
    func react(_ chat: Int64, _ m: Letter, _ emoji: String) {
        let mine = m.reactions.contains { $0.mine && $0.emoji == emoji }
        tell { try $0.react(chat: chat, seq: m.seq, emoji: mine ? "" : emoji) }
    }
}

/// What to do with a letter: the reactions pop out one after another, and under them stand the deeds.
private struct Deeds: View {
    let letter: Letter
    let talk: Talk
    let pinned: Bool
    let veiled: Bool
    let close: () -> Void
    let act: (Deed) -> Void
    @Environment(Core.self) private var core

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if talk.reacts {
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(Array(usual.enumerated()), id: \.element) { i, emoji in
                            Button {
                                core.react(talk.id, letter, emoji)
                                close()
                            } label: {
                                Text(emoji).font(.title).frame(width: 46, height: 46)
                                    .background(letter.reactions.contains { $0.mine && $0.emoji == emoji } ? Ink.warmSoft : .clear, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .modifier(Pops(order: i))
                        }
                        Button(said("more_reactions"), systemImage: "plus") {
                            close()
                            act(.react)
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(Ink.faint)
                        .frame(width: 46, height: 46)
                    }
                    .padding(.horizontal, 8)
                }
                .scrollIndicators(.hidden)
                .padding(.vertical, 6)
                Divider()
                deed("reply", "arrowshape.turn.up.left") { act(.reply) }
                deed(pinned ? "unpin_letter" : "pin_letter", pinned ? "pin.slash" : "pin") {
                    core.tell { [id = talk.id, seq = letter.seq, pinned] in try $0.pinLetter(chat: id, seq: seq, on: !pinned) }
                }
            }
            if veiled { deed("show_hidden", "eye") { act(.uncover) } }
            if case .text(let words, _, _, _) = letter.content { deed("copy", "doc.on.doc") { core.copy(words.text) } }
            if letter.outgoing, letter.fate == .waiting {
                deed("cancel_sending", "xmark.circle") { core.tell { [id = talk.id, seq = letter.seq] in try $0.cancelSending(chat: id, seq: seq) } }
            }
            deed("delete_here", "trash", Ink.error) { act(.delete) }
        }
        .frame(width: 280)
        .padding(.vertical, 4)
    }

    /// Our own one first: it is taken off here too, though it may be none of the usual.
    private var usual: [String] {
        let mine = letter.reactions.first(where: \.mine)?.emoji
        return (mine.map { [$0] } ?? []) + usualReactions().filter { $0 != mine }
    }

    private func deed(_ name: String, _ icon: String, _ tint: Color = .primary, _ work: @escaping () -> Void) -> some View {
        Button {
            close()
            work()
        } label: {
            Label(said(name), systemImage: icon).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .padding(.horizontal, 18)
    }
}

/// Jumps out of nothing, each a little after the one before.
private struct Pops: ViewModifier {
    let order: Int
    @State private var here = false

    func body(content: Content) -> some View {
        content.scaleEffect(here ? 1 : 0).onAppear { withAnimation(.spring(duration: 0.45, bounce: 0.5).delay(Double(order) * 0.025)) { here = true } }
    }
}

/// A pull to the left, to answer. To the right the system itself goes back.
private struct Pull: UIGestureRecognizerRepresentable {
    let moved: (Double) -> Void
    let ended: () -> Void

    init(moved: @escaping (Double) -> Void, ended: @escaping () -> Void) { (self.moved, self.ended) = (moved, ended) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .changed: moved(min(pan.translation(in: pan.view).x, 0))
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }

    /// The list goes on scrolling under a finger that moves up or down.
    final class Judge: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x < 0 && abs(speed.x) > abs(speed.y) * 1.5
        }
    }
}

/// The lower edge of a chat: the entry, an invitation to answer, or why one cannot write here.
private struct Bottom: View {
    let talk: Talk
    @Binding var reply: Letter?

    var body: some View {
        SwiftUI.Group {
            if case .crowd(let g) = talk.kind, g.standing == .invited { Invited(talk: talk) } else if talk.ready { Writer(talk: talk, reply: $reply) } else { Silence(talk: talk) }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

private struct Writer: View {
    let talk: Talk
    @Binding var reply: Letter?
    @Environment(Core.self) private var core
    @State private var text = ""
    /// No writing before the draft is loaded: it would land on top of the typed text.
    @State private var ready = false
    @State private var busy = false
    @FocusState private var here: Bool
    @Namespace private var space

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    if let reply { replying(reply).transition(.move(edge: .bottom).combined(with: .opacity)) }
                    TextField(said("message"), text: $text, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($here)
                        .disabled(!ready)
                        .writingToolsBehavior(.disabled)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .accessibilityIdentifier("entry")
                }
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24, style: .continuous))
                .glassEffectID("entry", in: space)
                if !text.isBlank {
                    Button(said("send"), systemImage: "arrow.up", action: send)
                        .labelStyle(.iconOnly)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Ink.onPrimary)
                        .frame(width: 48, height: 48)
                        .glassEffect(.regular.tint(Ink.primary).interactive(), in: .circle)
                        .glassEffectID("send", in: space)
                        .glassEffectTransition(.matchedGeometry)
                        .accessibilityIdentifier("send")
                }
            }
        }
        .animation(.leap, value: text.isBlank)
        .animation(.glide, value: reply?.seq)
        .onChange(of: reply?.seq) { _, now in if now != nil { here = true } }
        .task { await load() }
        .onChange(of: text) { _, now in if ready { core.keepDraft(talk.id, Words(text: now, marks: [])) } }
    }

    private func load() async {
        // Not read: writing now would land on top of it.
        while !Task.isCancelled {
            if let draft = await core.draft(talk.id) {
                text = draft.text
                // The change above is no typing.
                await Task.yield()
                return ready = true
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func replying(_ m: Letter) -> some View {
        HStack(spacing: 8) {
            Quoted(who: m.outgoing ? said("you") : m.from ?? talk.title, what: m.content.gist)
            Spacer(minLength: 0)
            Button(said("no_reply"), systemImage: "xmark") { reply = nil }.labelStyle(.iconOnly).foregroundStyle(Ink.faint)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.top, 10)
    }

    private func send() {
        guard !busy else { return }
        busy = true
        let (now, to) = (text, reply?.seq)
        Task {
            // The field is cleared only when the message is in the database.
            if await core.send(talk.id, to: to, Words(text: now, marks: [])) {
                if reply?.seq == to { reply = nil }
                if text == now { text = "" }
            }
            busy = false
        }
    }
}

/// An invitation to a group.
private struct Invited: View {
    let talk: Talk
    @Environment(Core.self) private var core
    @State private var me = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(talk.standing).font(.title3.weight(.semibold))
            Text(said("accept_about")).font(.subheadline)
            Text(said("accept_codes")).font(.subheadline).foregroundStyle(Ink.faint)
            TextField(said("group_me"), text: $me).boxed()
            Main(said("join"), enabled: !me.isBlank) { core.tell { [id = talk.id, me] in try $0.joinGroup(group: id, me: me) } }
            Quiet(said("decline")) {
                core.pages = []
                core.tell { [id = talk.id] in _ = try $0.declineGroup(group: id) }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 32, style: .continuous))
        .task { if let own = await core.ask({ try $0.myName() }) ?? nil, me.isEmpty { me = own } }
    }
}

/// Why one cannot write here.
private struct Silence: View {
    let talk: Talk
    @Environment(Core.self) private var core

    var body: some View {
        VStack(spacing: 4) {
            if case .feed(let c) = talk.kind { Text(said(c.broken ? "broken_about" : "read_only")) } else { Text(talk.standing) }
            if case .crowd(let g) = talk.kind, g.unsure { Quiet(said("members_title")) { core.go(.about(talk.id)) } }
        }
        .font(.subheadline)
        .foregroundStyle(Ink.faint)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

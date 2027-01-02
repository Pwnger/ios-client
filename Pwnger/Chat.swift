import SwiftUI

/// How many letters to show at once and how many to add on the way up.
private let portion: Int32 = 60

/// A chat. `at` is the letter to open it at.
struct ChatPage: View {
    let id: Int64
    @Environment(Core.self) private var core
    @State private var rows: [Row]?
    @State private var limit = portion
    @State private var place = ScrollPosition(idType: Int64.self, edge: .bottom)
    /// The rows on the screen, and those of them whose letter itself is there: a row has a date above and reactions below.
    @State private var visible: Set<Int64> = []
    @State private var bodies: Set<Int64> = []
    @State private var atEnd = true
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var read: Set<Int64> = []
    @State private var low: Int64?
    @State private var timer: Int32 = 0
    @State private var pins: [Letter] = []
    /// The letter being answered.
    @State private var reply: Letter?
    /// The letter whose actions are open, the one about to be deleted and the one that is pointed at.
    @State private var chosen: Int64?
    @State private var deleting: Letter?
    @State private var complaining = false
    @State private var reacting: Letter?
    @State private var lit: Int64?
    /// The letter on the way to which we are. What is passed on the way has not been read.
    @State private var aim: Int64?
    /// Letters whose hidden words have been uncovered, and long ones shown in full.
    @State private var bare: Set<Int64> = []
    @State private var whole: Set<Int64> = []
    @State private var leaving: URL?
    /// Our open copy of a file that is being saved.
    @State private var lent: URL?
    /// A place that is about to be opened on a map.
    @State private var mapped: Point?
    /// A set of stickers from a letter.
    @State private var pack: Shown?
    /// Somebody's sticker that may become one of ours.
    @State private var keeping: Letter?
    @State private var seeking = false
    /// Something that the entry has opened lies over the letters.
    @State private var over = false
    @Environment(Player.self) private var player
    @Environment(Cinema.self) private var cinema

    init(id: Int64, at: Int64?) {
        self.id = id
        _aim = State(initialValue: at)
    }

    var body: some View {
        if let talk = core.talks?.first(where: { $0.id == id }) {
            page(talk)
                .toolbar {
                    ToolbarItem(placement: .principal) { top(talk) }
                    ToolbarItem(placement: .topBarTrailing) { Button(said("search"), systemImage: "magnifyingglass") { withAnimation(.glide) { seeking = true } } }
                    if timer > 0 {
                        ToolbarItem(placement: .topBarTrailing) { Button(said("fading"), systemImage: "timer") { core.go(.about(id)) } }
                    }
                }
                .toolbarTitleDisplayMode(.inline)
                .task(id: limit) { await core.watch(id) { [id, limit] in try $0.messages(chat: id, limit: limit) } then: { take($0) } }
                .task { await core.watch(id) { [id] in try $0.timer(chat: id) } then: { now in withAnimation(.leap) { timer = now } } }
                .task { await core.watch(id) { [id] in try $0.pinned(chat: id) } then: { now in withAnimation(.glide) { pins = now } } }
                .task(id: aim) { await reach() }
                .task(id: lit) {
                    guard lit != nil, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                    withAnimation(.easeOut(duration: 0.6)) { lit = nil }
                }
                .task(id: reply?.seq) {
                    guard let seq = reply?.seq else { return }
                    // Its time may run out while the answer is being written.
                    await core.watch(id) { [id] in try $0.isHere(chat: id, seq: seq) } then: { here in if !here, reply?.seq == seq { reply = nil } }
                }
                // Invited once more: that has a badge of its own.
                .onChange(of: talk.membership) { (read, low) = ([], nil) }
                // Nobody writes here any more, and the button that would stop a recording is gone.
                .onChange(of: talk.ready) {
                    guard !talk.ready else { return }
                    over = false
                    if core.studio.take?.chat == id { core.studio.rest() }
                }
                .onChange(of: Watching(seen: seen, rows: rows, membership: talk.membership, here: here), initial: true) { report() }
        }
    }

    /// The list appears together with its letters: one that fills up later lands below its own end.
    private func list(_ rows: [Row], _ talk: Talk) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    line(row, talk)
                        .background(Ink.warmSoft.opacity(lit == row.id ? 0.7 : 0), in: .rect(cornerRadius: 20, style: .continuous))
                        .padding(.horizontal, 12)
                        // A letter grows out of the corner it came from.
                        .transition(.scale(scale: 0.4, anchor: row.letter.outgoing ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($place, anchor: .bottom)
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { now in
            visible = Set(now)
            // Older ones are fetched before the person gets to the edge.
            if rows.count >= Int(limit), rows.prefix(10).contains(where: { visible.contains($0.id) }) { limit += portion }
        }
        // By the place and not by the last letter: that one may be taller than the screen.
        .onScrollGeometryChange(for: Frame.self) { Frame(end: $0.visibleRect.maxY > $0.contentSize.height + $0.contentInsets.bottom - 40, below: $0.contentInsets.bottom, tall: $0.containerSize.height) } action: { old, now in
            atEnd = now.end
            // The system keeps a short chat at its end neither over the panel nor over the keyboard: it goes out of sight.
            guard (old.below, old.tall) != (now.below, now.tall), place.edge == .bottom || old.end && aim == nil else { return }
            withAnimation(still ? nil : .smooth) { place.scrollTo(edge: .bottom) }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// How the letters stand: at their end or not, how much lies over them below, and how tall their frame is.
    private struct Frame: Equatable {
        let end: Bool
        let below: Double
        let tall: Double
    }

    private func page(_ talk: Talk) -> some View {
        ZStack { if let rows { list(rows, talk) } else { Color.clear } }
            .background(Ink.ground)
            .overlay { if rows?.isEmpty == true { Quietness(talk: talk).transition(.opacity) } }
            .overlay(alignment: .bottomTrailing) {
                if !atEnd {
                    Button(said("to_latest"), systemImage: "chevron.down") {
                        aim = nil
                        down()
                    }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .padding(16)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.leap, value: atEnd)
            // Under a circle that is being made VoiceOver must not find the letters either.
            .accessibilityHidden(staged)
            .overlay { if talk.ready { Staged(chat: id) } }
            .safeAreaBar(edge: .top) {
                if seeking {
                    Seek(chat: id) { aim = $0 } close: { withAnimation(.glide) { seeking = false } }.transition(.move(edge: .top).combined(with: .opacity))
                } else if let pin = pins.last {
                    Pin(letter: pin, count: pins.count, can: talk.ready) { aim = pin.seq } off: { core.tell { [id] in try $0.pinLetter(chat: id, seq: pin.seq, on: false) } }
                }
            }
            .safeAreaBar(edge: .bottom) { Bottom(talk: talk, seeking: seeking, reply: $reply, over: $over) }
            .modifier(Saving(file: $lent))
            .modifier(Mapping(at: $mapped))
            .lies(above: covered)
            // Nothing sounds on and nothing is recorded once the chat is out of sight.
            .onDisappear {
                // But not what the next page has begun to play by then: a voice for one viewing would be lost.
                if player.letter != nil || player.playing == core.studio.reviews[id]?.blob { player.stop() }
                if cinema.letter != nil { cinema.stop() }
                core.studio.rest()
                // Nobody looks after them here any more, and their time may come.
                if rows?.contains(where: { $0.letter.lasts > 0 }) == true { core.pictures.removeAllObjects() }
            }
            .onChange(of: core.closed) { if core.closed { player.stop() } }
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
            .sheet(item: $pack) { PackPage(place: $0.place) }
            .alert(said("sticker_add_sure"), isPresented: Binding { keeping != nil } set: { if !$0 { keeping = nil } }, presenting: keeping) { m in
                Button(said("sticker_add")) {
                    Task {
                        guard await core.ask({ [id] in try $0.addSticker(chat: id, seq: m.seq) }) != nil else { return }
                        core.sets += 1
                        core.say(said("sticker_added"))
                    }
                }
                Button(said("cancel"), role: .cancel) {}
            } message: { _ in
                Text(said("sticker_add_about"))
            }
            .sheet(item: $reacting) { m in
                Board(marked: Set(m.reactions.filter(\.mine).map(\.emoji))) { core.react(id, m, $0) }
            }
            .complaining($complaining)
            .sure(said("delete_here"), said(deletion(talk)), said("delete"), Binding { deleting != nil } set: { if !$0 { deleting = nil } }) {
                if let m = deleting { core.tell { [id] in try $0.removeLetter(chat: id, seq: m.seq) } }
            }
    }

    /// A circle that is being made or looked through lies over the letters.
    private var staged: Bool {
        guard core.talks?.first(where: { $0.id == id })?.ready == true else { return false }
        if let take = core.studio.take, take.chat == id { return take.film != nil }
        return core.studio.reviews[id].map { $0.circle && !$0.damaged && !$0.busy } ?? false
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
                    if case .pinned(let seq, _) = m.content { aim = seq }
                } label: {
                    Text("\(who): \(m.content.gist)").font(.caption.weight(.medium)).foregroundStyle(Ink.faint).multilineTextAlignment(.center)
                }
                .buttonStyle(.plain)
                .modifier(Seen(id: m.seq, all: $bodies))
                .padding(.vertical, 8)
            } else {
                Bubble(
                    row: row, talk: talk, bodies: $bodies, bare: bare.contains(m.seq), whole: whole.contains(m.seq),
                    pinned: pins.contains { $0.seq == m.seq }, open: Binding { chosen == m.seq } set: { chosen = $0 ? m.seq : nil }
                ) { deed in
                    switch deed {
                    case .reply: reply = m
                    case .delete: deleting = m
                    case .report: complaining = true
                    case .react: reacting = m
                    case .uncover: bare.insert(m.seq)
                    case .whole: withAnimation(.glide) { _ = whole.insert(m.seq) }
                    case .original: aim = m.quote?.seq
                    case .open: open(m)
                    case .save: save(m)
                    }
                }
                .padding(.top, row.first ? 10 : 3)
            }
        }
    }

    /// What a tap on an attachment does.
    private func open(_ m: Letter) {
        // Of the microphone and the loudspeaker one takes the sound away from the other: the recording is put aside first.
        if core.studio.take != nil { return core.studio.rest() }
        if Sealed.open(m) {
            let what: Single = switch m.content {
            case .voice: .sound
            case .video: .film
            case .circle: .circle
            case .place: .spot
            default: .photo
            }
            return core.go(.once(id, seq: m.seq, what))
        }
        switch m.content {
        case .spot: return mapped = Point(m.content)
        case .pack(_, _, _, true): return pack = Shown(place: .letter(id, seq: m.seq))
        // Somebody's sticker is looked at, and then it can be kept. Our own is ours already.
        case .ownSticker(_, _, _, _, true):
            guard !m.outgoing else { return }
            if core.settings.blur, !bare.contains(m.seq) {
                bare.insert(m.seq)
            } else {
                Task { if await core.ask({ [id] in try $0.hasSticker(chat: id, seq: m.seq) }) == false { keeping = m } }
            }
            return
        default: break
        }
        guard !m.once, case (let blob, true)? = m.content.file else { return }
        switch m.content {
        case .photo, .video:
            if core.settings.blur, !bare.contains(m.seq) { return _ = bare.insert(m.seq) }
            if case .photo = m.content { core.go(.photo(id, seq: m.seq, blob: blob)) } else { core.go(.watch(id, seq: m.seq, blob: blob)) }
        case .circle: if cinema.shows(blob) { cinema.toggle() } else { cinema.open(blob, letter: m.seq) }
        case .voice: if player.playing == blob { player.stop() } else { player.play(blob, letter: m.seq) { await core.ask { try $0.voice(blob: blob) } } }
        case .file: save(m)
        default: break
        }
    }

    /// Takes an attachment out of the database, for the phone to keep.
    private func save(_ m: Letter) {
        guard !m.once, case (let blob, true)? = m.content.file else { return }
        Task {
            switch m.content {
            case .photo: await core.save(photo: blob)
            case .video, .circle: await core.save(film: blob)
            case .voice:
                let time = Date(timeIntervalSince1970: Double(m.timeMs) / 1000).formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)", timeZone: .current, calendar: .current))
                let new = await core.lend(blob, as: "\(said("voice")) \(time).wav", sound: true)
                lent = Core.first(lent, new)
            case .file(_, let name, _, _):
                let new = await core.lend(blob, as: name)
                lent = Core.first(lent, new)
            default: break
            }
        }
    }

    private func take(_ letters: [Letter]) {
        let new = Row.all(letters)
        // Deleted, or its time is over: it must not sound on. What has only fallen out of this page goes on.
        if let heard = player.letter, !letters.contains(where: { $0.seq == heard }) { Task { if await gone(heard), player.letter == heard { player.stop() } } }
        if let seen = cinema.letter, !letters.contains(where: { $0.seq == seen }) { Task { if await gone(seen), cinema.letter == seen { cinema.stop() } } }
        guard let old = rows else { return rows = new }
        // The small pictures of those that are gone must not stay in memory. What has only fallen out of this page may.
        let (here, edge) = (Set(letters.map(\.seq)), letters.first?.seq ?? 0)
        if old.contains(where: { !here.contains($0.letter.seq) && ($0.letter.lasts > 0 || $0.letter.seq > edge) }) { core.pictures.removeAllObjects() }
        // So many have come at once that what is being read would fall out of the page: a longer one is read first.
        if !atEnd, new.count >= Int(limit), let top = visible.min(), let first = new.first, top < first.id { return limit *= 2 }
        // Only what comes while we watch moves. Our own letter is always gone to, another one only from the end of the chat. Whoever
        // pins an old letter goes on looking at it.
        let end = old.last?.id ?? 0
        let ours = new.contains { if case .pinned = $0.letter.content { false } else { $0.letter.outgoing && $0.id > end } }
        // Those that come in a bunch find us still on the way down.
        let follows = aim == nil && (ours || atEnd || place.edge == .bottom)
        withAnimation(.leap) { rows = new }
        if follows, new.last?.id != old.last?.id { down() }
    }

    private func gone(_ seq: Int64) async -> Bool { await core.ask { [id] in try $0.isHere(chat: id, seq: seq) } == false }

    private func down() { withAnimation(still ? nil : .glide) { place.scrollTo(edge: .bottom) } }

    /// Shows the letter we aim at, however far above it is. Another aim takes the place of this one.
    private func reach() async {
        guard let seq = aim else { return }
        // After half a minute it is given up: the page could not be read.
        let end = ContinuousClock.now + .seconds(30)
        var page: Int?
        while rows?.contains(where: { $0.id == seq }) != true {
            guard .now < end else { return aim = nil }
            // Counted anew only when a page has come without it: every letter of the chat is gone through for that.
            guard page != rows?.count ?? -1 else {
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
                continue
            }
            page = rows?.count ?? -1
            let depth = await core.ask { [id] in try $0.isHere(chat: id, seq: seq) ? $0.depth(chat: id, seq: seq) : 0 }
            guard !Task.isCancelled else { return }
            guard let depth, depth > 0 else {
                if depth != nil { core.say(said("no_original")) }
                return aim = nil
            }
            if depth > limit { limit = depth + portion }
        }
        withAnimation(.easeIn(duration: 0.3)) { lit = seq }
        // Once more if it is not there yet: in a long chat the places are only guessed until they have been drawn.
        for _ in 0..<3 {
            withAnimation(still ? nil : .glide) { place.scrollTo(id: seq, anchor: .center) }
            guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
            if visible.contains(seq) { break }
        }
        aim = nil
    }

    // MARK: What has been read

    private struct Watching: Equatable {
        let seen: Set<Int64>
        let rows: [Row]?
        let membership: Standing?
        let here: Bool
    }

    private var seen: Set<Int64> { visible.intersection(bodies) }
    /// Not under another page or a sheet, and not what flies past on the way to somewhere else.
    private var here: Bool {
        guard case .chat(id, _) = core.pages.last else { return false }
        return !core.closed && aim == nil && !covered && core.lacks == nil && core.above == 0 && !over && !staged && (atEnd || place.edge != .bottom)
    }

    /// A sheet or a question of this page lies over the letters.
    private var covered: Bool { complaining || reacting != nil || pack != nil || lent != nil || mapped != nil || leaving != nil || deleting != nil || keeping != nil }

    /// Only what has been on the screen counts as read: letters below stay new and do not start to fade.
    private func report() {
        guard here, let rows else { return }
        let now = rows.filter { seen.contains($0.id) }.map(\.id)
        guard rows.news(seen, before: read, low: low) else {
            // What is being translated depends on it, and how many have seen a post. In line: what is said last counts.
            Task { _ = await core.inLine { [id] in try $0.onScreen(chat: id, shown: now) } }
            return
        }
        let (end, last) = (now.last ?? 0, max(read.max() ?? 0, now.max() ?? 0))
        Task {
            guard await core.inLine({ [id] in try $0.markRead(chat: id, seen: end, newest: last, shown: now) }) != nil else { return }
            // Without those that are gone: a chat may stay open for days.
            read = Set(rows.map(\.id)).intersection(read.union(now))
            low = end
        }
    }
}

extension Core {
    /// The clipboard is emptied with the lock. What others have copied since then stays.
    func takeBackCopied() {
        if lent == UIPasteboard.general.changeCount { UIPasteboard.general.items = [] }
        (lent, copied) = (nil, nil)
    }

    /// Words of a letter go to the clipboard of this phone only, and not for long.
    func copy(_ text: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
        lent = UIPasteboard.general.changeCount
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
    let can: Bool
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
            if can { Button(said("unpin_letter"), systemImage: "xmark") { asked = true }.labelStyle(.iconOnly).foregroundStyle(Ink.faint) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        .sure(said("unpin_sure"), said("unpin_about"), said("unpin_letter"), $asked, then: off)
        .lies(above: asked)
    }
}

/// Remembers that the letter itself is on the screen. The edge is small: a long letter is many screens high.
private struct Seen: ViewModifier {
    let id: Int64
    @Binding var all: Set<Int64>

    func body(content: Self.Content) -> some View {
        content
            .onScrollVisibilityChange(threshold: 0.05) { now in if now { all.insert(id) } else { all.remove(id) } }
            .onDisappear { all.remove(id) }
    }
}

/// What a person does with a letter.
private enum Deed { case reply, delete, report, react, uncover, whole, original, open, save }

private struct Bubble: View {
    let row: Row
    let talk: Talk
    @Binding var bodies: Set<Int64>
    let bare: Bool
    let whole: Bool
    let pinned: Bool
    @Binding var open: Bool
    let act: (Deed) -> Void
    @Environment(Core.self) private var core
    @State private var pulled = 0.0
    @State private var foot = 0.0
    @Environment(\.openURL) private var go
    @Environment(\.layoutDirection) private var way

    private static let edge = 56.0

    private var m: Letter { row.letter }
    /// A photo or a film fills its bubble up to the edges.
    private var picture: Bool {
        switch m.content {
        case .photo, .video: !m.once
        default: false
        }
    }
    /// The whole letter is what it shows, without a bubble around it.
    private var clear: Bool { m.content.isSticker || m.content.isCircle && !m.once }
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
            if !m.reactions.isEmpty { Reactions(letter: m, chat: talk.id, ours: talk.reacts(to: m)).padding(.horizontal, 8).zIndex(1) }
        }
        .frame(maxWidth: 320, alignment: m.outgoing ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: m.outgoing ? .trailing : .leading)
        .offset(x: pulled)
        .overlay(alignment: .trailing) {
            let part = min(-pulled / Self.edge, 1)
            Image(systemName: "arrowshape.turn.up.left.fill").flipsForRightToLeftLayoutDirection(true).foregroundStyle(Ink.primary).opacity(part).scaleEffect(part).accessibilityHidden(true)
        }
        .contentShape(.rect)
        .gesture(Pull(on: talk.answers, left: way == .rightToLeft) { by in
            let next = max(by * 0.7, -Self.edge * 1.3)
            // A click under the finger: it can be let go from here.
            if (pulled > -Self.edge) != (next > -Self.edge) { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            pulled = next
        } ended: { whole in
            if whole, pulled <= -Self.edge { act(.reply) }
            withAnimation(.leap) { pulled = 0 }
        })
        .animation(.leap, value: m.reactions)
    }

    /// As much of the words as is shown.
    private var cut: Words? { if !whole, case .text(_, _, _, let short) = m.content { short } else { nil } }

    private var letter: some View {
        VStack(alignment: .leading, spacing: 4) {
            SwiftUI.Group {
                if row.first, !m.outgoing, let from = m.from { Text(from).font(.caption.weight(.semibold)).foregroundStyle(Ink.primary) }
                if let tale = m.tale {
                    HStack(spacing: 8) {
                        // Only out of what lies here: whoever answers sends no picture of it.
                        if let scene = tale.scene { Thumb(content: scene, width: 34, height: 46) }
                        Text(m.about(tale)).font(.caption).foregroundStyle(Ink.faint)
                    }
                }
            }
            .padding(.horizontal, picture ? 8 : 0)
            if let quote = m.quote {
                Quoted(who: quote.outgoing ? said("you") : quote.from ?? talk.title, what: quote.content.gist).onTapGesture { act(.original) }
            } else if m.answers {
                Quoted(who: "", what: said("no_original"))
            }
            content
            if m.missed > 0 { Text(said("missed", m.missed)).font(.caption2).opacity(0.65).padding(.horizontal, picture ? 8 : 0) }
        }
        .padding(.horizontal, picture ? 4 : 12)
        .padding(.vertical, picture ? 4 : 8)
        .foregroundStyle(ink)
        .background(clear ? Color.clear : m.outgoing ? Ink.primarySoft : Ink.theirs, in: shape)
        .contentShape(shape)
        .modifier(Seen(id: m.seq, all: $bodies))
        .onLongPressGesture(minimumDuration: 0.3) { open = true }
        .sensoryFeedback(.impact, trigger: open) { _, now in now }
        .popover(isPresented: $open) { Deeds(letter: m, talk: talk, pinned: pinned, veiled: veiled, close: { open = false }, act: act).presentationCompactAdaptation(.popover) }
        .lies(above: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if opens { act(.open) } else { open = true } }
        .accessibilityActions {
            if opens { Button(said("actions")) { open = true } }
            if let halt = attached ? Halt(m, talk.id) : nil { Button(said(halt.name)) { core.tell(halt.act) } }
            if talk.answers { Button(said("reply")) { act(.reply) } }
            if case .text(let words, let links, _, _) = m.content {
                if cut != nil { Button(said("in_full")) { act(.whole) } }
                let end = cut.map { Int32($0.text.utf16.count) } ?? .max
                ForEach(Lettering.shown(links, words, bare).filter { $0.end <= end }, id: \.start) { link in
                    if let site = URL(string: link.address) { Button("\(said("open")): \(link.address)") { go(site) } }
                }
            }
            if case .checklist(let list) = m.content, talk.answers { ForEach(list.points.indices, id: \.self) { i in Button(list.points[i]) { core.tick(talk.id, m, i) } } }
            if m.quote != nil { Button(said("to_original")) { act(.original) } }
            if m.turns { Button(said(m.turned == .translated ? "show_original" : "translate")) { Task { await core.turn(talk.id, m) } } }
        }
    }

    /// There is something to look at, to hear or to save.
    private var opens: Bool {
        switch m.content {
        case .pack(_, _, _, let ready): ready
        case .ownSticker(_, _, _, _, let ready): ready && !m.outgoing
        case .spot: !m.once || Sealed.open(m)
        default: Sealed.open(m) || !m.once && m.content.kept
        }
    }

    /// It has a file that is still on its way.
    private var attached: Bool { m.content.here.map { !$0 || m.percent != nil } ?? false }

    private var veiled: Bool { if case .text(let words, _, _, _) = m.content { !bare && words.marks.contains(where: \.hidden) } else { false } }

    private var spoken: String {
        let who = m.outgoing ? said("you") : m.from ?? talk.title
        let what = if case .text(let words, _, let veiled, _) = m.content {
            // Letter for letter as long as the words it stands for.
            String(String.UnicodeScalarView((bare ? words.text : veiled).unicodeScalars.prefix(cut?.text.unicodeScalars.count ?? .max)))
        } else if case .checklist(let list) = m.content {
            ([m.content.gist] + list.points.indices.map { i in
                let people = m.ticked(i)
                return people.isEmpty ? list.points[i] : "\(list.points[i]), \(said("ticked_by", people.map(\.called).joined(separator: ", ")))"
            }).joined(separator: ". ")
        } else if let at = Point(m.content) { at.spoken } else {
            m.once ? "\(m.content.gist), \(said(Sealed.state(m)))" : m.content.gist
        }
        let lost = m.answers && m.quote == nil ? "\(said("reply")), \(said("no_original")). " : ""
        let missed = m.missed > 0 ? "\(said("missed", m.missed)). " : ""
        let quote = missed + lost + (m.quote.map { "\(said("reply")), \($0.outgoing ? said("you") : $0.from ?? talk.title): \($0.content.gist). " } ?? "")
        let turned = m.turned == .translated ? ", \(said("translated"))" : ""
        let views = m.views.map { ", \(said("views", $0))" } ?? ""
        return "\(quote)\(who): \(what)\(turned), \(time)\(views)" + (m.outgoing ? ", \(said(m.fate.name))" : "")
    }

    private var time: String { Date(timeIntervalSince1970: Double(m.timeMs) / 1000).formatted(date: .omitted, time: .shortened) }

    @ViewBuilder private var content: some View {
        switch m.content {
        case .text(let words, let links, _, _):
            ZStack(alignment: .bottomTrailing) {
                Lettering(words: cut ?? words, links: links, bare: bare, foot: cut == nil ? foot + 8 : 0, ink: ink) { act(.uncover) }
                    .fixedSize(horizontal: false, vertical: true)
                    // Other words have taken the place of these: they come out of a mist.
                    .id(m.turned)
                    .transition(.blurReplace)
                    .frame(minWidth: foot, alignment: .leading)
                if cut == nil { footing }
            }
            .animation(.glide, value: m.turned)
            if cut != nil {
                HStack {
                    Button(said("in_full")) { act(.whole) }.font(.subheadline.weight(.semibold))
                    Spacer()
                    footing
                }
            }
        case .photo where m.once, .voice where m.once, .video where m.once, .circle where m.once, .place:
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Sealed(letter: m, chat: talk.id)
                footing
            }
            .onTapGesture { if opens { act(.open) } }
        case .photo(let blob, let width, let height, let ready):
            Picturing(letter: m, blob: blob, width: width, height: height, ready: ready, chat: talk.id, veiled: core.settings.blur && !bare) { act(.open) }
                .overlay(alignment: .bottomTrailing) { stamp }
        case .video(let blob, let width, let height, let ms, _, let ready):
            Picturing(letter: m, blob: blob, width: width, height: height, ready: ready, chat: talk.id, veiled: core.settings.blur && !bare, ms: ms) { act(.open) }
                .overlay(alignment: .bottomTrailing) { stamp }
        case .circle(let blob, let ms, _, let ready):
            Circling(letter: m, blob: blob, ms: ms, ready: ready, chat: talk.id, veiled: core.settings.blur) { act(.open) }
                .overlay(alignment: .bottomTrailing) { loose(length(ms)) }
        case .voice(let blob, let ms, let ready):
            Voicing(letter: m, blob: blob, ms: ms, ready: ready, chat: talk.id, open: { act(.open) }) { footing }
        case .file(_, let name, let size, let ready):
            VStack(alignment: .trailing, spacing: 2) {
                Filed(letter: m, name: name, size: size, ready: ready, chat: talk.id).contentShape(.rect).onTapGesture { act(.open) }
                footing
            }
        case .sticker, .ownSticker:
            VStack(alignment: .trailing, spacing: 4) {
                Stuck(letter: m, chat: talk.id, veiled: core.settings.blur && !bare && !m.outgoing) { act(.open) }
                loose()
            }
        case .pack(_, let name, let count, let ready):
            VStack(alignment: .trailing, spacing: 2) {
                Parcel(letter: m, name: name, count: count, ready: ready, chat: talk.id).contentShape(.rect).onTapGesture { act(.open) }
                footing
            }
        case .checklist(let list):
            Points(letter: m, list: list, chat: talk.id, may: talk.answers) { footing }
        case .spot:
            if let at = Point(m.content) {
                VStack(alignment: .trailing, spacing: 2) {
                    Pinned(at: at).contentShape(.rect).onTapGesture { act(.open) }
                    footing
                }
            }
        // The lines of the chat itself stand between the bubbles.
        case .joined, .left, .timer, .called, .pinned: EmptyView()
        }
    }

    /// The time on top of a picture.
    private var stamp: some View { footing.padding(.horizontal, 8).padding(.vertical, 4).foregroundStyle(.white).background(.black.opacity(0.45), in: .capsule).padding(8) }

    /// The same where there is no bubble under it.
    private func loose(_ before: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let before { Text(before).font(.caption2.monospacedDigit()) }
            footing
        }
        .padding(.horizontal, 8).padding(.vertical, 3).foregroundStyle(Color.primary).background(Ink.theirs, in: .capsule)
    }

    private var footing: some View {
        HStack(spacing: 4) {
            if m.lasts > 0 { Ring(letter: m) }
            if m.turned == .translated { Image(systemName: "translate").transition(.scale) }
            if let views = m.views {
                Image(systemName: "eye")
                Text(brief(count: views)).contentTransition(.numericText(value: Double(views))).animation(.glide, value: views)
            }
            Text(time)
            if m.outgoing { Ticks(fate: m.fate) }
        }
        .font(.caption2)
        .foregroundStyle(picture ? .white : ink.opacity(0.65))
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { foot = $0 }
    }
}

private extension Content {
    /// A file that has come and can be taken out of here.
    var kept: Bool {
        switch self {
        case .photo(_, _, _, true), .voice(_, _, true), .file(_, _, _, true), .video(_, _, _, _, _, true), .circle(_, _, _, true): true
        default: false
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
        .alike()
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
        Flow {
            ForEach(letter.reactions, id: \.emoji) { r in
                Button { core.react(chat, letter, r.emoji) } label: {
                    HStack(spacing: 4) {
                        Text(r.emoji)
                        if r.count > 1 { Text(brief(count: r.count)).font(.caption.weight(.medium)).contentTransition(.numericText(value: Double(r.count))) }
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

/// One after another, and what has no room goes to the next line. In a group there may be many.
private struct Flow: Layout {
    private static let gap = 4.0

    private func places(_ room: Double, _ views: Subviews) -> (places: [CGPoint], size: CGSize) {
        var (places, at, size, tall) = ([CGPoint](), CGPoint.zero, CGSize.zero, 0.0)
        for view in views {
            let own = view.sizeThatFits(.unspecified)
            if at.x > 0, at.x + own.width > room { (at, tall) = (CGPoint(x: 0, y: at.y + tall + Self.gap), 0) }
            places.append(at)
            tall = max(tall, own.height)
            size = CGSize(width: max(size.width, at.x + own.width), height: at.y + tall)
            at.x += own.width + Self.gap
        }
        return (places, size)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in room: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, at) in zip(subviews, places(room.width, subviews).places) { view.place(at: CGPoint(x: room.minX + at.x, y: room.minY + at.y), proposal: .unspecified) }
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
        // With large letters it is taller than the screen.
        ScrollView { deeds }.scrollBounceBehavior(.basedOnSize).frame(width: 280)
    }

    private var deeds: some View {
        VStack(alignment: .leading, spacing: 0) {
            if talk.reacts(to: letter) {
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
                        // Under a post of a channel stand only the usual ones: with a free choice one could write to its readers.
                        if letter.views == nil {
                            Button(said("more_reactions"), systemImage: "plus") {
                                close()
                                act(.react)
                            }
                            .labelStyle(.iconOnly)
                            .font(.title3)
                            .foregroundStyle(Ink.faint)
                            .frame(width: 46, height: 46)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .scrollIndicators(.hidden)
                .padding(.vertical, 6)
                Divider()
            }
            if talk.answers { deed("reply", "arrowshape.turn.up.backward") { act(.reply) } }
            if talk.ready {
                deed(pinned ? "unpin_letter" : "pin_letter", pinned ? "pin.slash" : "pin") {
                    core.tell { [id = talk.id, seq = letter.seq, pinned] in try $0.pinLetter(chat: id, seq: seq, on: !pinned) }
                }
            }
            if letter.turns {
                let back = letter.turned == .translated
                deed(back ? "show_original" : "translate", back ? "arrow.uturn.backward" : "translate") { Task { [core, id = talk.id, letter] in await core.turn(id, letter) } }
            }
            if veiled { deed("show_hidden", "eye") { act(.uncover) } }
            // What is hidden has to be uncovered first.
            if !veiled, case .text(let words, _, _, _) = letter.content { deed("copy", "doc.on.doc") { core.copy(words.text) } }
            if case .checklist(let list) = letter.content { deed("copy", "doc.on.doc") { core.copy(list.lines) } }
            if !letter.once, letter.content.kept { deed("to_phone", "square.and.arrow.down") { act(.save) } }
            if letter.outgoing, letter.fate == .waiting {
                deed("cancel_sending", "xmark.circle") { core.tell { [id = talk.id, seq = letter.seq] in try $0.cancelSending(chat: id, seq: seq) } }
            }
            if !letter.outgoing, talk.hears { deed("report", "exclamationmark.bubble") { act(.report) } }
            deed("delete_here", "trash", Ink.error) { act(.delete) }
        }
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
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Self.Content) -> some View {
        content.scaleEffect(here || still ? 1 : 0).onAppear { withAnimation(.spring(duration: 0.45, bounce: 0.5).delay(Double(order) * 0.025)) { here = true } }
    }
}

/// A pull to the left, to answer. To the right the system itself goes back.
private struct Pull: UIGestureRecognizerRepresentable {
    let on: Bool
    /// Written from the right, everything is pulled the other way. The view turns the shift around by itself.
    let left: Bool
    /// Below zero: towards the beginning of the line.
    let moved: (Double) -> Void
    /// Whether the finger was lifted. Anything else that ends the pull answers nothing.
    let ended: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = on
        context.coordinator.left = left
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let by = min(pan.translation(in: pan.view).x * (left ? -1 : 1), 0)
        switch pan.state {
        case .changed: moved(by)
        case .ended:
            moved(by)
            ended(true)
        case .cancelled, .failed: ended(false)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }

    /// The list goes on scrolling under a finger that moves up or down.
    final class Judge: NSObject, UIGestureRecognizerDelegate {
        var left = false

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x * (left ? -1 : 1) < 0 && abs(speed.x) > abs(speed.y) * 1.5
        }
    }
}

/// The lower edge of a chat: the entry, an invitation to answer, or why one cannot write here.
private struct Bottom: View {
    let talk: Talk
    let seeking: Bool
    @Binding var reply: Letter?
    @Binding var over: Bool

    var body: some View {
        SwiftUI.Group {
            if case .crowd(let g) = talk.kind, g.standing == .invited { Invited(talk: talk) } else if talk.ready { Writer(talk: talk, seeking: seeking, reply: $reply, over: $over) } else { Silence(talk: talk) }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

private struct Writer: View {
    let talk: Talk
    let seeking: Bool
    @Binding var reply: Letter?
    @Binding var over: Bool
    @Environment(Core.self) private var core
    @Environment(Player.self) private var player
    @Environment(Cinema.self) private var cinema
    @State private var words = Words(text: "", marks: [])
    /// No writing before the draft is loaded: it would land on top of the typed text.
    @State private var ready = false
    @State private var busy = false
    @State private var here = false
    @State private var listing = false
    @State private var pen = Pen()
    /// The panel in place of the keyboard, and which one it was last.
    @State private var tray = false
    @State private var panel = Panel.smiles
    /// As tall as the keyboard was.
    @State private var tall = 300.0

    private var text: String { words.text }
    private var take: Take? { core.studio.take.flatMap { $0.chat == talk.id ? $0 : nil } }
    private var review: Review? { take == nil ? core.studio.reviews[talk.id].flatMap { $0.circle && $0.busy ? nil : $0 } : nil }
    /// The words are being written, and nothing else.
    private var plain: Bool { take == nil && review == nil }
    /// The button sends, whatever lies here.
    private var sends: Bool { take?.locked ?? (review != nil || !text.isBlank) }
    /// What a tap on it would do.
    private var meaning: String { take != nil ? "end" : review != nil ? "recording" : !text.isBlank ? "words" : core.settings.circle ? "circle" : "voice" }

    var body: some View {
        VStack(spacing: 8) {
            let makings = core.studio.makings.filter { $0.chat == talk.id }
            // Many at once must leave room for the chat itself.
            if makings.count > 3 { ScrollView { preparing(makings) }.scrollBounceBehavior(.basedOnSize).frame(height: 168) } else { preparing(makings) }
            if plain { Matching(text: text) { stick($0, instead: $1) } }
            GlassEffectContainer(spacing: 10) {
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let reply { replying(reply).transition(.move(edge: .bottom).combined(with: .opacity)) }
                        ZStack(alignment: .bottom) {
                            // It stays under what is recorded: without it the keyboard would go, and the button from under the finger.
                            entry.opacity(plain ? 1 : 0).allowsHitTesting(plain).accessibilityHidden(!plain)
                            if let take {
                                Recording(take: take, mayVanish: talk.vanishes) { end(.keep) }.transition(.opacity)
                            } else if let review {
                                Reviewing(review: review, chat: talk.id, mayVanish: talk.vanishes).transition(.opacity)
                            }
                        }
                    }
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24, style: .continuous))
                    Trigger(
                        sign: sends ? "arrow.up" : core.settings.circle ? "video.fill" : "mic.fill", label: said(sends ? "send" : take == nil ? "record_hands_free" : "send"), take: take, now: { take }, means: { meaning }, tap: tap,
                        hold: plain && !sends ? { record() } : nil, release: { end($0) }, lock: { core.studio.take?.locked = true })
                        .accessibilityActions { if plain, !sends { Button(said(core.settings.circle ? "to_voice" : "to_circle"), action: tap) } }
                        .accessibilityIdentifier(sends ? "send" : "mic")
                        .disabled(busy || review?.damaged == true)
                }
            }
            if tray { Tray(now: $panel, tall: tall, insert: pen.insert, erase: pen.erase) { stick($0) }.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.glide, value: tray)
        .animation(.leap, value: plain)
        .animation(.leap, value: text.isEmpty)
        .animation(.glide, value: reply?.seq)
        .animation(.leap, value: core.studio.makings.count)
        .onChange(of: reply?.seq) { _, now in if now != nil, plain { here = true } }
        .onChange(of: listing) { over = listing }
        // The keyboard takes its place back.
        .onChange(of: here) { if here { tray = false } }
        .onChange(of: seeking) { if seeking { tray = false } }
        .onChange(of: plain) { if !plain { tray = false } }
        .task {
            for await note in NotificationCenter.default.notifications(named: UIResponder.keyboardWillShowNotification) {
                // Without the edge below, where nothing of ours is either.
                if here, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { tall = min(max(frame.height - 34, 260), 420) }
            }
        }
        // What is typed must not go into a field that nobody sees.
        .onChange(of: plain || take?.locked == false) { _, now in if !now { here = false } }
        // Shown again after another page, it knows better than the database what has been typed.
        .task { if !ready { await load() } }
        .task { await core.studio.look(talk.id) }
        .task(id: core.studio.knows(talk.id)) { await core.studio.learn(talk.id) }
        .onChange(of: words) { _, now in if ready { core.keepDraft(talk.id, now) } }
        .sheet(isPresented: $listing) {
            ListPage(chat: talk.id) { list in
                let to = reply?.seq
                guard await core.send(talk.id, to: to, list) else { return false }
                if reply?.seq == to { reply = nil }
                return true
            }
        }
    }

    private var entry: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Field(words: $words, here: $here, enabled: ready, pen: pen)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty { Text(said("message")).foregroundStyle(Ink.faint).lineLimit(1).padding(Field.inset).allowsHitTesting(false).accessibilityHidden(true) }
                }
            Image(systemName: tray ? "keyboard" : "face.smiling")
                .contentTransition(.symbolEffect(.replace))
                .font(.title3)
                .foregroundStyle(Ink.faint)
                .frame(width: 40, height: 48)
                .contentShape(.rect)
                .onTapGesture { if tray { here = true } else { show(panel) } }
                .onLongPressGesture(minimumDuration: 0.3) { show(.stickers) }
                .accessibilityElement()
                .accessibilityLabel(said(tray ? "to_keyboard" : "smiles"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: said("stickers")) { show(.stickers) }
                .accessibilityIdentifier("panel")
                .padding(.trailing, text.isEmpty ? 0 : 6)
            // With text typed there is no clip: a miss on it would lead away from the message.
            Attach(talk: talk, shown: text.isEmpty, over: $over, spot: { [to = reply?.seq] lat, lon, accuracy, once in
                core.tell { [id = talk.id] s in try s.sendSpot(chat: id, to: s.still(id, to), lat: lat, lon: lon, accuracy: accuracy, once: once) }
                reply = nil
            }, send: photo, film: { clip, quality, once in
                core.studio.send(clip, quality, once: once, talk.id, to: reply?.seq)
                reply = nil
            }, give: { gift in
                core.studio.send(gift, talk.id, to: reply?.seq)
                reply = nil
            }, list: { listing = true }, stick: { file in
                let to = reply?.seq
                guard await core.ask({ [id = talk.id] s in try s.sendOwnSticker(chat: id, to: s.still(id, to), file: file) }) != nil else { return false }
                if reply?.seq == to { reply = nil }
                return true
            })
        }
    }

    private func preparing(_ makings: [Making]) -> some View { VStack(spacing: 8) { ForEach(makings) { Preparing(making: $0) } } }

    private func show(_ now: Panel) { (panel, here, tray) = (now, false, true) }

    /// `instead` — of the text that has brought it up.
    private func stick(_ place: StickerPlace, instead: String? = nil) {
        guard !busy else { return }
        busy = true
        let to = reply?.seq
        Task {
            defer { busy = false }
            guard await core.send(talk.id, to: to, place, instead: instead) else { return }
            if reply?.seq == to { reply = nil }
            // More may have been typed since.
            if let instead { words = words.after(Words(text: instead, marks: [])) }
        }
    }

    private func tap() {
        if take != nil { return end(.send) }
        if review != nil {
            let to = reply?.seq
            player.stop()
            cinema.pause()
            Task { if await core.studio.send(talk.id, to: to), reply?.seq == to { reply = nil } }
            return
        }
        if sends { return send() }
        // A tap turns the microphone into a camera and back, and says what to do with it.
        core.settings.circle.toggle()
        core.say(said(core.settings.circle ? "hold_circle" : "hold_voice"))
    }

    private func record() -> Bool {
        let circle = core.settings.circle
        guard core.studio.reviews[talk.id]?.busy != true else {
            core.say(said("record_wait"))
            return false
        }
        guard core.mayRecord(circle: circle) else { return false }
        player.stop()
        cinema.stop()
        return core.studio.record(talk.id, circle: circle)
    }

    private func end(_ how: After) {
        let to = reply?.seq
        Task { if await core.studio.end(how, to: to), reply?.seq == to { reply = nil } }
    }

    private func load() async {
        // Not read: writing now would land on top of it.
        while !Task.isCancelled {
            if let draft = await core.draft(talk.id), !Task.isCancelled {
                words = draft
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

    private func photo(_ file: Data, _ once: Bool) async -> Bool {
        let to = reply?.seq
        let done: Void? = await core.ask { [id = talk.id] s in
            try s.sendPhoto(chat: id, to: s.still(id, to), file: file, once: once)
        }
        if done != nil, reply?.seq == to { reply = nil }
        return done != nil
    }

    private func send() {
        guard !busy else { return }
        busy = true
        let (now, to) = (words, reply?.seq)
        Task {
            // The field is cleared only when the message is in the database.
            if await core.send(talk.id, to: to, now) {
                if reply?.seq == to { reply = nil }
                words = words.after(now)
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
    @State private var tall = 400.0

    var body: some View {
        // Over the keyboard, or with large letters, there is less room than it needs.
        ScrollView { form.onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 } }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: tall)
            .glassEffect(.regular, in: .rect(cornerRadius: 32, style: .continuous))
            .task { if let own = await core.ask({ try $0.myName() }) ?? nil, me.isEmpty { me = own } }
    }

    private var form: some View {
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
    }
}

/// Why one cannot write here.
private struct Silence: View {
    let talk: Talk
    @Environment(Core.self) private var core

    var body: some View {
        VStack(spacing: 4) {
            if case .feed(let c) = talk.kind { Text(said(c.broken ? "broken_about" : "read_only")) } else { Text(talk.standing) }
            if talk.blocked { Quiet(said("unblock")) { core.tell { [id = talk.id] in try $0.block(contact: id, on: false) } } }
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

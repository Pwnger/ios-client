import Foundation

/// A conversation in the common list.
struct Talk: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case person(Contact)
        case crowd(Group)
        case feed(Channel)
    }

    var kind: Kind
    var last: Letter?

    var id: Int64 {
        switch kind {
        case .person(let c): c.id
        case .crowd(let g): g.id
        case .feed(let c): c.id
        }
    }

    var name: String {
        switch kind {
        case .person(let c): c.name
        case .crowd(let g): g.name
        case .feed(let c): c.name
        }
    }

    var unread: Int32 {
        switch kind {
        case .person(let c): c.unread
        case .crowd(let g): g.unread
        case .feed(let c): c.unread
        }
    }

    var pinned: Bool {
        switch kind {
        case .person(let c): c.pinned
        case .crowd(let g): g.pinned
        case .feed(let c): c.pinned
        }
    }

    /// Hidden behind a password that has already been typed: otherwise it would not be in the list.
    var hidden: Bool {
        switch kind {
        case .person(let c): c.hidden
        case .crowd(let g): g.hidden
        case .feed(let c): c.hidden
        }
    }

    var contact: Contact? { if case .person(let c) = kind { c } else { nil } }

    /// Nothing from this person is shown.
    var blocked: Bool { contact?.blocked == true }

    /// One can write here.
    var ready: Bool {
        switch kind {
        case .person(let c): c.confirmed && !c.blocked
        case .crowd(let g): g.standing == .member && !g.unsure
        case .feed(let c): c.mine
        }
    }

    /// In a channel there is no one to reply to.
    var answers: Bool { if case .feed = kind { false } else { ready } }

    /// In a channel its owner decides, and only the latest posts are counted.
    func reacts(to letter: Letter) -> Bool { if case .feed = kind { letter.open } else { ready } }

    /// Somebody else writes here.
    var hears: Bool {
        switch kind {
        case .person(let c): c.confirmed
        case .crowd: true
        case .feed(let c): !c.mine
        }
    }

    /// Something for one viewing can go here. A channel keeps everything for all its readers.
    var vanishes: Bool { if case .feed = kind { false } else { true } }

    /// Until a channel has been read we do not know its name.
    var title: String { name.isEmpty ? said("channel") : name }

    /// How the conversation is doing: one line under the name.
    var standing: String {
        switch kind {
        case .person(let c):
            let state = c.blocked ? "person_blocked" : c.expired ? "expired" : !c.confirmed ? "awaiting" : c.verified ? nil : "unverified"
            return [
                c.online ? said("online") : nil, state.map { said($0) }, c.verified ? nil : c.via.map { said("via_group", $0) },
                c.sameAs.map { said("same_as", $0) },
            ].compactMap(\.self).joined(separator: " · ")
        case .crowd(let g):
            if let trouble { return trouble }
            switch g.standing {
            case .invited: return said("invites", g.leader)
            case .agreed: return said("awaiting_leader")
            case .member: return said("members", g.members.count)
            case .out: return said("not_member")
            }
        case .feed(let c):
            return said(c.broken ? "channel_broken" : c.mine ? "channel_mine" : c.name.isEmpty ? "channel_seeking" : c.online ? "channel_reading" : "channel_silent")
        }
    }

    /// Whether we are in the group. Its line may speak of something else.
    var membership: Standing? { if case .crowd(let g) = kind { g.standing } else { nil } }

    /// What is wrong with the member list.
    var trouble: String? {
        guard case .crowd(let g) = kind else { return nil }
        return g.unsure ? said("group_unsure") : g.split ? said("group_split") : g.stale ? said("group_stale") : nil
    }

    /// Without what may name somebody who is hidden now. All of it is read again, but that takes time.
    var unnamed: Talk {
        var new = self
        new.last?.from = nil
        switch kind {
        case .person(var c):
            (c.via, c.sameAs) = (nil, nil)
            new.kind = .person(c)
        case .crowd(var g):
            (g.leader, g.members, g.invited) = ("", [], [])
            new.kind = .crowd(g)
        case .feed: break
        }
        return new
    }
}

extension Content {
    /// What the message is about, in one line.
    var gist: String {
        switch self {
        case .text(_, _, let veiled, _): veiled
        case .photo: said("photo")
        case .voice(_, let ms, _): said("voice_of", length(ms))
        case .video(_, _, _, let ms, _, _): said("video_of", length(ms))
        case .circle(_, let ms, _, _): said("circle_of", length(ms))
        case .file(_, let name, _, _): name
        case .spot, .place: said("spot")
        case .checklist(let list): list.title.isEmpty ? said("checklist") : said("checklist_of", list.title)
        case .sticker(_, _, let emoji): "\(emoji) \(said("sticker"))"
        case .ownSticker: said("sticker")
        case .pack(_, let name, _, _): said("pack_of", name)
        case .pinned(_, let on): said(on ? "letter_pinned" : "letter_unpinned")
        case .joined: said("joined")
        case .left: said("left")
        case .called(let name): said("called", name)
        case .timer(let seconds): seconds == 0 ? said("fading_off") : said("fading_on", span(seconds))
        }
    }

    /// The file that the letter brings, and whether it is here.
    var file: (blob: Int64, ready: Bool)? {
        switch self {
        case .photo(let blob, _, _, let ready), .voice(let blob, _, let ready), .video(let blob, _, _, _, _, let ready), .circle(let blob, _, _, let ready),
            .file(let blob, _, _, let ready): (blob, ready)
        default: nil
        }
    }

    /// Whether all that the letter brings is here. `nil` — it brings nothing.
    var here: Bool? {
        switch self {
        case .ownSticker(_, _, _, _, let ready), .pack(_, _, _, let ready), .place(_, let ready): ready
        default: file?.ready
        }
    }

    /// Something that has happened in the chat, not something somebody has written.
    var isEvent: Bool {
        switch self {
        case .joined, .left, .timer, .called, .pinned: true
        default: false
        }
    }
}

extension Content {
    /// It is the whole letter, without a bubble around it.
    var isSticker: Bool {
        switch self {
        case .sticker, .ownSticker: true
        default: false
        }
    }
}

extension Letter: Identifiable {
    public var id: Int64 { seq }

    /// The line of a letter in the list of chats.
    var summary: String {
        if let tale { return "\(about(tale)): \(unseen ? said("fading_letter") : content.gist)" }
        if content.isEvent, case .pinned = content {} else if content.isEvent { return content.gist }
        // Read here, it would not begin to disappear.
        let what = unseen ? said("fading_letter") : content.gist
        guard let who = outgoing ? said("you") : from else { return what }
        return "\(who): \(what)"
    }

    /// What a letter about a story is.
    func about(_ tale: Tale) -> String {
        said(tale.reaction ? (outgoing ? "story_reacted" : "story_reaction") : outgoing ? "story_answered" : "story_answer")
    }
}

extension Status {
    /// How the connection is doing, and what else there is to say about it.
    var words: (main: String, more: String) {
        let main = switch link {
        case .ready: said("link_ready")
        case _ where carried: said("link_carried")
        case .starting(let percent): said("link_starting", percent)
        case .offline: said("link_offline")
        case .off, .blocked: said("link_off")
        }
        let more = [
            mailbox == false ? said("mailbox_silent") : nil, offline ? said("nearby_count", nearby) : nil,
            waiting > 0 ? said("waiting_count", waiting) : nil,
        ]
        return (main, more.compactMap(\.self).joined(separator: " · "))
    }
}

func length(_ ms: Int64) -> String { String(format: "%lld:%02lld", ms / 60_000, ms / 1000 % 60) }

/// A length of time in words: an hour, three days.
func span(_ seconds: Int32) -> String {
    Duration.seconds(Int64(seconds)).formatted(.units(allowed: [.weeks, .days, .hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
}

func clock(_ ms: Int64) -> String {
    let time = Date(timeIntervalSince1970: Double(ms) / 1000)
    return Calendar.current.isDateInToday(time) ? time.formatted(date: .omitted, time: .shortened) : time.formatted(.dateTime.day().month(.abbreviated))
}

/// A message in the feed: the first of a day carries the date, consecutive ones from one person stick together.
struct Row: Identifiable, Equatable {
    let letter: Letter
    let day: Date?
    let first: Bool
    let last: Bool
    var id: Int64 { letter.seq }

    static func all(_ letters: [Letter], _ calendar: Calendar = .current) -> [Row] {
        func day(_ m: Letter) -> Date { calendar.startOfDay(for: Date(timeIntervalSince1970: Double(m.timeMs) / 1000)) }
        func together(_ a: Letter, _ b: Letter) -> Bool {
            a.outgoing == b.outgoing && a.from == b.from && !a.content.isEvent && !b.content.isEvent && day(a) == day(b) && b.timeMs - a.timeMs < 5 * 60_000
        }
        return letters.indices.map { i in
            let m = letters[i]
            let (before, after) = (i > 0 ? letters[i - 1] : nil, i + 1 < letters.count ? letters[i + 1] : nil)
            let same = before.map(day) == day(m)
            return Row(letter: m, day: same ? nil : day(m), first: !(before.map { together($0, m) } ?? false), last: !(after.map { together(m, $0) } ?? false))
        }
    }
}

extension [Row] {
    /// Whether there is something to report as read when the letters `now` are on the screen: one that was not there `before`, or a
    /// lower end than `low`. A disappearing letter whose file has just come was not counted then, and its time has to start.
    func news(_ now: Set<Int64>, before: Set<Int64>, low: Int64?) -> Bool {
        // An invitation to a group has no letters, but it has a badge.
        guard let end = lastIndex(where: { now.contains($0.id) }) else { return isEmpty && low == nil }
        let due = contains { now.contains($0.id) && $0.letter.unseen && $0.letter.over }
        return due || !now.isSubset(of: before) || end > (lastIndex { $0.id == low } ?? -1)
    }
}

extension Letter {
    /// Somebody's disappearing letter whose time has not started.
    var unseen: Bool { !outgoing && lasts > 0 && dueMs == nil }

    /// Nothing has to come after such a letter before it can be read.
    fileprivate var over: Bool {
        if fate == .failed || fate == .cancelled { return true }
        return switch content {
        case .text, .spot, .checklist, .sticker: true
        case .photo(_, _, _, let ready), .voice(_, _, let ready), .video(_, _, _, _, _, let ready), .circle(_, _, _, let ready),
            .file(_, _, _, let ready), .ownSticker(_, _, _, _, let ready), .pack(_, _, _, let ready), .place(_, let ready): ready
        case .joined, .left, .timer, .called, .pinned: false
        }
    }
}

extension Letter {
    /// Those who have ticked a point, the earliest first.
    func ticked(_ point: Int) -> [Ticked] { ticks.filter { $0.points.contains(Int32(point)) } }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// As the keys were pressed: the keyboard of the phone puts curved quotes and long dashes instead, in some fields and not in others.
    var straight: String {
        var new = ""
        for sign in unicodeScalars {
            switch sign {
            case "“", "”", "„", "«", "»": new += "\""
            case "‘", "’", "‚", "‹", "›": new += "'"
            case "—": new += "--"
            case "–": new += "-"
            case "…": new += "..."
            // It stands beside the French quotes.
            case "\u{A0}", "\u{202F}": break
            default: new.unicodeScalars.append(sign)
            }
        }
        return new
    }
}

extension Listed {
    /// As the draft of a chat: an empty one is none.
    var kept: Listed? { title.isEmpty && points.isEmpty ? nil : self }

    /// What of a list goes to another program.
    var lines: String { ((title.isEmpty ? [] : [title]) + points.map { "• \($0)" }).joined(separator: "\n") }
}

/// A list that is being written. There is always an empty line at its end, until there is no more room.
struct Sheaf: Equatable {
    /// Each line keeps its number: otherwise taking one away would move the words under the cursor.
    struct Line: Identifiable, Equatable {
        let id: Int
        var words: String
    }

    var title: String
    let most: Int
    private(set) var lines: [Line]
    private var next: Int

    init(_ list: Listed?, most: Int) {
        (title, self.most, next) = (list?.title ?? "", most, list?.points.count ?? 0)
        lines = (list?.points ?? []).enumerated().map { Line(id: $0, words: $1) }
        grow()
    }

    mutating func write(_ id: Int, _ words: String) {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return }
        lines[i].words = words
        grow()
    }

    mutating func remove(_ id: Int) {
        lines.removeAll { $0.id == id }
        grow()
    }

    private mutating func grow() {
        guard lines.last?.words.isBlank != true, lines.count < most else { return }
        lines.append(Line(id: next, words: ""))
        next += 1
    }

    /// The line below this one. Under the title is the first of them.
    func after(_ id: Int) -> Int? {
        guard let i = lines.firstIndex(where: { $0.id == id }) else { return lines.first?.id }
        return i + 1 < lines.count ? lines[i + 1].id : id
    }

    var list: Listed { Listed(title: title.trimmed, points: lines.map(\.words.trimmed).filter { !$0.isEmpty }) }
}

// MARK: Emphasis

/// The emphasis there is. One text may have several at once.
enum Look: Int, CaseIterable {
    case bold, italic, underline, strike, hidden

    var bit: Int { 1 << rawValue }
}

extension Mark {
    init(_ place: Range<Int>, _ looks: Int) {
        func has(_ look: Look) -> Bool { looks & look.bit != 0 }
        self.init(start: Int32(place.lowerBound), end: Int32(place.upperBound), bold: has(.bold), italic: has(.italic), underline: has(.underline), strike: has(.strike), hidden: has(.hidden))
    }

    var looks: Int { zip(Look.allCases, [bold, italic, underline, strike, hidden]).reduce(0) { $1.1 ? $0 | $1.0.bit : $0 } }
}

extension Words {
    /// Where a mark is, if the text has such a place at all. Places are counted in units of UTF-16.
    func place(_ mark: Mark) -> NSRange? {
        let (start, end) = (Int(mark.start), Int(mark.end))
        return 0 <= start && start < end && end <= text.utf16.count ? NSRange(location: start, length: end - start) : nil
    }

    private var looks: [Int] {
        var all = [Int](repeating: 0, count: text.utf16.count)
        for mark in marks { if let place = place(mark) { for i in place.location..<place.upperBound { all[i] |= mark.looks } } }
        return all
    }

    /// What is typed here looks like the letters it replaces, or like those on both sides of it: at the edge of a marked part it
    /// does not belong to it.
    func looks(typed place: NSRange) -> Int {
        let all = looks
        guard place.location >= 0, place.upperBound <= all.count else { return 0 }
        if place.length > 0 { return all[place.location..<place.upperBound].reduce(~0, &) }
        return place.location > 0 && place.location < all.count ? all[place.location - 1] & all[place.location] : 0
    }

    /// With this look given to these letters or, if all of them have it already, taken away.
    func switched(_ look: Look, in place: NSRange) -> Words {
        var all = looks
        guard place.location >= 0, place.length > 0, place.upperBound <= all.count else { return self }
        let has = looks(typed: place) & look.bit != 0
        for i in place.location..<place.upperBound { all[i] = has ? all[i] & ~look.bit : all[i] | look.bit }
        return Self.drawn(text, all)
    }

    private static func drawn(_ text: String, _ all: [Int]) -> Words {
        let edges = all.indices.filter { $0 == 0 || all[$0] != all[$0 - 1] } + [all.count]
        return Words(text: text, marks: zip(edges, edges.dropFirst()).filter { all[$0.0] != 0 }.map { Mark($0..<$1, all[$0]) })
    }

    /// What has been typed after `sent` while that was on its way.
    func after(_ sent: Words) -> Words {
        let (all, gone) = (Array(text.utf16), Array(sent.text.utf16))
        guard all.starts(with: gone) else { return self }
        return Self.drawn(String(decoding: all.dropFirst(gone.count), as: UTF16.self), Array(looks.dropFirst(gone.count)))
    }
}

// MARK: What has been sent

/// What has been sent in a chat, each kind on a page of its own.
enum Kept: String, CaseIterable, Hashable {
    case photos, videos, sounds, files

    var title: String { said(self == .photos ? "photos" : self == .videos ? "videos" : self == .sounds ? "sounds" : "kept_files") }
    var sign: String { self == .photos ? "photo" : self == .videos ? "film" : self == .sounds ? "waveform" : "doc" }

    func holds(_ what: Content) -> Bool {
        switch what {
        case .photo: self == .photos
        case .video, .circle: self == .videos
        case .voice: self == .sounds
        case .file: self == .files
        default: false
        }
    }
}

extension Letter {
    /// It has come to us, and it has words.
    var turns: Bool { if case .text = content { !outgoing && tale?.reaction != true } else { false } }
}

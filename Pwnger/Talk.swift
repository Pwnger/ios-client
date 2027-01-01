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

    /// One can write here.
    var ready: Bool {
        switch kind {
        case .person(let c): c.confirmed
        case .crowd(let g): g.standing == .member && !g.unsure
        case .feed(let c): c.mine
        }
    }

    /// In a channel there is no one to reply to.
    var reacts: Bool { if case .feed = kind { false } else { ready } }

    /// Something for one viewing can go here. A channel keeps everything for all its readers.
    var vanishes: Bool { if case .feed = kind { false } else { true } }

    /// Until a channel has been read we do not know its name.
    var title: String { name.isEmpty ? said("channel") : name }

    /// How the conversation is doing: one line under the name.
    var standing: String {
        switch kind {
        case .person(let c):
            let state = c.expired ? "expired" : !c.confirmed ? "awaiting" : c.verified ? nil : "unverified"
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

    /// Something that has happened in the chat, not something somebody has written.
    var isEvent: Bool {
        switch self {
        case .joined, .left, .timer, .called, .pinned: true
        default: false
        }
    }
}

extension Letter: Identifiable {
    public var id: Int64 { seq }

    /// The line of a letter in the list of chats.
    var summary: String {
        if let tale { return "\(about(tale)): \(content.gist)" }
        if content.isEvent, case .pinned = content {} else if content.isEvent { return content.gist }
        guard let who = outgoing ? said("you") : from else { return content.gist }
        return "\(who): \(content.gist)"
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

private extension Letter {
    /// Somebody's disappearing letter whose time has not started.
    var unseen: Bool { !outgoing && lasts > 0 && dueMs == nil }

    /// Nothing has to come after such a letter before it can be read.
    var over: Bool {
        if fate == .failed || fate == .cancelled { return true }
        return switch content {
        case .text, .spot, .checklist, .sticker: true
        case .photo(_, _, _, let ready), .voice(_, _, let ready), .video(_, _, _, _, _, let ready), .circle(_, _, _, let ready),
            .file(_, _, _, let ready), .ownSticker(_, _, _, _, let ready), .pack(_, _, _, let ready), .place(_, let ready): ready
        case .joined, .left, .timer, .called, .pinned: false
        }
    }
}

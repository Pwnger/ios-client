import Foundation
import Observation
import Synchronization

/// Screens on top of the conversation list.
enum Page: Hashable {
    /// `at` is the message to open at.
    case chat(Int64, at: Int64? = nil)
    /// Details about a contact, group or channel.
    case about(Int64)
    /// What has been sent in a chat.
    case media(Int64, Kept)
    /// A photo of a letter across the whole screen.
    case photo(Int64, seq: Int64, blob: Int64)
    /// The photo that a contact has set.
    case portrait(Int64, Portrait)
    /// A film of a letter across the whole screen.
    case watch(Int64, seq: Int64, blob: Int64)
    /// A letter for one viewing, or for one hearing.
    case once(Int64, seq: Int64, Single = .photo)
    /// The stories of a contact.
    case tales(Int64)
    /// Our own ones, one of them, and who has seen it.
    case own
    case mine(Int64)
    case viewers(Int64)
    /// A circle for a story.
    case shoot
    /// Who sees our stories, and a list of people for that.
    case audience
    case roster(Int64?)
    case invite
    case open
    /// Who the files of another program are for.
    case share
    case newGroup
    case newChannel
    case link
    case network
    case nearby
    case settings
    case profile
    case password
    case duress
    case words
    case backup
    /// The languages that are translated on this phone.
    case tongues
    /// Those to download. Somebody has written in this one.
    case languages(String?)

    /// The chat this page is about: it goes away together with it.
    var chat: Int64? {
        switch self {
        case .chat(let id, _), .about(let id), .media(let id, _), .photo(let id, _, _), .portrait(let id, _), .watch(let id, _, _), .once(let id, _, _), .tales(let id): id
        default: nil
        }
    }

    var isOnce: Bool { if case .once = self { true } else { false } }

    /// Says nothing of any chat, so it stays when the hidden ones are hidden again.
    var outlives: Bool {
        switch self {
        case .invite, .profile, .open, .tongues, .languages: true
        default: false
        }
    }
}

/// What is opened for one time.
enum Single { case photo, sound, film, circle, spot }

/// Device settings. Stored unencrypted: there is nothing personal here.
@MainActor @Observable
final class Settings {
    private let file = UserDefaults.standard

    /// How many minutes away from the screen until the password is asked, 0 — at once, -1 — never.
    var askAfter: Int { didSet { file.set(askAfter, forKey: "askAfter") } }
    /// Nothing is shown while the screen is being recorded or sent to another one.
    var noShots: Bool { didSet { file.set(noShots, forKey: "noShots") } }
    /// A photo in a chat opens by a tap.
    var blur: Bool { didSet { file.set(blur, forKey: "blur") } }
    /// The round button records circles and not voices.
    var circle: Bool { didSet { file.set(circle, forKey: "circle") } }
    /// The profile that was opened last.
    var profile: Int { didSet { file.set(profile, forKey: "profile") } }

    init() {
        file.register(defaults: ["askAfter": -1, "noShots": true, "profile": 1])
        askAfter = file.integer(forKey: "askAfter")
        noShots = file.bool(forKey: "noShots")
        blur = file.bool(forKey: "blur")
        circle = file.bool(forKey: "circle")
        profile = file.integer(forKey: "profile")
    }
}

/// What a new person says about themselves. It is kept only here, in memory: there is no password yet to lock it away with.
struct Me {
    /// Which page of the first start is on the screen.
    var step = 0
    var name = ""
    var about = ""
    /// A square JPEG.
    var photo: Data?

    static let profileStep = 2
    static let passwordStep = 3
}

/// Hears the core on its own threads and only notes what has changed: it must not wait for the screen.
private final class Ear: Listener {
    struct News {
        var chats: Set<Int64> = []
        var status = false
    }

    private let heard = Mutex(News())
    let bell: AsyncStream<Void>
    private let ring: AsyncStream<Void>.Continuation

    init() {
        (bell, ring) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func changed(what: Change) {
        heard.withLock {
            switch what {
            case .status: $0.status = true
            case .messages(let chat): $0.chats.insert(chat)
            case .stories: $0.chats.insert(Core.tales)
            case .languages: $0.chats.insert(Core.tongues)
            case .contacts, .everything: $0.chats.insert(Core.every)
            }
        }
        ring.yield()
    }

    func take() -> News {
        heard.withLock { news in
            defer { news = News() }
            return news
        }
    }
}

/// Whether the page of a one-time letter is still open. The core asks on its own thread, right before the letter is destroyed.
private final class Sight: Watched {
    private let here = Mutex(true)

    func isShown() -> Bool { here.withLock { $0 } }
    func end() { here.withLock { $0 = false } }
}

/// What keeps the password of a database behind the face or the finger of its owner. There is one for each profile, by its name.
struct Latch: Sendable {
    enum Found: Equatable, Sendable { case password(String), refused, lost, barred, tired }
    enum Kept: Sendable { case kept, refused, barred, tired }

    var has: @Sendable (String) -> Bool = { _ in false }
    var keep: @Sendable (String, String) async -> Kept = { _, _ in .barred }
    var read: @Sendable (String) async -> Found = { _ in .refused }
    var forget: @Sendable (String) -> Void = { _ in }
}

/// The open database and what the screens see of it. All heavy work runs off the main thread.
@MainActor @Observable
final class Core {
    /// Every chat may have changed.
    nonisolated static let every: Int64 = 0
    /// The stories have changed, or who sees them.
    nonisolated static let tales: Int64 = -1
    /// So have the languages that are here.
    nonisolated static let tongues: Int64 = -2
    private static let minute = Duration.seconds(60)

    let settings = Settings()
    private(set) var session: Session?
    private(set) var status: Status?
    /// `nil` means not read yet.
    private(set) var talks: [Talk]?
    /// Open screens, the last one is on top.
    var pages: [Page] = [] {
        didSet {
            look()
            if let viewing, pages.last != viewing.page { endViewing() }
            if pages.last != oldValue.last { visits += 1 }
            // Under another page it waits. Left for good, nothing of it stays open on the disk.
            if oldValue.contains(.share), !pages.contains(.share) { refuse() }
            // The same with a photo or a film for a chat that has been left before it could be shown.
            let stays = { (one: Handed) in self.pages.contains { if case .chat(one.chat, _) = $0 { true } else { false } } }
            guard !handed.allSatisfy(stays) else { return }
            handed.filter { !stays($0) }.forEach { Self.takeBack($0.what.file) }
            handed = handed.filter(stays)
        }
    }
    /// A language that somebody has written in and that is not here, or the general package: the person is asked about it.
    var lacks: String?
    /// How many sheets that a letter or the panel has opened lie over the chat.
    var above = 0
    /// How many times another page has come to the top.
    @ObservationIgnored private(set) var visits = 0
    /// How many databases have been opened. Whoever held the session itself would keep a closed one from being opened again.
    @ObservationIgnored private(set) var logins = 0
    /// The database is being opened.
    private(set) var entering = false
    @ObservationIgnored private var fading: Task<Void, Never>?
    /// How many passwords are being looked at. What lies behind the face may go with one of them.
    private(set) var checking = 0
    /// The messages are hidden until opened with the password.
    private(set) var hidden = false
    /// The program is not the one in front: nothing of it may get into the pictures of the system.
    private(set) var covered = false
    /// The screen is being recorded or sent to another one. The curtain knows it from the system.
    var captured = false { didSet { look() } }
    /// Nothing of the messages can be seen now, whatever it is that hides them.
    var closed: Bool { covered || hidden || taken }
    var taken: Bool { captured && settings.noShots }
    /// What was typed on the first pages.
    var me = Me()
    /// The words of a just created identity: they are shown once.
    var fresh: String?
    /// A link opened in another app.
    var arrived: String?
    /// Files of another program that wait for a chat, and what is on its way to one: the first is looked at first.
    var offered: [URL] = []
    /// How many times the screen had been left when they came.
    @ObservationIgnored private var offeredIn = 0
    /// When one of them could not be taken over.
    @ObservationIgnored private var broken: ContinuousClock.Instant?
    var handed: [Handed] = []
    /// Our own link that was copied last: we do not offer people their own invitation.
    @ObservationIgnored var copied: String?
    /// The state of the clipboard after we have put something there.
    @ObservationIgnored var lent: Int?
    private(set) var notice: String?
    /// Whose database is open or being entered.
    private(set) var profile = 1
    private(set) var exists = false
    /// How many times there was something to hide, or a chat was hidden: what was counted before is wrong now.
    private(set) var concealed = 0
    /// Grows with every change of our stickers.
    var sets = 0
    @ObservationIgnored var latch = Latch() { didSet { latched = latch.has(name) } }
    /// The face or the finger opens this profile.
    private(set) var latched = false
    /// Closed by the person: no point in calling them back at once.
    private(set) var byHand = false
    /// How many times the program has left the screen: what was asked for before must not show up after.
    private(set) var departures = 0

    /// Asks the system for time to finish what was begun. The answer gives it back.
    @ObservationIgnored var grace: (@escaping @MainActor () -> Void) -> @MainActor () -> Void = { _ in {} }

    /// How many times each chat has changed.
    private var changes: [Int64: Int] = [:]
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var saying: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Unfinished text that is not in the database yet, and which one in turn it is: the same words may be typed twice.
    @ObservationIgnored private var pending: [Int64: (words: Words, turn: Int)] = [:]
    /// The list that was written last, until it is sent.
    @ObservationIgnored private var listing: (chat: Int64, list: Listed, turn: Int)?
    @ObservationIgnored private var turns = 0
    /// The chat that the core knows to be before the eyes of the person.
    @ObservationIgnored private var looked: Int64?
    /// The last reading of the chats failed, or something was taken out of it: the next one reads all of them.
    @ObservationIgnored private var missed = false
    private var left: ContinuousClock.Instant?
    /// Nobody looks at the pages: the app has left the screen, or the lock lies over them.
    var away: Bool { gone || hidden }
    var gone: Bool { left != nil }
    /// The small pictures of the chats: a row that comes back to the screen does not wait for its photo.
    @ObservationIgnored let pictures: NSCache<NSString, AnyObject> = {
        let all = NSCache<NSString, AnyObject>()
        all.totalCostLimit = 64 << 20
        return all
    }()
    /// The letter for one viewing that is open now, or is being opened.
    @ObservationIgnored private var viewing: (page: Page, sight: Sight, session: Session, blob: Int64?)?

    /// What is being recorded or prepared for the chats.
    @ObservationIgnored private(set) lazy var studio = Studio(self)

    private let folder: URL
    /// The database may think for seconds, and the threads that Swift shares between all tasks must not wait for it.
    private let slow = DispatchQueue(label: "slow", qos: .userInitiated)
    private let desk = DispatchQueue(label: "desk", qos: .userInitiated, attributes: .concurrent)
    /// Writes one at a time: otherwise an old draft could land on top of a new one.
    private let lane = DispatchQueue(label: "lane", qos: .userInitiated)

    init(folder: URL = .applicationSupportDirectory.appending(path: "messages", directoryHint: .isDirectory)) {
        self.folder = folder
        profile = settings.profile
        exists = FileManager.default.fileExists(atPath: place)
    }

    private var name: String { profile == 1 ? "messages" : "messages\(profile)" }
    private var place: String { folder.appending(path: name).path(percentEncoded: false) }

    // MARK: The way in

    func unlock(_ password: String) async -> String? {
        await enter { [place] in try Session.unlock(path: place, password: password) }
    }

    /// A backup in a file of ours. Before the door is shut behind the person: a cloud may be silent for ever, and whoever gives it up
    /// is free to go.
    func near(_ copy: Gift) async -> URL? { try? await off(desk) { try Self.fetch(copy) }.get() }

    /// A new identity, or an old one by its words. The copy is a file of ours and goes in any case. There were `before` departures
    /// when it was asked for.
    func create(_ password: String, words: String?, copy: URL? = nil, before: Int? = nil) async -> String? {
        defer { copy.map(Self.takeBack) }
        let me = me
        do {
            // What lies in it takes over the protection: while the phone is locked, a file that was open goes on, a closed one stays closed.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            // Only the encrypted copy that the person makes leaves this phone.
            var kept = URLResourceValues()
            kept.isExcludedFromBackup = true
            var folder = folder
            try folder.setResourceValues(kept)
        } catch {
            return said("internal")
        }
        let box = Opening()
        let wrong = await enter(before) { [place] in
            if let words, let copy { return (try Session.restore(path: place, password: password, words: words, from: copy.path(percentEncoded: false)), nil) }
            let new = try Session.create(path: place, password: password, words: words)
            guard words == nil else { return (new, nil) }
            do {
                let fresh = try new.words(password: password)
                // The identity is there by now, and the profile can be filled in later too.
                for write in [{ try new.setName(text: me.name) }, { try new.setAbout(text: me.about) }, { if let photo = me.photo { try new.setPhoto(file: photo) } }] {
                    do { try write() } catch { box.trouble = error }
                }
                return (new, fresh)
            } catch {
                new.lock()
                throw error
            }
        }
        guard wrong == nil else { return wrong }
        // Behind it lies the password of a database that is gone. Not before: a mistake in the words leaves the old one where it was.
        unfasten()
        // Whoever has gone away meanwhile hears of it inside.
        let news = copy != nil ? said("restored") : box.trouble.map(text(of:))
        if let news { Task { [logins] in await sayOnReturn(news, since: logins, aloud: false) } }
        return nil
    }

    /// Written once on another thread and read after that has ended.
    private final class Opening: @unchecked Sendable {
        /// What of the profile could not be written.
        var trouble: (any Error)?
    }

    private func enter(_ work: @escaping @Sendable () throws -> Session) async -> String? {
        await enter { (try work(), nil) }
    }

    /// Opens a database. Returns what is wrong.
    private func enter(_ since: Int? = nil, _ work: @escaping @Sendable () throws -> (Session, String?)) async -> String? {
        guard !entering, session == nil else { return nil }
        entering = true
        defer { entering = false }
        speak(language: said("language_tag"))
        let before = since ?? departures
        switch await off(desk, work) {
        case .success(let (new, words)):
            me = Me(step: me.step)
            fresh = words
            let old = new.replaced()
            if old { latch.forget(name) }
            start(new, left: before != departures)
            if old { if before == departures { unlatchSoon() } else { latched = latch.has(name) } }
            // The screen was left while the database was being opened: for how long, nobody has counted.
            if before != departures, settings.askAfter >= 0 { hide() }
            return nil
        case .failure(let error):
            return text(of: error)
        }
    }

    /// The page with the password is still going away, and it must not show that the face opens nothing any more.
    private func unlatchSoon() {
        fading = Task {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            unlatchNow()
        }
    }

    /// That page is out of sight: the next one must not ask for a face that opens nothing.
    private func unlatchNow() {
        guard let old = fading else { return }
        old.cancel()
        fading = nil
        latched = latch.has(name)
    }

    /// Nothing of the account stays on this phone.
    func destroy() async {
        guard !entering else { return }
        entering = true
        lock()
        unfasten()
        let done = await off(lane) { [place] in try msgrDestroy(place) }
        entering = false
        me = Me()
        exists = FileManager.default.fileExists(atPath: place)
        if case .failure(let error) = done { say(text(of: error)) }
    }

    /// Keeps the password behind the face or the finger. It has been checked.
    func fasten(_ password: String) async -> Latch.Kept {
        let (whose, now, before) = (name, session, departures)
        // The former one goes first, and the curtain must not ask for it meanwhile.
        latched = false
        let done = await latch.keep(whose, password)
        // Its dialog still covers us for a moment, and what is said then nobody hears.
        while covered, before == departures, (try? await Task.sleep(for: .milliseconds(50))) != nil {}
        // It takes a while, and the database may have been closed or erased meanwhile.
        guard let now, session === now else {
            latch.forget(whose)
            return .refused
        }
        latched = done == .kept
        return done
    }

    func unfasten() {
        latch.forget(name)
        latched = false
    }

    /// The system is asking for the face or the finger.
    private(set) var asking = false

    /// Opens with the face or the finger. Returns what is wrong; nothing is if the person has refused.
    func unlatch() async -> String? {
        // What lies behind the face may be going with one of them, and the chats with it. Or has gone: the next ones are opening.
        guard checking == 0, !entering else { return nil }
        let before = departures
        asking = true
        defer { asking = false }
        switch await latch.read(name) {
        case .password(let password):
            // The screen was left meanwhile: whoever is there now has not been looked at.
            guard before == departures else {
                look()
                return nil
            }
            // Open, only the lock lay over it, or the password was typed while the system was asking.
            guard session == nil else {
                hidden = false
                look()
                return nil
            }
            return await unlock(password)
        case .refused: return nil
        case .barred: return said("latch_none", knownBy ?? "Face ID")
        case .tired: return said("latch_tired", knownBy ?? "Face ID")
        case .lost:
            unfasten()
            return said("latch_lost")
        }
    }

    private func start(_ new: Session, left: Bool) {
        let ear = Ear()
        session = new
        logins += 1
        exists = true
        missed = false
        settings.profile = profile
        new.speaks(tags: Locale.preferredLanguages)
        new.listen(listener: ear)
        ear.changed(what: .everything)
        watching = Task { [weak self] in
            for await _ in ear.bell {
                guard let self else { return }
                let news = ear.take()
                // First the chats themselves: the page of one that is gone must not ask for its letters.
                await refresh(news.chats)
                guard !Task.isCancelled else { return }
                for chat in news.chats { changes[chat, default: 0] += 1 }
                // A batch of messages means one update, not a hundred.
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        // Covered alone says nothing: the dialog of the system for the face covers us too.
        if covered, left { leave() }
    }

    private func refresh(_ chats: Set<Int64>) async {
        let before = concealed
        if let now = await ask({ $0.status() }), before == concealed { status = now }
        guard chats.contains(where: { $0 >= Self.every }) || missed else { return }
        let whole = missed || talks == nil || chats.contains(Self.every)
        let known = whole ? [:] : Dictionary(uniqueKeysWithValues: (talks ?? []).filter { !chats.contains($0.id) }.map { ($0.id, $0) })
        let all = await ask { try Self.read($0, known) }
        guard let all else {
            missed = true
            return
        }
        // The screen was left while we were reading, or a chat was hidden: what was read may hold what is hidden by now.
        guard before == concealed else { return await refresh([Self.every]) }
        let gone = Set((talks ?? []).map(\.id)).subtracting(all.map(\.id))
        // The name of whoever has gone may stand in the chats that were not read again.
        missed = !whole && !gone.isEmpty
        talks = all
        pages.removeAll { $0.chat.map(gone.contains) ?? false }
        if missed { await refresh([Self.every]) }
    }

    /// Nothing has changed in the letters of the chats `same`.
    private nonisolated static func read(_ s: Session, _ same: [Int64: Talk]) throws -> [Talk] {
        func last(_ chat: Int64) throws -> Letter? {
            if let old = same[chat] { return old.last }
            return try s.messages(chat: chat, limit: 1).last
        }
        let people = try s.contacts().map { Talk(kind: .person($0), last: try last($0.id)) }
        let crowds = try s.groups().map { Talk(kind: .crowd($0), last: try last($0.id)) }
        let feeds = try s.channels().map { Talk(kind: .feed($0), last: try last($0.id)) }
        // A conversation without messages was just created: it belongs at the top.
        func time(_ talk: Talk) -> Int64 { talk.last?.timeMs ?? .max }
        return (people + crowds + feeds).sorted { $0.pinned != $1.pinned ? $0.pinned : time($0) > time($1) }
    }

    // MARK: Questions to the database

    private func off<T: Sendable>(_ queue: DispatchQueue, _ work: @escaping @Sendable () throws -> T) async -> Result<T, any Error> {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: Result(catching: work)) }
        }
    }

    /// Work with the database. Shows the error itself; the answer is then `nil`.
    func ask<T: Sendable>(_ work: @escaping @Sendable (Session) throws -> T) async -> T? { await ask(on: desk, work) }

    private func ask<T: Sendable>(on queue: DispatchQueue, _ work: @escaping @Sendable (Session) throws -> T) async -> T? {
        guard let s = session else { return nil }
        let done = await off(queue) { try work(s) }
        // The database was closed meanwhile: neither the answer nor the error concerns the next one.
        guard session === s else { return nil }
        switch done {
        case .success(let answer): return answer
        case .failure(let error):
            if case Trouble.Erased = error {
                // What lies behind the face opened the old database, and what was still to be told is of the old one.
                unfasten()
                logins += 1
                lock()
            } else {
                say(text(of: error))
            }
            return nil
        }
    }

    /// The same when no answer is needed.
    func tell(_ work: @escaping @Sendable (Session) throws -> Void) { Task { _ = await ask(work) } }

    /// What has become of a question with a password.
    enum Answer: Equatable {
        case done, wrong(String), over
        /// Done, but the database has been closed meanwhile.
        case late
    }

    /// The same with a password just typed. If it is that of duress, the app goes on with it as after a login, and whoever has
    /// asked has nothing more to do.
    func ask(_ password: String, _ work: @escaping @Sendable (Session, String) throws -> Void) async -> Answer {
        guard let s = session else { return .over }
        let before = departures
        checking += 1
        let done = await off(desk) { try work(s, password) }
        checking -= 1
        guard session === s else {
            // What lies behind the face opened the old database.
            if case .failure(Trouble.Erased) = done { unfasten(); logins += 1 }
            return if case .success = done { .late } else { .over }
        }
        guard case .failure(let error) = done else { return .done }
        guard case Trouble.Erased = error else { return .wrong(text(of: error)) }
        // The old database is gone. The cover stays until the new one opens: the page of the entrance would tell the difference.
        latch.forget(name)
        logins += 1
        lock(keepsCover: hidden)
        if let trouble = await unlock(password) { say(trouble) }
        // As with the ordinary password: whoever has left meanwhile is asked anew.
        if before == departures || session == nil { hidden = false } else if covered, left == nil { leave() }
        // The entrance or the curtain is there to stay, and would ask for a face that opens nothing.
        if before == departures, session != nil { unlatchSoon() } else { latched = latch.has(name) }
        look()
        return .over
    }

    private func text(of error: any Error) -> String {
        switch error as? Trouble {
        case .Said(let message), .Erased(let message): message
        case nil: if let error = error as? Crowded { said("story_many", error.free) } else { said(error is Unread ? "file_failed" : error is Heavy ? "story_heavy" : "internal") }
        }
    }

    /// What a reading of a chat depends on. Nobody has to know how it is counted.
    struct Mark: Equatable, Sendable {
        fileprivate let counts: [Int]
    }

    private func mark(_ chat: Int64?, _ also: Int64) -> Mark {
        guard let chat else { return Mark(counts: [changes.values.reduce(0, +)]) }
        return Mark(counts: [changes[chat, default: 0], changes[Self.every, default: 0], changes[also, default: 0]])
    }

    /// Reads at once and then whenever something changes in the chat or in what is named besides, or in any chat if none is named,
    /// one reading after another.
    func watch<T: Sendable>(_ chat: Int64?, or also: Int64 = Core.tales, _ work: @escaping @Sendable (Session) throws -> T, then: (T) async -> Void) async {
        var last: Mark?
        for await mark in Observations({ [weak self] in self?.mark(chat, also) }) {
            guard !Task.isCancelled, session != nil else { return }
            // Something has changed in another chat.
            guard mark != last else { continue }
            last = mark
            if let answer = await ask(work), !Task.isCancelled { await then(answer) }
        }
    }

    // MARK: Letters that are being written

    /// Puts the translation of a letter into its place, or the letter itself back.
    func turn(_ chat: Int64, _ m: Letter) async {
        if m.turned == .translated {
            _ = await ask { try $0.showOriginal(chat: chat, seq: m.seq, on: true) }
        } else {
            await missing(chat) { try $0.translate(chat: chat, seq: m.seq) }
        }
    }

    /// Whether new letters of the chat are translated by themselves.
    func translate(_ chat: Int64, _ on: Bool) async {
        await missing(chat) {
            try $0.setChatTongue(chat: chat, on: on)
            return try $0.chatTongue(chat: chat)?.missing
        }
    }

    /// A language that has to be downloaded first is asked about while the person is still there.
    private func missing(_ chat: Int64, _ work: @escaping @Sendable (Session) throws -> String?) async {
        let page = pages.last
        if let code = await ask(work) ?? nil, pages.last == page, !covered { lacks = code }
    }

    /// One after another, in the order they were asked for.
    func inLine<T: Sendable>(_ work: @escaping @Sendable (Session) throws -> T) async -> T? { await ask(on: lane, work) }

    /// Films, one after another: it may take minutes.
    func slowly<T: Sendable>(_ work: @escaping @Sendable (Session) throws -> T) async -> T? { await ask(on: slow, work) }

    /// A letter that is just being sent: `gone` says that it is in the database.
    private final class Flight: Sendable {
        let words: Words
        let gone = Atomic(false)

        init(_ words: Words) { self.words = words }

        /// What is left of a draft by now.
        func rest(_ all: Words) -> Words { gone.load(ordering: .acquiring) ? all.after(words) : all }
    }

    @ObservationIgnored private var flying: [Int64: Flight] = [:]

    func isSending(_ chat: Int64) -> Bool { flying[chat] != nil }

    private func land(_ chat: Int64, _ flight: Flight) { if flying[chat] === flight { flying[chat] = nil } }

    /// In line behind a letter that is just being sent: its text must not come back as a draft.
    func draft(_ chat: Int64) async -> Words? {
        while isSending(chat) { let _: Void? = await inLine { _ in } }
        if let draft = pending[chat] { return draft.words }
        let kept = await inLine { try $0.draft(chat: chat).words }
        return pending[chat]?.words ?? kept
    }

    /// Not written on every letter, yet leaving the screen and locking do not lose the last letters.
    func keepDraft(_ chat: Int64, _ words: Words) {
        // Nothing typed into a closed database may reach the next one.
        guard session != nil else { return }
        keep(chat, words)
        soon()
    }

    private func soon() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.flush() }
        }
    }

    private func keep(_ chat: Int64, _ words: Words) {
        turns += 1
        pending[chat] = (words, turns)
    }

    /// A list that has not been sent, or an empty one.
    func listDraft(_ chat: Int64) async -> Listed? {
        if let listing, listing.chat == chat { return listing.list }
        return await inLine { try $0.draft(chat: chat).list ?? Listed(title: "", points: []) }
    }

    func keepList(_ chat: Int64, _ list: Listed) {
        guard session != nil else { return }
        // Another chat has one of its own.
        if listing.map({ $0.chat != chat }) ?? false { flush() }
        turns += 1
        listing = (chat, list, turns)
        soon()
    }

    /// Sends a list, and with it goes its draft. `false` — it has not gone, and the draft is still there.
    func send(_ chat: Int64, to: Int64?, _ list: Listed) async -> Bool {
        let now = session
        if listing?.chat == chat { listing = nil }
        let done: Void? = await inLine { s in
            try s.keepList(chat: chat, list: list)
            try s.sendList(chat: chat, to: s.still(chat, to), list: list)
        }
        if done == nil, let now, session === now, listing == nil {
            turns += 1
            listing = (chat, list, turns)
        }
        return done != nil
    }

    /// Puts our tick in a list or takes it away.
    func tick(_ chat: Int64, _ letter: Letter, _ point: Int) {
        let on = !letter.ticked(point).contains(where: \.mine)
        tell { [seq = letter.seq] in try $0.tick(chat: chat, seq: seq, point: Int32(point), on: on) }
    }

    /// In the line at once: a letter that is sent next takes its draft with it.
    private func flush() {
        guard let s = session else { return }
        if let (chat, list, turn) = listing {
            lane.async { [weak self] in
                guard (try? s.keepList(chat: chat, list: list.kept)) != nil else { return }
                Task { @MainActor in if let self, self.session === s, self.listing?.turn == turn { self.listing = nil } }
            }
        }
        for (chat, draft) in pending {
            lane.async { [weak self, words = draft.words, turn = draft.turn] in
                // Not written: it is kept, the next attempt or the lock will write it.
                guard (try? s.keepDraft(chat: chat, words: words)) != nil else { return }
                Task { @MainActor in
                    guard let self, self.session === s, self.pending[chat]?.turn == turn else { return }
                    self.pending[chat] = nil
                }
            }
        }
    }

    /// Sends what has been typed, and with it goes its draft: the one in the database may be older, and it would stay.
    /// `false` — it has not gone, and the draft is still there.
    func send(_ chat: Int64, to: Int64?, _ words: Words) async -> Bool {
        let (now, flight) = (session, Flight(words))
        (pending[chat], flying[chat]) = (nil, flight)
        let done: Void? = await inLine { s in
            try? s.keepDraft(chat: chat, words: words)
            try s.sendText(chat: chat, to: s.still(chat, to), words: words)
            flight.gone.store(true, ordering: .releasing)
        }
        land(chat, flight)
        let gone = done != nil
        guard let now, session === now else { return gone }
        // The storage may be full: then the text is nowhere but in the field.
        if gone { settle(chat, words) } else if pending[chat] == nil { keep(chat, words) }
        return gone
    }

    /// It has gone. The page of the chat may be closed by now, and then nobody else takes it out of what was typed meanwhile.
    private func settle(_ chat: Int64, _ sent: Words) {
        guard let now = pending[chat]?.words, now.after(sent) != now else { return }
        keepDraft(chat, now.after(sent))
    }

    /// Sends a sticker. `instead` — of the text that has brought it up: its draft goes too.
    func send(_ chat: Int64, to: Int64?, _ place: StickerPlace, instead: String?) async -> Bool {
        let (now, old) = (session, pending[chat])
        if let instead, old?.words.text == instead { pending[chat] = nil }
        let flight = Flight(Words(text: instead ?? "", marks: []))
        flying[chat] = flight
        let done: Void? = await inLine { s in
            try s.sendSticker(chat: chat, to: s.still(chat, to), place: place)
            if instead != nil { try? s.keepDraft(chat: chat, words: Words(text: "", marks: [])) }
            flight.gone.store(true, ordering: .releasing)
        }
        land(chat, flight)
        guard let now, session === now else { return done != nil }
        if done != nil { instead.map { settle(chat, Words(text: $0, marks: [])) } } else if pending[chat] == nil, let old { keep(chat, old.words) }
        return done != nil
    }

    // MARK: Leaving and coming back

    /// The program goes from the front: the chooser of programs takes a picture of it in a moment.
    func cover() {
        covered = true
        lacks = nil
        look()
    }

    /// The app has left the screen. iOS stops it soon: what was begun is finished in the time the system gives.
    func leave() {
        covered = true
        lacks = nil
        byHand = false
        departures += 1
        unlatchNow()
        hush()
        studio.rest()
        guard session != nil, left == nil else { return }
        left = .now
        veil()
        // It has been seen, or not opened yet.
        pages.removeAll(where: \.isOnce)
        flush()
        if settings.askAfter == 0 { hide() }
        let over = Mutex(false)
        let stop: @MainActor () -> Void = { over.withLock { $0 = true } }
        let giveBack = grace(stop)
        let end = ContinuousClock.now + .seconds(25)
        Task {
            // First what is written just now, then the letters that wait; nothing is asked for longer than they need.
            _ = await off(lane) {}
            while !over.withLock({ $0 }), left != nil, .now < end {
                try? await Task.sleep(for: .milliseconds(500))
                // A circle that was being filmed is still written to its end, and what was chosen gets into the database.
                if studio.take != nil || !studio.makings.isEmpty || studio.passing > 0 { continue }
                guard await ask({ $0.isBusy() }) == true else { break }
            }
            giveBack()
        }
    }

    /// Nothing more is seen without the password. What another program gave before that was given by somebody who has gone.
    private func hide() {
        hidden = true
        guard offeredIn != departures else { return }
        refuse()
        leave(.share)
    }

    /// The app is on the screen again.
    func comeBack() {
        covered = false
        defer { look() }
        guard let gone = left else { return }
        left = nil
        guard session != nil else { return }
        let away = gone.duration(to: .now)
        if settings.askAfter >= 0, away >= Self.minute * max(settings.askAfter, 1) { hide() }
        // Of the circuits that were there half a minute ago none is left, though nobody has told us.
        tell { [far = away > .seconds(30)] in
            if far { $0.reconnect() }
            $0.hasten()
        }
    }

    /// Hidden chats are hidden again.
    private func veil() {
        guard let s = session else { return }
        let shown = s.conceal()
        guard shown || talks?.contains(where: \.hidden) == true else { return }
        concealed += 1
        missed = true
        pictures.removeAllObjects()
        if shown { status?.waiting = 0 }
        talks = talks?.filter { !$0.hidden }.map(\.unnamed)
        pages.removeAll { !$0.outlives }
    }

    /// Opens the messages with the password. Returns what is wrong.
    func uncover(_ password: String) async -> String? {
        let before = departures
        let answer = await ask(password) { try $0.checkPassword(password: $1) }
        // Nor is a mistake told to whoever is there now.
        if case .wrong(let trouble) = answer { return before == departures ? trouble : nil }
        // Left again while the password was being checked: it is asked for once more.
        if answer == .done, before == departures { hidden = false }
        look()
        return nil
    }

    /// Shows the chats hidden with this password, if there are any. `veils`: how many times they had been hidden when it was typed.
    /// What was typed before the screen was left reveals nothing after.
    func reveal(_ typed: String, veils: UInt64) async -> Bool {
        guard !covered else { return false }
        return await ask { try $0.reveal(typed: typed, veils: veils) } ?? false
    }

    /// Erases a chat with all it holds.
    func erase(_ talk: Talk) {
        pages = []
        Task { [id = talk.id, kind = talk.kind] in
            let done: Void? = await inLine {
                switch kind {
                case .person: try $0.removeContact(contact: id)
                case .crowd: try $0.removeGroup(group: id)
                case .feed: try $0.removeChannel(channel: id)
                }
            }
            if done != nil { forget([id]) }
        }
    }

    /// The same with those that are hidden.
    func erase(hidden chats: [Int64]) async {
        let done: Void? = await inLine { try $0.dropHidden(chats: chats) }
        guard done != nil else { return }
        forget(chats)
        say(said("drop_hidden_done"))
    }

    /// With somebody from a common group the same chat may begin again.
    private func forget(_ chats: [Int64]) {
        for id in chats { pending[id] = nil }
        if let of = listing?.chat, chats.contains(of) { listing = nil }
        pictures.removeAllObjects()
    }

    /// Hides a chat behind a password of its own.
    func hide(_ chat: Int64, _ password: String) async -> Bool {
        guard await ask({ try $0.hide(chat: chat, password: password) }) != nil else { return false }
        concealed += 1
        missed = true
        pictures.removeAllObjects()
        talks = talks?.filter { $0.id != chat }.map(\.unnamed)
        return true
    }

    func lock() {
        byHand = true
        unlatchNow()
        lock(keepsCover: false)
    }

    /// Wipes the keys and everything shown from memory.
    private func lock(keepsCover: Bool) {
        guard let old = session else { return }
        studio.close()
        takeBackCopied()
        (offered, handed) = ([], [])
        Self.setAside()
        let (drafts, list, sent) = (pending, listing, flying)
        (pending, listing, flying) = ([:], nil, [:])
        saving?.cancel()
        watching?.cancel()
        session = nil
        status = nil
        talks = nil
        pages = []
        pictures.removeAllObjects()
        fresh = nil
        left = nil
        looked = nil
        changes = [:]
        if !keepsCover { hidden = false }
        hush()
        let giveBack = grace {}
        // In the line at once: what is asked of the files next, like erasing them, has to wait until they are closed.
        lane.async {
            // What was being sent when the lock came is written down as a draft only if it has not gone.
            for (chat, draft) in drafts { try? old.keepDraft(chat: chat, words: sent[chat]?.rest(draft.words) ?? draft.words) }
            if let list { try? old.keepList(chat: list.chat, list: list.list.kept) }
            old.lock()
            // Nobody will fetch what was lent from a closed database.
            Self.clean()
            Task { @MainActor in
                // Until the former database has been overwritten its password opens what is left of it.
                while isErasing() { try? await Task.sleep(for: .milliseconds(300)) }
                giveBack()
            }
        }
    }

    /// Tells the core which chat is before the eyes of the person.
    private func look() {
        let chat: Int64? = if !closed, case .chat(let id, _) = pages.last { id } else { nil }
        guard let s = session, chat != looked else { return }
        looked = chat
        // The database may be busy for seconds.
        lane.async { s.look(chat: chat) }
    }

    // MARK: Where the person goes

    func go(_ page: Page) {
        // A double tap does not open a screen twice.
        guard pages.last != page else { return }
        // A link from another app comes over it: a one-time letter does not wait underneath.
        pages = pages.filter { !$0.isOnce } + [page]
    }

    /// Another program gives us a copy: the system has put it into a folder of ours, where it must not stay.
    func offer(_ file: URL) {
        // Nothing else of ours may be moved by an address that comes from outside.
        guard file.deletingLastPathComponent().lastPathComponent.hasSuffix("Inbox") else { return }
        // Several come one right after the other, and all of them go or none.
        if let broken, .now - broken < .seconds(1) {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let own = try? Self.adopt(file) else {
            broken = .now
            refuse()
            leave(.share)
            // Behind the curtain nobody would see it.
            Task { [logins] in await sayOnReturn(said("file_failed"), since: logins, aloud: true) }
            return
        }
        // What was given before the screen was left is not for the same person: they would all go together.
        if offeredIn != departures { refuse() }
        offeredIn = departures
        offered.append(own)
        // One such page is enough: an earlier one would still offer what has been turned down on this one.
        if session != nil, pages.last != .share { pages = pages.filter { $0 != .share && !$0.isOnce } + [.share] }
    }

    /// The person has turned away from what another program has given.
    func refuse() {
        offered.forEach(Self.takeBack)
        offered = []
    }

    /// Under another page it goes silently: nobody must find it empty on the way back.
    func leave(_ page: Page) { pages.removeAll { $0 == page } }

    /// Opens the letter of this page, for the only time. The answer is its file, which nobody else can find any more.
    func view(_ page: Page) async -> Int64? {
        guard case .once(let chat, let seq, _) = page, pages.last == page, !closed, let s = session else { return nil }
        let sight = Sight()
        viewing = (page, sight, s, nil)
        let blob = await ask { s -> Int64? in
            do {
                return try s.openOnce(chat: chat, seq: seq, page: sight)
            } catch {
                // Whoever leaves before its turn comes keeps it unopened, and there is nothing to tell them.
                if sight.isShown() { throw error }
                return nil
            }
        } ?? nil
        guard let blob else { return nil }
        guard sight.isShown() else {
            lane.async { try? s.dropFile(blob: blob) }
            return nil
        }
        viewing?.blob = blob
        return blob
    }

    /// Closed, left or locked: the letter that was open is gone for good.
    private func endViewing() {
        guard let old = viewing else { return }
        viewing = nil
        old.sight.end()
        if let blob = old.blob { lane.async { try? old.session.dropFile(blob: blob) } }
    }

    /// Back to the list, and with `chat` this chat above it.
    func visit(_ chat: Int64) { pages = [.chat(chat)] }

    /// What was said may be about a chat that is hidden now.
    private func hush() {
        saying?.cancel()
        notice = nil
    }

    /// The whole database is read for each answer of a search: not more often than this, and not under another page or the curtain.
    func rest(until shown: () -> Bool) async {
        repeat { guard (try? await Task.sleep(for: .seconds(1))) != nil else { return } } while closed || !shown()
    }

    /// What whoever comes back has to know too. Not in the chats that the duress password has opened meanwhile, and at the
    /// entrance, where anybody reads it, only if it is `aloud`.
    func sayOnReturn(_ text: String, since login: Int, aloud: Bool) async {
        while closed, (try? await Task.sleep(for: .milliseconds(200))) != nil {}
        if logins == login, aloud || session != nil { say(text) }
    }

    func say(_ text: String) {
        // Whoever comes back is not told of what was done before.
        guard !covered else { return }
        notice = text
        saying?.cancel()
        saying = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
}

/// What is wrong with a new password.
func problem(_ password: String, _ again: String) -> String? {
    password.unicodeScalars.count < 8 ? "password_short" : !same(password, again) ? "password_differs" : nil
}

/// Swift takes one letter written in two ways for the same one, and the database does not.
func same(_ one: String, _ other: String) -> Bool { one.utf8.elementsEqual(other.utf8) }

/// Inside the class this name belongs to its own function.
private func msgrDestroy(_ path: String) throws { try destroy(path: path) }

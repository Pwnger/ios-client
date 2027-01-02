import Foundation
import Observation
import Synchronization

/// The sound of the core: 16 kHz, mono, 16 bits, the low byte first.
nonisolated enum Sound {
    static let rate = 16_000
    static let second = 2 * rate
    /// What one bar stands for while it is being recorded.
    static let step = second / 20

    static func ms(_ raw: Data) -> Int64 { Int64(raw.count) * 1000 / Int64(second) }

    /// From 0 to 1. The square root makes quiet speech visible too.
    static func loudness(_ raw: Data) -> Float {
        let top = raw.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count - 1, by: 2).reduce(0) { max($0, abs(Int(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $1, as: Int16.self))))) }
        }
        return (Float(top) / 32768).squareRoot()
    }

    static func waves(_ raw: Data, count: Int = 36) -> [Float] {
        let step = max(raw.count / count / 2 * 2, 2)
        return (0..<count).map { loudness(raw.dropFirst($0 * step).prefix(step)) }
    }

    static func part(_ raw: Data, _ ms: ClosedRange<Int64>) -> Data {
        func at(_ ms: Int64) -> Int { min(Int(ms) * rate / 1000 * 2, raw.count) }
        return Data(raw.dropFirst(at(ms.lowerBound)).prefix(at(ms.upperBound) - at(ms.lowerBound)))
    }

    /// As a file that any player opens.
    static func wav(_ raw: Data) -> Data {
        func number(_ value: Int, _ size: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0.prefix(size)) } }
        var file = Data("RIFF".utf8) + number(36 + raw.count, 4) + Data("WAVEfmt ".utf8) + number(16, 4) + number(1, 2) + number(1, 2)
        file += number(rate, 4) + number(second, 4) + number(2, 2) + number(16, 2) + Data("data".utf8) + number(raw.count, 4)
        return file + raw
    }
}

/// What a microphone gives, piece by piece. It ends when it is stopped, or when a call takes the microphone away.
struct Hearing: Sendable {
    let pieces: AsyncStream<Data>
    let stop: @Sendable () -> Void
}

/// What to do with a recording once it has stopped.
enum After { case keep, send, drop }

/// How a circle is recorded, in points and bits. With two cameras a frame is tall: the main one above, the second one below it, and at
/// the bottom a strip, white while the second one is on.
nonisolated enum Round {
    static let side = 480
    static let band = 16
    static let tall = 2 * side + band
    static let rate = 1_000_000
    static let longest: Int64 = 60_000
}

/// The cameras with the microphone, and what makes a film of them.
@MainActor protocol Filming: AnyObject {
    /// Films until it is stopped, by itself for a minute at most. `write` puts bytes into the file, `step` hears how long it is by now.
    /// `nil` — nothing could be filmed.
    func run(_ write: @escaping @Sendable (Int64, Data) throws -> Void, _ step: @escaping @MainActor (Int64) -> Void) async -> Filmed?
    func stop()
}

struct Filmed: Sendable {
    let ms: Int64
    /// The second camera is somewhere in it.
    let both: Bool
    /// Everything has been written.
    let whole: Bool
}

/// The round window of the second camera on a circle: its middle and half of its width as parts of the circle; y goes down.
struct Inset: Equatable, Sendable {
    private(set) var (x, y, half) = (0.73, 0.73, 0.16)

    /// The window never leaves the circle: what is outside is not seen.
    mutating func move(_ right: Double, _ down: Double, zoom: Double = 1) {
        half = min(max(half * zoom, 0.08), 0.4)
        let (far, most) = (((x + right - 0.5) * (x + right - 0.5) + (y + down - 0.5) * (y + down - 0.5)).squareRoot(), 0.5 - half)
        let part = far > most ? most / far : 1
        (x, y) = (0.5 + (x + right - 0.5) * part, 0.5 + (y + down - 0.5) * part)
    }
}

/// A film that was chosen, before it is sent. It lies open in a folder of ours meanwhile: the system hands it over only like that.
struct Clip: Sendable, Identifiable {
    var id: URL { file }
    let file: URL
    /// As it is shown, already turned.
    let width: Int
    let height: Int
    let ms: Int64
    /// Bits in a second, 0 if nobody knows.
    let rate: Int

    /// The longest story; the core forgives a second more.
    private static let story: Int64 = 60_000

    /// What is longer than one story goes as several.
    var slices: [ClosedRange<Int64>] {
        // Less than half a second is not worth a story of its own.
        let count = max((ms - Take.shortest + Self.story - 1) / Self.story, 1)
        return (0..<count).map { $0 * Self.story...($0 == count - 1 ? max(ms, $0 * Self.story) : ($0 + 1) * Self.story) }
    }

    /// A story lies in a small mailbox and is watched over Tor: about 5 MB a minute.
    var storyRate: Int { min(Quality.storyRate, Quality.medium.rate(self)) }
}

/// How strongly to compress a chosen film.
enum Quality: Int, CaseIterable, Sendable {
    case low = 360, medium = 480, good = 720, best = 1080

    nonisolated static let sound = 64_000
    nonisolated static let storyRate = 600_000

    private var most: Int {
        switch self {
        case .low: 600_000
        case .medium: 1_200_000
        case .good: 2_500_000
        case .best: 5_000_000
        }
    }

    /// A film that is already smaller must not grow.
    func rate(_ clip: Clip) -> Int { clip.rate > 0 ? min(most, clip.rate) : most }

    /// About as many bytes come out.
    nonisolated static func size(_ rate: Int, _ ms: Int64) -> Int64 { Int64(rate + sound) / 8 * ms / 1000 }

    /// More points than the film has would change nothing.
    static func choices(_ clip: Clip) -> [Quality] {
        let enough = allCases.firstIndex { $0.rawValue >= min(clip.width, clip.height) } ?? allCases.count - 1
        return Array(allCases[...enough])
    }
}

/// A film to be made anew: of what, which part of it, and how strongly to compress it.
struct Order: Sendable {
    enum Source: Sendable {
        /// A circle of ours that waits in the database.
        case ours(Int64, Footage)
        case file(URL)
    }

    let from: Source
    var part: ClosedRange<Int64>?
    var inset = Inset()
    /// The shorter side at most.
    var short = Int.max
    var rate: Int
    /// No more bytes than this may come out.
    var most = Int64.max
}

/// A new film in the database.
struct Made: Sendable {
    let blob: Int64
    let width: Int
    let height: Int
    let ms: Int64
}

/// It does not become small enough.
struct Heavy: Error {}

/// There is room for so many stories only.
struct Crowded: Error { let free: Int }

/// A recording in progress. It lies in the chat as a draft from its first second, so nothing can lose it.
@MainActor @Observable
final class Take {
    /// Shorter than this is an accidental touch.
    nonisolated static let shortest: Int64 = 500
    private static let bars = 64

    let chat: Int64
    /// What films it, if it is a circle.
    let film: (any Filming)?
    fileprivate(set) var ms: Int64 = 0
    private(set) var levels: [Float] = []
    /// When the last piece came, and how many bars it brought: between two of them the picture flows by the clock.
    private(set) var heard = (at: Date.now, bars: 0)
    /// The microphone is still working.
    private(set) var on = true
    /// The finger has slid up: the recording goes on without it.
    var locked = false
    /// It goes for one viewing.
    var once = false
    /// Whatever stops it by itself leaves it in the chat.
    private(set) var then = After.keep
    private(set) var reply: Int64?
    /// Whether it has gone.
    @ObservationIgnored fileprivate var work: Task<Bool, Never>?
    @ObservationIgnored fileprivate var hearing: Hearing? { didSet { if !on { hearing?.stop() } } }

    fileprivate init(_ chat: Int64, _ film: (any Filming)?) { (self.chat, self.film) = (chat, film) }

    fileprivate func hear(_ piece: Data) {
        let new = stride(from: 0, to: piece.count, by: Sound.step).map { Sound.loudness(piece.dropFirst($0).prefix(Sound.step)) }
        levels = (levels + new).suffix(Self.bars)
        heard = (.now, new.count)
        ms += Sound.ms(piece)
    }

    fileprivate func end(_ what: After, _ reply: Int64? = nil) {
        guard on else { return }
        (then, self.reply) = (what, reply)
        stop()
    }

    fileprivate func stop() {
        on = false
        hearing?.stop()
        film?.stop()
    }
}

/// A recording that waits in the chat for a decision, and what has been decided about it so far.
@MainActor @Observable
final class Review {
    let blob: Int64
    private(set) var ms: Int64 = 0
    private(set) var bars = [Float](repeating: 0, count: 36)
    private(set) var damaged = false
    /// The chosen part, from 0 to 1.
    private(set) var from = 0.0
    private(set) var to = 1.0
    fileprivate(set) var once: Bool
    fileprivate(set) var busy = false
    let circle: Bool
    /// The frames of a circle.
    private(set) var film: Footage?
    /// Where the second camera goes.
    var inset = Inset()

    fileprivate init(_ blob: Int64, circle: Bool, once: Bool) { (self.blob, self.circle, self.once) = (blob, circle, once) }

    /// It can go as it is.
    fileprivate var plain: Bool { from == 0 && to == 1 && film?.height == film?.width }

    var span: ClosedRange<Int64> { Int64(from * Double(ms))...Int64(to * Double(ms)) }
    private var least: Double { min(Double(Take.shortest) / Double(max(ms, 1)), 1) }

    func begin(at part: Double) { from = min(max(part, 0), max(to - least, 0)) }
    func finish(at part: Double) { to = max(min(part, 1), min(from + least, 1)) }

    func load(_ core: Core) async {
        // Once more for a damaged one too: perhaps it only could not be read then.
        guard ms == 0 else { return }
        if circle {
            let read = await core.ask { [blob] in try $0.footage(blob) } ?? nil
            guard !Task.isCancelled else { return }
            (film, ms) = (read, read?.ms ?? 0)
            return damaged = ms == 0
        }
        let read = await core.ask { [blob] s in
            let raw = try s.voice(blob: blob)
            return (ms: Sound.ms(raw), bars: Sound.waves(raw))
        }
        guard !Task.isCancelled else { return }
        (ms, bars) = (read?.ms ?? 0, read?.bars ?? bars)
        damaged = ms == 0
    }
}

/// A file of another program. In a cloud it may have to be fetched first.
struct Gift: Sendable {
    let name: String
    let size: Int64?
    /// Hands it over for as long as it is being read.
    let read: @Sendable ((URL) throws -> Void) throws -> Void
    /// Gives it up while it is still being fetched.
    var stop: @Sendable () -> Void = {}
    /// It is not needed any more, whatever has become of it.
    var done: @Sendable () -> Void = {}
}

/// A file could not be read or written.
struct Unread: Error {}

extension URL {
    /// It calls itself a set of stickers.
    nonisolated var isSet: Bool { pathExtension.lowercased() == "pwngerstick" }
}

extension StickerPack {
    /// The set in a file, or what is wrong with it.
    nonisolated static func read(_ file: Gift) -> (StickerPack?, String) {
        var raw: Data?
        try? file.read { now in
            let from = try FileHandle(forReadingFrom: now)
            defer { try? from.close() }
            // One byte too many is enough to refuse it.
            raw = try from.read(upToCount: Int(heaviestPack()) + 1)
        }
        guard let raw else { return (nil, said("file_failed")) }
        do { return (try openPack(name: file.name, file: raw), "") } catch Trouble.Said(let message) { return (nil, message) } catch { return (nil, said("damaged")) }
    }

    /// A set is not shown in part: with one sticker damaged there is nothing to add or to give away.
    nonisolated func wrong() async -> String {
        await Task.detached {
            do { try self.check() } catch Trouble.Said(let message) { return message } catch { return said("damaged") }
            return ""
        }.value
    }
}

/// A file or a film on its way into the database, to go to a chat or to the stories.
@MainActor @Observable
final class Making: Identifiable {
    let chat: Int64
    /// It is made anew and not only copied.
    let anew: Bool
    fileprivate(set) var part = 0.0
    /// It is ready and on its way: too late to give it up.
    fileprivate(set) var sealed = false
    private let over = Over()
    private let stop: @Sendable () -> Void
    /// Its turn has not come yet. Given up, it does not wait for it: the one before may hang in a cloud.
    fileprivate var waits: (() -> Void)?

    fileprivate init(_ chat: Int64, anew: Bool = false, stop: @escaping @Sendable () -> Void = {}) { (self.chat, self.anew, self.stop) = (chat, anew, stop) }

    func cancel() {
        guard over.set() else { return }
        stop()
        waits?()
    }

    fileprivate var flag: Over { over }
}

private final class Over: Sendable {
    private enum State { case open, given, sealed }
    private let state = Mutex(State.open)
    var isSet: Bool { state.withLock { $0 == .given } }

    /// Gives it up. `false` — too late.
    func set() -> Bool {
        state.withLock { now in
            if now == .open { now = .given }
            return now == .given
        }
    }

    /// From here on it goes. Throws if it has been given up before that.
    func seal() throws {
        try state.withLock { now in
            guard now != .given else { throw CancellationError() }
            now = .sealed
        }
    }
}

/// Recordings and files on their way to become letters. They outlive the pages.
@MainActor @Observable
final class Studio {
    @ObservationIgnored unowned let core: Core
    /// Opens the microphone. `nil` — there is none now.
    @ObservationIgnored var listen: @Sendable () async -> Hearing? = { nil }
    /// Wakes the cameras up. `nil` — there are none.
    @ObservationIgnored var film: @MainActor () -> (any Filming)? = { nil }
    /// Makes a film in the new file it is given: how wide and how high it is and how long. It is told how far that is and whether to go
    /// on; `nil` — given up.
    @ObservationIgnored var press: @Sendable (Session, Order, Int64, (Double) -> Bool) throws -> (width: Int, height: Int, ms: Int64)? = { _, _, _, _ in throw Unread() }
    /// What waits in a chat, as the database has it.
    @ObservationIgnored var unsent: @Sendable (Session, Int64) throws -> Unsent = { try $0.unsent(chat: $1) }
    /// There is one microphone, so there is one recording.
    private(set) var take: Take?
    /// What waits in the chats that have been opened.
    private(set) var reviews: [Int64: Review] = [:]
    private(set) var makings: [Making] = []
    /// What other programs have given and what is not in the database yet.
    @ObservationIgnored var passing = 0
    /// The chats about which we know whether something waits there.
    private var known: Set<Int64> = []
    /// Whether a recording that could not be read yet is for one hearing: the disk may not know the person's last word.
    private var chosen: [Int64: Bool] = [:]
    /// The recording that has left each chat last: a reading begun before that may still bring it.
    private var left: [Int64: Int64] = [:]
    func knows(_ chat: Int64) -> Bool { known.contains(chat) }
    /// The file before: they go one after another, in the order they were chosen.
    @ObservationIgnored private var cart: Task<Void, Never>?

    init(_ core: Core) { self.core = core }

    // MARK: Recordings

    /// Begins a voice message or a circle. `false` — it cannot now: another recording may be waiting here, and a new one would take its place.
    func record(_ chat: Int64, circle: Bool = false) -> Bool {
        guard take == nil, core.session != nil, !core.closed, known.contains(chat), reviews[chat] == nil else { return false }
        let camera = circle ? film() : nil
        guard !circle || camera != nil else {
            core.say(said("no_camera"))
            return false
        }
        let new = Take(chat, camera)
        take = new
        new.work = Task {
            let gone = await run(new)
            if take === new { take = nil }
            return gone
        }
        return true
    }

    private func run(_ take: Take) async -> Bool {
        let (chat, film, session) = (take.chat, take.film, core.session)
        let recorded = if let film { await shoot(take, film) } else { await hear(take) }
        guard let whole = recorded else { return false }

        let (reply, once, short) = (take.reply, take.once, take.ms < Take.shortest)
        var gone = false
        if short || take.then == .drop {
            if take.then != .drop { core.say(said("record_short")) }
            await drop(chat)
        } else {
            // Not everything has been written: the person has to hear it before it goes.
            if take.then == .send, whole, film == nil { gone = await core.inLine { try $0.sendVoice(chat: chat, to: $0.still(chat, reply), fromMs: 0, toMs: .max, once: once) } != nil }
            if gone { forget(chat) } else { _ = await core.inLine { try $0.markOnce(chat: chat, once: once) } }
        }
        // In this order, or the empty field would flash between the recording and its review.
        await look(chat)
        // Whatever the disk has kept of it, it does not go for good against the person's word.
        if let review = reviews[chat] { review.once = once } else if core.session === session, !short, take.then != .drop, !gone { chosen[chat] = once }
        // With two cameras the person first decides where the second one goes.
        if film != nil, take.then == .send, whole, let review = reviews[chat] {
            await review.load(core)
            if review.film?.both == false {
                // It may be made anew for a minute, and the cameras are not needed for that.
                if self.take === take { self.take = nil }
                gone = await send(chat, to: reply)
            }
        }
        return gone
    }

    /// Whether everything has been written. `nil` — there was nothing.
    private func hear(_ take: Take) async -> Bool? {
        let chat = take.chat
        guard let hearing = await listen() else {
            core.say(said("no_mic"))
            return nil
        }
        take.hearing = hearing
        guard let out = await core.inLine({ try $0.dictate(chat: chat) }) else {
            take.stop()
            return nil
        }
        // Chosen before there was anything to mark.
        if take.once { _ = await core.inLine { try $0.markOnce(chat: chat, once: true) } }
        var (full, broken) = (false, false)
        for await piece in hearing.pieces where !full && !broken {
            switch await core.inLine({ _ in try out.add(sound: piece) }) {
            case .some(true): take.hear(piece)
            case .some(false): full = true
            case nil: broken = true
            }
            if full || broken { take.stop() }
        }
        // A call may have ended it.
        take.stop()
        if await core.inLine({ _ in try out.finish() }) == nil { broken = true }
        if full { core.say(said("record_cut")) }
        return !broken
    }

    private func shoot(_ take: Take, _ film: any Filming) async -> Bool? {
        let chat = take.chat
        guard let s = core.session, let blob = await core.inLine({ [once = take.once] s in
            let new = try s.newFile()
            try s.attach(chat: chat, blob: new, shape: .circle(ms: 0), once: once)
            return new
        }) else { return nil }
        let done = await film.run({ try s.writeFile(blob: blob, at: $0, data: $1) }, { take.ms = $0 })
        // Ended before the camera has woken up: it is not to blame.
        let given = !take.on
        // The system may have ended it.
        take.stop()
        guard let done else {
            if take.then != .drop, take.ms > 0 { core.say(said("file_failed")) } else if !given { core.say(said("no_camera")) }
            await drop(chat)
            return nil
        }
        take.ms = done.ms
        if done.ms >= Round.longest { core.say(said("record_cut")) }
        return await core.inLine { [once = take.once] in try $0.attach(chat: chat, blob: blob, shape: .circle(ms: done.ms), once: once) } != nil && done.whole
    }

    /// Whether it has gone.
    func end(_ what: After, to reply: Int64? = nil) async -> Bool {
        guard let now = take, now.on else { return false }
        now.end(what, reply)
        return await now.work?.value ?? false
    }

    /// The page or the screen is left: the recording waits in its chat.
    func rest() { take?.end(.keep) }

    /// Reads what waits in the chat. Until that succeeds nobody knows it: a new recording would take the place of the one that
    /// waits.
    func look(_ chat: Int64) async {
        guard let now = await core.inLine({ [unsent] in try unsent($0, chat) }) else { known.remove(chat); return }
        known.insert(chat)
        guard now.blob == nil || now.blob != left[chat] else { return }
        let once = chosen.removeValue(forKey: chat) ?? now.once
        guard let blob = now.blob, let shape = now.shape else { return reviews[chat] = nil }
        let circle = if case .circle = shape { true } else { false }
        if reviews[chat]?.blob != blob { reviews[chat] = Review(blob, circle: circle, once: once) }
    }

    /// The page of the chat asks again each second until it knows.
    func learn(_ chat: Int64) async {
        while !knows(chat), (try? await Task.sleep(for: .seconds(1))) != nil {
            if !knows(chat) { await look(chat) }
        }
    }

    func mark(_ chat: Int64, once: Bool) {
        reviews[chat]?.once = once
        Task { _ = await core.inLine { try $0.markOnce(chat: chat, once: once) } }
    }

    /// The same while it is being recorded. Kept at once: the program may end before the recording does.
    func mark(_ take: Take, once: Bool) {
        // Over already: from now on its review has the say.
        guard take.on else { return }
        take.once = once
        Task { _ = await core.inLine { [chat = take.chat] in try $0.markOnce(chat: chat, once: once) } }
    }

    func discard(_ chat: Int64) async {
        // Nor can it be sent any more while it is being thrown away.
        guard let now = reviews[chat], !now.busy else { return }
        now.busy = true
        defer { now.busy = false }
        await drop(chat)
        await look(chat)
    }

    private func drop(_ chat: Int64) async {
        if await core.inLine({ try $0.attach(chat: chat, blob: nil, shape: nil) }) != nil { forget(chat) }
    }

    /// Here already, before the chat is read again: should that fail, the recording would stay on the screen.
    private func forget(_ chat: Int64) {
        left[chat] = reviews.removeValue(forKey: chat)?.blob
    }

    /// Sends the chosen part of what waits in the chat.
    func send(_ chat: Int64, to reply: Int64?) async -> Bool {
        guard let now = reviews[chat], !now.busy, !now.damaged else { return false }
        now.busy = true
        defer { now.busy = false }
        // Who sees a story is decided now, not after the reading.
        let readers = chat == ours() ? await core.inLine { try $0.whoSees() } : nil
        guard chat != ours() || readers != nil else { return false }
        // The finger may have been quicker than the reading.
        await now.load(core)
        guard !now.damaged else {
            core.say(said("damaged_record"))
            return false
        }
        let (from, to, once) = (now.span.lowerBound, now.to == 1 ? .max : now.span.upperBound, now.once)
        let gone = if now.circle { await send(now, chat, to: reply, readers) } else { await core.inLine { try $0.sendVoice(chat: chat, to: $0.still(chat, reply), fromMs: from, toMs: to, once: once) } != nil }
        if gone { forget(chat) }
        await look(chat)
        return gone
    }

    /// A circle goes as it is, or what has been decided about it is done first.
    private func send(_ now: Review, _ chat: Int64, to reply: Int64?, _ readers: Readers?) async -> Bool {
        guard let film = now.film else { return false }
        let (blob, once, tale) = (now.blob, now.once, chat == ours())
        if now.plain, !tale { return await core.inLine { [ms = now.ms] in try $0.sendFile(chat: chat, to: $0.still(chat, reply), blob: blob, shape: .circle(ms: ms), once: once, of: blob) } != nil }
        let order = Order(
            from: .ours(blob, film), part: now.from == 0 && now.to == 1 ? nil : now.span, inset: now.inset, rate: tale ? Quality.storyRate : Round.rate,
            most: tale ? storyRoom() : .max)
        return await make(chat, for: readers) { s, readers, press, seal in
            guard let new = try press(order) else { return false }
            let shape = Shape.circle(ms: new.ms)
            do {
                try seal()
                if let readers { try s.publishFiles(parts: [Part(blob: new.blob, shape: shape)], to: readers, of: blob) } else {
                    try s.sendFile(chat: chat, to: s.still(chat, reply), blob: new.blob, shape: shape, once: once, of: blob)
                }
            } catch {
                try? s.dropFile(blob: new.blob)
                throw error
            }
            return true
        }
    }

    // MARK: Films

    /// Makes something new on the way to a chat, one after another: a phone has few encoders. For the stories it also hears who was to see
    /// them when that was decided. `work` seals it before it sends: what has been given up by then does not go. Whether it has gone.
    private func make(
        _ chat: Int64, for known: Readers? = nil, stop: @escaping @Sendable () -> Void = {}, _ work: @escaping @Sendable (Session, Readers?, (Order) throws -> Made?, () throws -> Void) throws -> Bool
    ) async -> Bool {
        guard core.session != nil else { return false }
        let new = Making(chat, anew: true, stop: stop)
        makings.append(new)
        // Given up, it is over at once, though its turn may still be far.
        let (ends, end) = AsyncStream.makeStream(of: Bool.self)
        new.waits = { [weak self, weak new] in
            self?.makings.removeAll { $0 === new }
            end.yield(false)
        }
        defer { makings.removeAll { $0 === new } }
        var readers = known
        if chat == ours(), readers == nil {
            // After what the person has changed about them just before.
            guard let now = await core.inLine({ try $0.whoSees() }) else { return false }
            readers = now
        }
        let (over, press) = (new.flag, press)
        Task { [readers] in
            let gone = await core.slowly { s in
                guard !over.isSet else { return false }
                do {
                    return try work(s, readers) { order in
                        try s.make(order, press) { done in
                            Task { @MainActor in new.part = done }
                            return !over.isSet
                        }
                    } _: {
                        try over.seal()
                        Task { @MainActor in new.sealed = true }
                    }
                } catch {
                    // Given up, it may fail just because of that.
                    if over.isSet { return false }
                    throw error
                }
            }
            end.yield(gone ?? false)
        }
        // Whoever asks may leave the page meanwhile, and the work goes on.
        return await Task {
            for await gone in ends { return gone }
            return false
        }.value
    }

    func send(_ clip: Clip, _ quality: Quality, once: Bool, _ chat: Int64, to reply: Int64?) {
        Task { await carry(clip, quality, once: once, chat, to: reply) }
    }

    /// The same for somebody who waits until it has gone or has been given up.
    func carry(_ clip: Clip, _ quality: Quality, once: Bool, _ chat: Int64, to reply: Int64?) async {
        let order = Order(from: .file(clip.file), short: quality.rawValue, rate: quality.rate(clip))
        _ = await make(chat, stop: stop(clip)) { s, _, press, seal in
            guard let new = try press(order) else { return false }
            do {
                try seal()
                try s.sendFile(chat: chat, to: s.still(chat, reply), blob: new.blob, shape: .video(width: Int32(new.width), height: Int32(new.height), ms: new.ms), once: once)
            } catch {
                try? s.dropFile(blob: new.blob)
                throw error
            }
            return true
        }
        try? FileManager.default.removeItem(at: clip.file)
    }

    /// Given up, the open copy does not wait for its turn.
    private func stop(_ clip: Clip) -> @Sendable () -> Void { { [file = clip.file] in try? FileManager.default.removeItem(at: file) } }

    /// A film as one story or as several, a minute each: all of them or none, or a second try would repeat the first ones.
    func publish(_ clip: Clip) {
        let (parts, rate) = (clip.slices, clip.storyRate)
        Task {
            _ = await make(ours(), stop: stop(clip)) { s, readers, press, seal in
                // The core looks at it once more, but the person should not wait for minutes to hear that.
                let free = try Int(mostStories()) - s.ownStories().count
                guard let readers, free >= parts.count else { throw Crowded(free: max(free, 0)) }
                var made: [Made] = []
                do {
                    for part in parts {
                        let order = Order(from: .file(clip.file), part: parts.count > 1 ? part : nil, short: Quality.medium.rawValue, rate: rate, most: storyRoom())
                        guard let new = try press(order) else { break }
                        made.append(new)
                    }
                    if made.count == parts.count {
                        try seal()
                        try s.publishFiles(parts: made.map { Part(blob: $0.blob, shape: .video(width: Int32($0.width), height: Int32($0.height), ms: $0.ms)) }, to: readers)
                        return true
                    }
                } catch {
                    made.forEach { try? s.dropFile(blob: $0.blob) }
                    throw error
                }
                made.forEach { try? s.dropFile(blob: $0.blob) }
                return false
            }
            try? FileManager.default.removeItem(at: clip.file)
        }
    }

    // MARK: Files

    /// The file goes as it is, with everything that is written inside. Only a set of stickers is known by its name and goes as a set.
    @discardableResult func send(_ gift: Gift, _ chat: Int64, to reply: Int64?) -> Task<Void, Never>? {
        guard core.session != nil else {
            gift.done()
            return nil
        }
        let new = Making(chat, stop: gift.stop)
        makings.append(new)
        new.waits = { [weak self, weak new] in
            gift.done()
            self?.makings.removeAll { $0 === new }
        }
        cart = Task { [before = cart, over = new.flag] in
            defer { gift.done() }
            await before?.value
            new.waits = nil
            if over.isSet {
            } else if URL(filePath: gift.name).isSet {
                let (pack, trouble) = await Task.detached { StickerPack.read(gift) }.value
                let bad = if let pack { await pack.wrong() } else { trouble }
                if let pack, bad.isEmpty {
                    _ = await core.ask { s in
                        guard (try? over.seal()) != nil else { return }
                        Task { @MainActor in new.sealed = true }
                        try s.sendSet(chat: chat, to: s.still(chat, reply), pack: pack)
                    }
                } else if !over.isSet { core.say(bad) }
            } else {
                _ = await core.ask { s in
                    guard let blob = try s.copy(gift, step: { done in
                        if let size = gift.size, size > 0 { Task { @MainActor in new.part = min(Double(done) / Double(size), 1) } }
                        return !over.isSet
                    }) else { return }
                    do {
                        try over.seal()
                        Task { @MainActor in new.sealed = true }
                        try s.sendFile(chat: chat, to: s.still(chat, reply), blob: blob, shape: .file(name: gift.name), once: false)
                    } catch {
                        try? s.dropFile(blob: blob)
                        if !over.isSet { throw error }
                    }
                }
            }
            makings.removeAll { $0 === new }
        }
        return cart
    }

    /// The database is about to close: a recording stays in its chat, the rest is given up.
    func close() {
        rest()
        makings.forEach { $0.cancel() }
        makings = []
        cart = nil
        reviews = [:]
        (known, chosen, left) = ([], [:], [:])
    }
}

nonisolated extension Session {
    /// The database keeps files in parts of this size: a piece that is a whole number of them costs the least.
    private static let piece = 8 * 7 * 16_384

    /// The letter that is answered may be gone by now, or its chat hidden: no reason to lose the rest.
    func still(_ chat: Int64, _ reply: Int64?) -> Int64? { reply.flatMap { (try? isHere(chat: chat, seq: $0)) == true ? $0 : nil } }

    /// Copies a file into the database. `step` hears how much is there and tells whether to go on; `nil` — given up.
    fileprivate func copy(_ gift: Gift, step: (Int64) -> Bool) throws -> Int64? {
        let blob = try newFile()
        var whole = false
        defer { if !whole { try? dropFile(blob: blob) } }
        do {
            try gift.read { file in
                // Not a handle: what it reads stays in memory until the very end.
                guard let from = InputStream(url: file) else { throw Unread() }
                from.open()
                defer { from.close() }
                var (at, room): (Int64, [UInt8]) = (0, .init(repeating: 0, count: Self.piece))
                while step(at) {
                    let got = from.read(&room, maxLength: room.count)
                    guard got >= 0 else { throw Unread() }
                    guard got > 0 else { return whole = true }
                    try writeFile(blob: blob, at: at, data: Data(room.prefix(got)))
                    at += Int64(got)
                }
            }
        } catch {
            // Given up, it may fail just because of that.
            if !step(0) { return nil }
            throw error
        }
        return whole ? blob : nil
    }

    func footage(_ blob: Int64) throws -> Footage? { try Footage(fileSize(blob: blob)) { try readFile(blob: blob, at: $0, len: Int32($1)) } }

    /// Makes a film. Encoders take the rate for advice: what has come out too big is made anew, but no more than three times, for each may
    /// take minutes. With less than the least rate nothing would be seen.
    fileprivate func make(
        _ order: Order, _ press: @escaping (Session, Order, Int64, (Double) -> Bool) throws -> (width: Int, height: Int, ms: Int64)?, step: (Double) -> Bool
    ) throws -> Made? {
        let least = 100_000
        var (now, kept) = (order, false)
        while true {
            let blob = try newFile()
            defer { if !kept { try? dropFile(blob: blob) } }
            guard let new = try press(self, now, blob, step) else { return nil }
            let size = try fileSize(blob: blob)
            if size <= order.most {
                kept = true
                return Made(blob: blob, width: new.width, height: new.height, ms: new.ms)
            }
            guard now.rate > least else { throw Heavy() }
            now.rate = now.rate == order.rate ? max(Int(Double(now.rate) * 0.8 * Double(order.most) / Double(size)), least) : least
        }
    }

    /// Writes a file of the database into an open one.
    fileprivate func copy(_ blob: Int64, to file: FileHandle) throws {
        let size = try fileSize(blob: blob)
        for at in stride(from: 0, to: size, by: Self.piece) { try file.write(contentsOf: readFile(blob: blob, at: at, len: Int32(Self.piece))) }
    }
}

extension Core {
    /// Open copies of what the person saves. They lie here only while the system asks where to.
    private nonisolated static let lent = URL.temporaryDirectory.appending(path: "lent", directoryHint: .isDirectory)

    /// Puts something where the system can move it to the place that the person names.
    /// `anywhere`: the person is not asked about it, so they need not wait on the page.
    func lend(as name: String, anywhere: Bool = false, _ write: @escaping @Sendable (Session, URL) throws -> Void) async -> URL? {
        let (before, visit) = (departures, visits)
        let place = Self.lent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let file = await ask { s -> URL in
            let file = place.appending(path: name, directoryHint: .notDirectory)
            do {
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                try write(s, file)
            } catch {
                throw error is Trouble ? error : Unread()
            }
            return file
        }
        // Whoever has left the page or the screen meanwhile is asked nothing when they come back.
        if file != nil, anywhere || before == departures && visit == visits { return file }
        try? FileManager.default.removeItem(at: place)
        return nil
    }

    /// A copy that lies with us: whoever reads it does not wait for a cloud.
    nonisolated static func fetch(_ gift: Gift) throws -> URL {
        let place = lent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let own = place.appending(path: "copy", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            try gift.read { try FileManager.default.copyItem(at: $0, to: own) }
        } catch {
            takeBack(own)
            throw error
        }
        return own
    }

    /// An open copy of a file of ours.
    func lend(_ blob: Int64, as name: String, sound: Bool = false, anywhere: Bool = false) async -> URL? {
        await lend(as: name, anywhere: anywhere) { s, file in
            guard FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil) else { throw Unread() }
            let to = try FileHandle(forWritingTo: file)
            defer { try? to.close() }
            if sound { try to.write(contentsOf: Sound.wav(s.voice(blob: blob))) } else { try s.copy(blob, to: to) }
        }
    }

    /// A set of stickers.
    func lend(_ pack: StickerPack) async -> URL? { await lend(as: "\(pack.full()).pwngerStick") { try pack.file().bytes.write(to: $1) } }

    /// Everything, in a file that only the 24 words open.
    func lendBackup() async -> URL? {
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        return await lend(as: "backup-\(day).bin") { try $0.exportBackup(to: $1.path(percentEncoded: false)) }
    }

    /// Letters that wait, in a file for somebody to carry. Only those they are for can read them.
    func lendBundle() async -> URL? { await lend(as: "letters.bin") { try $0.exportLetters().write(to: $1) } }

    func take(bundle: Gift) async {
        let got = await ask { s -> Exchanged in
            let box = Taken()
            do { try bundle.read { box.got = try s.importLetters(file: $0.path(percentEncoded: false)) } } catch let trouble as Trouble { throw trouble } catch { throw Unread() }
            guard let got = box.got else { throw Unread() }
            return got
        }
        if let got { say(said("bundle_opened", Int(got.own), Int(got.carried))) }
    }

    /// Written once on another thread and read after that has ended.
    private final class Taken: @unchecked Sendable { var got: Exchanged? }

    nonisolated static func takeBack(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    /// The system asks about one file at a time: a second one goes back while the first is there.
    nonisolated static func first(_ now: URL?, _ new: URL?) -> URL? {
        if now != nil, let new { takeBack(new) }
        return now ?? new
    }

    /// Films that were chosen lie here until they are sent or given up.
    private nonisolated static let chosen = URL.temporaryDirectory.appending(path: "chosen", directoryHint: .isDirectory)
    /// Those of a session that is over.
    private nonisolated static let gone = URL.temporaryDirectory.appending(path: "gone", directoryHint: .isDirectory)

    /// Takes over a film that the system lends only for a moment.
    nonisolated static func keep(_ film: URL) throws -> URL {
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        let own = chosen.appending(path: UUID().uuidString + "." + film.pathExtension, directoryHint: .notDirectory)
        try FileManager.default.copyItem(at: film, to: own)
        return own
    }

    /// Takes over what another program has given, under its own name.
    nonisolated static func adopt(_ file: URL) throws -> URL {
        let place = chosen.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let own = place.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
            try FileManager.default.moveItem(at: file, to: own)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: own.path(percentEncoded: false))
        return own
    }

    /// The session of these files is over. Erasing them takes time, and what comes meanwhile is already for the next one.
    nonisolated static func setAside() {
        try? FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: chosen, to: gone.appending(path: UUID().uuidString, directoryHint: .isDirectory))
    }

    /// Erases what was set aside, and what a save has left.
    nonisolated static func clean() {
        try? FileManager.default.removeItem(at: lent)
        try? FileManager.default.removeItem(at: gone)
    }
}

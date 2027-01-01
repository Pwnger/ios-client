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

/// A recording in progress. It lies in the chat as a draft from its first second, so nothing can lose it.
@MainActor @Observable
final class Take {
    /// Shorter than this is an accidental touch.
    static let shortest: Int64 = 500
    private static let bars = 64

    let chat: Int64
    private(set) var ms: Int64 = 0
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

    fileprivate init(_ chat: Int64) { self.chat = chat }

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

    fileprivate init(_ blob: Int64, once: Bool) { (self.blob, self.once) = (blob, once) }

    var span: ClosedRange<Int64> { Int64(from * Double(ms))...Int64(to * Double(ms)) }
    private var least: Double { min(Double(Take.shortest) / Double(max(ms, 1)), 1) }

    func begin(at part: Double) { from = min(max(part, 0), max(to - least, 0)) }
    func finish(at part: Double) { to = max(min(part, 1), min(from + least, 1)) }

    func load(_ core: Core) async {
        guard ms == 0, !damaged else { return }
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
}

/// A file could not be read or written.
struct Unread: Error {}

/// A file that is being copied into the database to go to a chat.
@MainActor @Observable
final class Making: Identifiable {
    let chat: Int64
    fileprivate(set) var part = 0.0
    private let over = Over()
    private let stop: @Sendable () -> Void

    fileprivate init(_ chat: Int64, _ stop: @escaping @Sendable () -> Void) { (self.chat, self.stop) = (chat, stop) }

    func cancel() {
        over.set()
        stop()
    }

    fileprivate var flag: Over { over }
}

private final class Over: Sendable {
    private let over = Mutex(false)
    var isSet: Bool { over.withLock { $0 } }
    func set() { over.withLock { $0 = true } }
}

/// Recordings and files on their way to become letters. They outlive the pages.
@MainActor @Observable
final class Studio {
    @ObservationIgnored private unowned let core: Core
    /// Opens the microphone. `nil` — there is none now.
    @ObservationIgnored var listen: @Sendable () async -> Hearing? = { nil }
    /// There is one microphone, so there is one recording.
    private(set) var take: Take?
    /// What waits in the chats that have been opened.
    private(set) var reviews: [Int64: Review] = [:]
    private(set) var makings: [Making] = []
    /// The chats about which we know whether something waits there.
    @ObservationIgnored private var known: Set<Int64> = []
    /// The file before: they go one after another, in the order they were chosen.
    @ObservationIgnored private var cart: Task<Void, Never>?

    init(_ core: Core) { self.core = core }

    // MARK: Recordings

    /// Begins a voice message. `false` — it cannot now: another recording may be waiting here, and a new one would take its place.
    func record(_ chat: Int64) -> Bool {
        guard take == nil, core.session != nil, !core.closed, known.contains(chat), reviews[chat] == nil else { return false }
        let new = Take(chat)
        take = new
        new.work = Task {
            let gone = await run(new)
            if take === new { take = nil }
            return gone
        }
        return true
    }

    private func run(_ take: Take) async -> Bool {
        let chat = take.chat
        guard let hearing = await listen() else {
            core.say(said("no_mic"))
            return false
        }
        take.hearing = hearing
        guard let out = await core.inLine({ try $0.dictate(chat: chat) }) else {
            take.stop()
            return false
        }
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

        let (reply, once, short) = (take.reply, take.once, take.ms < Take.shortest)
        var gone = false
        if short || take.then == .drop {
            if take.then != .drop { core.say(said("record_short")) }
            await drop(chat)
        } else {
            // Not everything has been written: the person has to hear it before it goes.
            if take.then == .send, !broken { gone = await core.inLine { try $0.sendVoice(chat: chat, to: $0.still(chat, reply), fromMs: 0, toMs: .max, once: once) } != nil }
            if !gone, once { _ = await core.inLine { try $0.markOnce(chat: chat, once: true) } }
        }
        // In this order, or the empty field would flash between the recording and its review.
        await look(chat)
        return gone
    }

    /// Whether it has gone.
    func end(_ what: After, to reply: Int64? = nil) async -> Bool {
        guard let now = take, now.on else { return false }
        now.end(what, reply)
        return await now.work?.value ?? false
    }

    /// The page or the screen is left: the recording waits in its chat.
    func rest() { take?.end(.keep) }

    /// Reads what waits in the chat.
    func look(_ chat: Int64) async {
        guard let now = await core.inLine({ try $0.unsent(chat: chat) }) else { return }
        known.insert(chat)
        guard let blob = now.blob, case .voice = now.shape else { return reviews[chat] = nil }
        if reviews[chat]?.blob != blob { reviews[chat] = Review(blob, once: now.once) }
    }

    func mark(_ chat: Int64, once: Bool) {
        reviews[chat]?.once = once
        Task { _ = await core.inLine { try $0.markOnce(chat: chat, once: once) } }
    }

    func discard(_ chat: Int64) async {
        await drop(chat)
        await look(chat)
    }

    private func drop(_ chat: Int64) async { _ = await core.inLine { try $0.attach(chat: chat, blob: nil, shape: nil) } }

    /// Sends the chosen part of what waits in the chat.
    func send(_ chat: Int64, to reply: Int64?) async -> Bool {
        guard let now = reviews[chat], !now.busy, !now.damaged else { return false }
        now.busy = true
        defer { now.busy = false }
        let (from, to, once) = (now.span.lowerBound, now.to == 1 ? .max : now.span.upperBound, now.once)
        let gone = await core.inLine { try $0.sendVoice(chat: chat, to: $0.still(chat, reply), fromMs: from, toMs: to, once: once) } != nil
        await look(chat)
        return gone
    }

    // MARK: Files

    /// The file goes as it is, with everything that is written inside.
    func send(_ gift: Gift, _ chat: Int64, to reply: Int64?) {
        guard core.session != nil else { return }
        let new = Making(chat, gift.stop)
        makings.append(new)
        cart = Task { [before = cart, over = new.flag] in
            await before?.value
            if !over.isSet {
                _ = await core.ask { s in
                    guard let blob = try s.copy(gift, step: { done in
                        if let size = gift.size, size > 0 { Task { @MainActor in new.part = min(Double(done) / Double(size), 1) } }
                        return !over.isSet
                    }) else { return }
                    do {
                        try s.sendFile(chat: chat, to: s.still(chat, reply), blob: blob, shape: .file(name: gift.name), once: false)
                    } catch {
                        try? s.dropFile(blob: blob)
                        throw error
                    }
                }
            }
            makings.removeAll { $0 === new }
        }
    }

    /// The database is about to close: a recording stays in its chat, the rest is given up.
    func close() {
        rest()
        makings.forEach { $0.cancel() }
        makings = []
        cart = nil
        reviews = [:]
        known = []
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

    /// Writes a file of the database into an open one.
    fileprivate func copy(_ blob: Int64, to file: FileHandle) throws {
        let size = try fileSize(blob: blob)
        for at in stride(from: 0, to: size, by: Self.piece) { try file.write(contentsOf: readFile(blob: blob, at: at, len: Int32(Self.piece))) }
    }
}

extension Core {
    /// Open copies of what the person saves. They lie here only while the system asks where to.
    private nonisolated static let lent = URL.temporaryDirectory.appending(path: "lent", directoryHint: .isDirectory)

    /// Makes an open copy of a file of ours, for the system to move to where the person says.
    func lend(_ blob: Int64, as name: String, sound: Bool = false) async -> URL? {
        let before = departures
        let file = await ask { s -> URL in
            Self.takeBack()
            let file = Self.lent.appending(path: name, directoryHint: .notDirectory)
            do {
                try FileManager.default.createDirectory(at: Self.lent, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                guard FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil) else { throw Unread() }
                let to = try FileHandle(forWritingTo: file)
                defer { try? to.close() }
                if sound { try to.write(contentsOf: Sound.wav(s.voice(blob: blob))) } else { try s.copy(blob, to: to) }
            } catch {
                Self.takeBack()
                throw error is Trouble ? error : Unread()
            }
            return file
        }
        // Whoever has left the screen meanwhile is asked nothing when they come back.
        if file != nil, before == departures { return file }
        Self.takeBack()
        return nil
    }

    /// The same for a set of stickers.
    func lend(_ pack: StickerPack) async -> URL? {
        await ask { _ in
            let (now, file) = (pack.file(), Self.lent.appending(path: "\(pack.full()).pwngerStick", directoryHint: .notDirectory))
            Self.takeBack()
            do {
                try FileManager.default.createDirectory(at: Self.lent, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                try now.bytes.write(to: file)
            } catch {
                Self.takeBack()
                throw Unread()
            }
            return file
        }
    }

    nonisolated static func takeBack() { try? FileManager.default.removeItem(at: lent) }
}

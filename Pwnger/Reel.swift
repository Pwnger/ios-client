import Foundation

/// One frame of the picture, or one packet of the sound: where it lies in the film and when it begins, in ticks of its track.
struct Packet: Equatable, Sendable {
    let place: Int64
    let size: Int
    let start: Int64
    /// It can be shown without the ones before it.
    var key = true
}

/// A film as everybody plays it: H.264 and AAC in an MP4. It is written straight into the encrypted database, so that nothing of it
/// ever lies open on the disk. The pictures come in the order they are shown.
/// shortcut: the list of the frames is written at the end, so killed in the middle the program loses the film; fragments would keep it.
nonisolated final class Reel {
    enum Side: Int, CaseIterable, Sendable {
        case picture, sound

        /// Ticks in a second. For the sound that is its rate.
        var scale: Int64 { self == .picture ? 90_000 : 44_100 }
    }

    /// Samples of the sound in a packet.
    static let packet: Int64 = 1024

    private let write: (Int64, Data) throws -> Void
    private var room: Data
    private var at: Int64 = 0
    private var tracks: [Side: [Packet]] = [:]
    /// How the picture is to be decoded: the record `avcC`.
    private var look: (width: Int, height: Int, config: Data)?
    /// The sound before this tick is there only for the decoder.
    var skip: Int64 = 0
    /// Both cameras are somewhere in the picture. Only we ask, so it stands where others put the version of the format.
    var both = false

    init(_ write: @escaping (Int64, Data) throws -> Void) {
        self.write = write
        let head = box("ftyp", Data("isom".utf8), be(512), Data("isomiso2avc1mp41".utf8))
        body = Int64(head.count)
        // How long this box is becomes known at the end.
        room = [head, be(1), Data("mdat".utf8), be(0), be(0)].joined
    }

    private let body: Int64

    func shape(width: Int, height: Int, config: Data) { if look == nil { look = (width, height, config) } }

    func add(_ data: Data, at start: Int64, key: Bool = true, to side: Side) throws {
        tracks[side, default: []].append(Packet(place: at + Int64(room.count), size: data.count, start: start, key: key))
        room += data
        if room.count >= 1 << 18 { try flush() }
    }

    private func flush() throws {
        try write(at, room)
        at += Int64(room.count)
        room = Data()
    }

    /// Ends the film. Without a picture there is none, and the answer is `nil`; else how long it is in milliseconds. The last picture
    /// stays until `known` if that is known: a recorded screen has a new one only when something changes.
    func close(until known: Int64 = 0) throws -> Int64? {
        guard let look, let pictures = tracks[.picture], let last = pictures.last else { return nil }
        let end = at + Int64(room.count)
        let step = pictures.count > 1 ? min(last.start - pictures[pictures.count - 2].start, Side.picture.scale) : Side.picture.scale / 30
        let lasts = known > last.start ? known : last.start + step
        let ms = lasts * 1000 / Side.picture.scale
        let unit = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000].map { be($0) }.joined
        var all = [full("mvhd", 0, be(0), be(0), be(1000), be(ms), be(0x10000), be(0x100, 2), Data(count: 10), unit, Data(count: 24), be(3))]
        for side in Side.allCases {
            guard let frames = tracks[side], let final = frames.last else { continue }
            let (picture, from) = (side == .picture, frames[0].start)
            let whole = picture ? lasts : final.start + Self.packet
            let shown = picture ? ms : max(whole - skip, 0) * 1000 / side.scale
            let size = picture ? [be(Int64(look.width) << 16), be(Int64(look.height) << 16)].joined : Data(count: 8)
            var parts = [full("tkhd", 3, be(0), be(0), be(Int64(side.rawValue + 1)), be(0), be(shown), Data(count: 12), be(picture ? 0 : 0x100, 2), be(0, 2), unit, size)]
            if !picture {
                // Nothing for as long as it is late, and then from where it is meant to be heard.
                let late = [be((from - skip) * 1000 / side.scale), be(0xFFFF_FFFF), be(0x10000)].joined
                let heard = [be(max(whole - max(from, skip), 0) * 1000 / side.scale), be(max(skip - from, 0)), be(0x10000)].joined
                parts.append(box("edts", full("elst", 0, be(from > skip ? 2 : 1), from > skip ? late : Data(), heard)))
            }
            let media = full("mdhd", 0, be(0), be(0), be(side.scale), be(whole - from), be(0x55C4, 2), be(0, 2))
            let name = full("hdlr", 0, be(0), Data((picture ? "vide" : "soun").utf8), Data(count: 13))
            let place = box("dinf", full("dref", 0, be(1), full("url ", 1)))
            let kind = picture ? full("vmhd", 1, Data(count: 8)) : full("smhd", 0, Data(count: 4))
            let list = box("stbl", table(frames, whole, picture ? shot(look) : speech))
            parts.append(box("mdia", media, name, box("minf", kind, place, list)))
            all.append(box("trak", parts.joined))
        }
        room += box("moov", all.joined)
        try flush()
        if both { try write(12, be(513)) }
        try write(body + 8, [be(0), be(end - body)].joined)
        return ms
    }

    private func table(_ frames: [Packet], _ end: Int64, _ what: Data) -> Data {
        var runs: [(count: Int64, lasts: Int64)] = []
        for (i, frame) in frames.enumerated() {
            let lasts = max((i + 1 < frames.count ? frames[i + 1].start : end) - frame.start, 0)
            if runs.last?.lasts == lasts { runs[runs.count - 1].count += 1 } else { runs.append((1, lasts)) }
        }
        let keys = frames.indices.filter { frames[$0].key }
        let count = be(Int64(frames.count))
        var all = [full("stsd", 0, be(1), what), full("stts", 0, be(Int64(runs.count)), runs.map { [be($0.count), be($0.lasts)].joined }.joined)]
        if keys.count < frames.count { all.append(full("stss", 0, be(Int64(keys.count)), keys.map { be(Int64($0 + 1)) }.joined)) }
        // Every frame is a chunk of its own.
        all.append(full("stsc", 0, be(1), be(1), be(1), be(1)))
        all.append(full("stsz", 0, be(0), count, frames.map { be(Int64($0.size)) }.joined))
        all.append(full("stco", 0, count, frames.map { be($0.place) }.joined))
        return all.joined
    }

    private func shot(_ look: (width: Int, height: Int, config: Data)) -> Data {
        let size = [be(Int64(look.width), 2), be(Int64(look.height), 2)].joined
        return box("avc1", Data(count: 6), be(1, 2), Data(count: 16), size, be(0x48_0000), be(0x48_0000), be(0), be(1, 2), Data(count: 32), be(24, 2), be(0xFFFF, 2), box("avcC", look.config))
    }

    /// AAC, one channel.
    private var speech: Data {
        func part(_ tag: UInt8, _ inside: Data...) -> Data { Data([tag, UInt8(inside.joined.count)]) + inside.joined }
        let decoder = part(4, Data([0x40, 0x15, 0, 0, 0]), be(0), be(0), part(5, Data([0x12, 0x08])))
        let stream = full("esds", 0, part(3, Data(count: 3), decoder, part(6, Data([2]))))
        return box("mp4a", Data(count: 6), be(1, 2), Data(count: 8), be(1, 2), be(16, 2), be(0), be(Side.sound.scale << 16), stream)
    }
}

nonisolated private func be(_ value: Int64, _ size: Int = 4) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0.suffix(size)) } }
nonisolated private func box(_ name: String, _ inside: Data...) -> Data {
    let whole = inside.joined
    return be(Int64(whole.count + 8)) + Data(name.utf8) + whole
}
nonisolated private func full(_ name: String, _ flags: Int64, _ inside: Data...) -> Data { box(name, be(flags), inside.joined) }

nonisolated private extension [Data] {
    var joined: Data { reduce(into: Data()) { $0 += $1 } }
}

/// What a `Reel` has written, to be cut or put together anew.
struct Footage: Sendable {
    let width: Int
    let height: Int
    let config: Data
    let pictures: [Packet]
    let sound: [Packet]
    let skip: Int64
    let ms: Int64
    let both: Bool

    /// `read` gives a piece of the file: from where, and how much of it.
    nonisolated init?(_ size: Int64, _ read: (Int64, Int) throws -> Data) throws {
        var (at, moov): (Int64, Data?) = (0, nil)
        both = try size >= 16 && read(0, 16).number(12) == 513
        while at + 16 <= size {
            let head = try read(at, 16)
            guard head.count == 16 else { return nil }
            let long = head.number(0) == 1
            let length = long ? head.number(8) << 32 | head.number(12) : head.number(0)
            guard length >= 8, length <= size - at else { return nil }
            if head.name(4) == "moov" {
                guard length <= 1 << 26 else { return nil }
                moov = Data(try read(at, Int(length)).dropFirst(8))
            }
            at += length
        }
        guard let moov, let about = moov.inside("mvhd"), about.count >= 20 else { return nil }
        var found: [Reel.Side: (frames: [Packet], table: Data, skip: Int64)] = [:]
        for track in moov.boxes().filter({ $0.name == "trak" }).map(\.inside) {
            guard let media = track.inside("mdia"), let kind = media.inside("hdlr"), let table = media.inside("minf")?.inside("stbl"), let frames = Self.frames(table) else { return nil }
            // The last edit is what is heard; one before it is silence, and the sound begins later by as much.
            let list = track.inside("edts")?.inside("elst") ?? Data()
            let edit = list.count >= 32 ? -list.number(8) * Reel.Side.sound.scale / 1000 : list.count >= 20 ? list.number(12) : 0
            found[kind.name(8) == "vide" ? .picture : .sound] = (frames, table, edit)
        }
        guard let (frames, table, _) = found[.picture], let look = table.inside("stsd"), look.count > 94, let config = Data(look.dropFirst(16 + 78)).inside("avcC") else { return nil }
        (width, height) = (Int(look.number(16 + 22) & 0xFFFF), Int(look.number(16 + 24) & 0xFFFF))
        (self.config, pictures, sound, skip, ms) = (config, frames, found[.sound]?.frames ?? [], found[.sound]?.skip ?? 0, about.number(16))
    }

    private nonisolated static func frames(_ table: Data) -> [Packet]? {
        func list(_ name: String, from: Int = 8) -> [Int64]? {
            guard let inside = table.inside(name), inside.count >= from else { return nil }
            return stride(from: from, to: inside.count - 3, by: 4).map { inside.number($0) }
        }
        guard let runs = list("stts"), let sizes = list("stsz", from: 12), let places = list("stco"), sizes.count == places.count, !sizes.isEmpty else { return nil }
        let keys = list("stss").map(Set.init)
        var (starts, now): ([Int64], Int64) = ([], 0)
        for run in stride(from: 0, to: runs.count - 1, by: 2) {
            guard runs[run] <= sizes.count - starts.count else { return nil }
            for _ in 0..<runs[run] {
                starts.append(now)
                now += runs[run + 1]
            }
        }
        guard starts.count == sizes.count else { return nil }
        return sizes.indices.map { Packet(place: places[$0], size: Int(sizes[$0]), start: starts[$0], key: keys?.contains(Int64($0 + 1)) ?? true) }
    }

    /// The packets between two moments, counted from the first of them, and how much of their beginning is not meant to be heard, or
    /// below zero how late they begin. One more stands before them: a decoder needs it to begin.
    nonisolated func sound(_ part: ClosedRange<Int64>) -> (packets: [Packet], skip: Int64) {
        func tick(_ ms: Int64) -> Int64 { skip + ms * Reel.Side.sound.scale / 1000 }
        let (from, to) = (tick(part.lowerBound), tick(part.upperBound))
        let chosen = sound.filter { $0.start + 2 * Reel.packet > from && $0.start < to }
        guard let first = chosen.first?.start else { return ([], 0) }
        return (chosen.map { Packet(place: $0.place, size: $0.size, start: $0.start - first) }, from - first)
    }
}

nonisolated private extension Data {
    func number(_ at: Int) -> Int64 { dropFirst(at).prefix(4).reduce(0) { $0 << 8 | Int64($1) } }
    func name(_ at: Int) -> String { String(decoding: dropFirst(at).prefix(4), as: UTF8.self) }

    func boxes() -> [(name: String, inside: Data)] {
        var (at, all): (Int, [(String, Data)]) = (0, [])
        while at + 8 <= count {
            let length = Int(number(at))
            guard length >= 8, length <= count - at else { break }
            all.append((name(at + 4), Data(dropFirst(at).prefix(length).dropFirst(8))))
            at += length
        }
        return all
    }

    func inside(_ name: String) -> Data? { boxes().first { $0.name == name }?.inside }
}

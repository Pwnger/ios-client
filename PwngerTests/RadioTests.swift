import Foundation
import Testing

@testable import Pwnger

/// The simulator has no Bluetooth: what can be checked without one.
@Suite struct RadioTests {
    @Test func aCallIsReadAsItWasWritten() {
        let call = Call(name: 0x0102_0304_0506_0708, psm: 0x00C1)
        #expect(call.raw == Data([1, 2, 3, 4, 5, 6, 7, 8, 0, 0xC1]))
        #expect(Call(call.raw) == call && Call(Data(repeating: 7, count: 3) + call.raw.dropFirst(3)) != nil)
        #expect(Call(nil) == nil && Call(Data()) == nil && Call(call.raw + [0]) == nil)
    }

    /// The system's own pairs of streams in place of a radio: what is written into the one comes out of the other.
    @Test func twoCoresTalkOverStreams() async throws {
        _ = lab
        let folder = URL.temporaryDirectory.appending(path: "radio-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let both = try ["one", "other"].map { try Session.create(path: folder.appending(path: $0).path(percentEncoded: false), password: "correct horse battery", words: nil) }
        defer { for s in both { s.lock() } }
        let (there, back) = (Pair(), Pair())
        async let first = Self.meet(both[0], back, there, first: true)
        async let second = Self.meet(both[1], there, back, first: false)
        let (one, other) = await (first, second)
        #expect(one != nil && other != nil)
        // Nobody at the other end: it ends by itself.
        let (empty, lost) = (Pair(), Pair())
        empty.to.open()
        empty.to.close()
        let none = await Self.meet(both[0], empty, lost, first: true)
        #expect(none == nil)
    }

    private final class Pair: @unchecked Sendable {
        let from: InputStream
        let to: OutputStream

        init() {
            var (from, to): (InputStream?, OutputStream?) = (nil, nil)
            Stream.getBoundStreams(withBufferSize: 1000, inputStream: &from, outputStream: &to)
            (self.from, self.to) = (from!, to!)
        }
    }

    private static func meet(_ s: Session, _ from: Pair, _ to: Pair, first: Bool) async -> Exchanged? {
        await withCheckedContinuation { done in Thread.detachNewThread { done.resume(returning: Radio.meet(s, from.from, to.to, first: first)) } }
    }
}

import Foundation
import Synchronization
import Testing

@testable import Pwnger

private let password = "correct horse battery"

/// A film of so many milliseconds. Nobody could play it, but it is put together like a real one: ten pictures a second and the sound.
@discardableResult
private func film(_ ms: Int64, height: Int = Round.side, both: Bool = false, weight: Int = 50, _ write: @escaping (Int64, Data) throws -> Void) throws -> Int64 {
    let reel = Reel(write)
    (reel.skip, reel.both) = (2112, both)
    reel.shape(width: Round.side, height: height, config: Data([1, 2, 3]))
    for i in 0..<(ms / 100) { try reel.add(Data(repeating: UInt8(i % 251), count: weight), at: i * 9000, key: i % 10 == 0, to: .picture) }
    for i in 0..<(ms * 44_100 / 1000 / Reel.packet + 2) { try reel.add(Data(repeating: 9, count: 20), at: i * Reel.packet, to: .sound) }
    return try reel.close() ?? 0
}

/// A camera of the tests.
@MainActor
private final class Cameras: Filming {
    let (ms, both): (Int64, Bool)
    private var over = false

    init(_ ms: Int64, both: Bool = false) { (self.ms, self.both) = (ms, both) }

    func run(_ write: @escaping @Sendable (Int64, Data) throws -> Void, _ step: @escaping @MainActor (Int64) -> Void) async -> Filmed? {
        step(ms)
        while !over { try? await Task.sleep(for: .milliseconds(5)) }
        guard let ms = try? film(ms, height: Round.tall, both: both, write) else { return nil }
        return Filmed(ms: ms, both: both, whole: true)
    }

    func stop() { over = true }
}

/// A set by the letter of §9.9 of the specification, written without the core. All its stickers show the same picture, a strict file
/// that was made for a letter.
private func pack(_ name: String, _ stickers: [(word: String, emoji: [String])], of picture: Data) -> Data {
    func text(_ t: String) -> Data { Data([UInt8(t.utf8.count)]) + Data(t.utf8) }
    var all = Data("pwngerStick\u{1}".utf8) + [UInt8(stickers.count)] + text(name)
    for (word, emoji) in stickers { all += [UInt8(picture.count >> 16)] + text(word) + [UInt8(emoji.count)] + emoji.map(text).joined() }
    all += Data(count: 8192 - all.count)
    for _ in stickers { all += picture }
    return all
}

/// One network for all the tests of this process: where it lies is known to all of it, and the suites run at the same time.
let lab: URL = {
    let lab = URL.temporaryDirectory.appending(path: "pwnger-lab-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
    try! FileManager.default.createDirectory(at: lab, withIntermediateDirectories: true)
    setenv("MSGR_LAB", lab.path(percentEncoded: false), 1)
    return lab
}()

/// Two people in one process: the one in front of the program and a friend, over the network of the tests.
@MainActor
private final class Two {
    let folder = URL.temporaryDirectory.appending(path: "pwnger-\(UUID().uuidString)", directoryHint: .isDirectory)
    let core: Core
    let friend: Session
    /// The chat of the friend with us, and ours with the friend.
    private(set) var (us, them): (Int64, Int64) = (0, 0)

    init() throws {
        _ = lab
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        core = Core(folder: folder.appending(path: "ours", directoryHint: .isDirectory))
        core.settings.askAfter = -1
        friend = try Session.create(path: folder.appending(path: "friend").path(percentEncoded: false), password: password, words: nil)
    }

    isolated deinit {
        core.lock()
        friend.lock()
    }

    /// Both have the program open and know each other.
    static func met() async throws -> Two {
        let two = try Two()
        #expect(await two.core.create(password, words: nil) == nil)
        let invitation = try two.friend.invite(name: "Me")
        two.us = invitation.contact
        two.them = try #require(await two.core.ask { try $0.join(link: invitation.link, name: "Alice", seen: false) })
        try await until("the contact is confirmed") { two.talk?.ready == true ? true : nil }
        return two
    }

    /// How many times the hidden chats have been hidden by now.
    var veils: UInt64 { core.session?.veils() ?? 0 }
    var talk: Talk? { core.talks?.first { $0.id == them } }
    func ours() async -> [Letter] { await core.ask { [them] in try $0.messages(chat: them, limit: 50) } ?? [] }
    func theirs() throws -> [Letter] { try friend.messages(chat: us, limit: 50) }
}

/// Waits for what comes over the network.
@MainActor @discardableResult
private func until<T>(_ what: Comment, _ ready: @MainActor () async throws -> T?) async throws -> T {
    for _ in 0..<300 {
        if let got = try await ready() { return got }
        try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record(what)
    throw CancellationError()
}

private func words(_ text: String) -> Words { Words(text: text, marks: []) }

@Suite(.serialized) @MainActor
struct CoreTests {
    @Test func lettersGoBothWays() async throws {
        let two = try await Two.met()
        #expect(await two.core.send(two.them, to: nil, words("Hello")))
        let came = try await until("our letter has come") { try two.theirs().first { $0.content.gist == "Hello" } }
        try await until("it is delivered") { await two.ours().first { $0.fate == .delivered } }
        try await until("the list shows it") { two.talk?.last?.summary == "\(said("you")): Hello" ? true : nil }

        try two.friend.react(chat: two.us, seq: came.seq, emoji: "👍")
        try two.friend.sendText(chat: two.us, to: came.seq, words: words("And to you"))
        let answer = try await until("the answer has come") { await two.ours().first { !$0.outgoing } }
        #expect(answer.quote?.content.gist == "Hello")
        try await until("the badge is there") { two.talk?.unread == 1 ? true : nil }
        try await until("the reaction is there") { await two.ours().first { $0.outgoing }?.reactions.first { $0.emoji == "👍" && !$0.mine } }

        two.core.visit(two.them)
        two.core.tell { [them = two.them] in try $0.markRead(chat: them, seen: answer.seq, newest: answer.seq, shown: [answer.seq]) }
        try await until("the badge is gone") { two.talk?.unread == 0 ? true : nil }
    }

    @Test func nothingIsShownFromTheBlocked() async throws {
        let two = try await Two.met()
        two.core.tell { [them = two.them] in try $0.block(contact: them, on: true) }
        try await until("the list shows it") { two.talk?.blocked == true ? true : nil }
        #expect(two.talk?.ready == false && two.talk?.standing.contains(said("person_blocked")) == true)
        try two.friend.sendText(chat: two.us, to: nil, words: words("Where are you?"))
        try await until("it is taken from them") { try two.theirs().last { $0.outgoing && $0.fate == .delivered } }
        two.core.tell { [them = two.them] in try $0.block(contact: them, on: false) }
        try await until("one can write again") { two.talk?.ready == true ? true : nil }
        try two.friend.sendText(chat: two.us, to: nil, words: words("Hello again"))
        try await until("it has come") { await two.ours().first { $0.content.gist == "Hello again" } }
        #expect(await two.ours().contains { $0.content.gist == "Where are you?" } == false)
    }

    @Test func aChannelCountsAndNamesNobody() async throws {
        let two = try await Two.met()
        let ours = try #require(await two.core.ask { try $0.createChannel(name: "News") })
        #expect(await two.core.send(ours, to: nil, words("Water at six")))
        let link = try #require(await two.core.ask { try $0.channels().first?.link } ?? nil)
        let theirs = try two.friend.follow(link: link)
        let post = try await until("the post has come") { try two.friend.messages(chat: theirs, limit: 1).last }
        func mine() async -> Letter? { await two.core.ask { try $0.messages(chat: ours, limit: 1).last } ?? nil }
        func feed() -> Talk? { two.core.talks?.first { $0.id == ours } }
        let fresh = try await until("the channel is in the list") { feed() == nil ? nil : await mine() }
        #expect(fresh.views == 0 && !post.open && feed()?.reacts(to: fresh) == false && feed()?.answers == false && feed()?.ready == true)
        try two.friend.markRead(chat: theirs, seen: post.seq, newest: post.seq, shown: [post.seq])
        try await until("somebody has seen it") { await mine()?.views == 1 ? true : nil }
        #expect(await two.core.ask { try $0.setChannelReactions(channel: ours, on: true) } != nil)
        try await until("the reader may react") { try two.friend.messages(chat: theirs, limit: 1).last?.open == true ? true : nil }
        try two.friend.react(chat: theirs, seq: post.seq, emoji: "🔥")
        let warm = try await until("the reaction is a number") { await mine().flatMap { $0.reactions.isEmpty ? nil : $0 } }
        #expect(warm.reactions.map(\.emoji) == ["🔥"] && warm.reactions.allSatisfy { $0.count == 1 && !$0.mine } && feed()?.reacts(to: warm) == true)
    }

    /// What one person has shared and left does not go with what the next one shares.
    @Test func whatWasSharedBeforeTheScreenWasLeftStaysBehind() async throws {
        let two = try await Two.met()
        func give(_ name: String) throws -> URL {
            let inbox = two.folder.appending(path: "\(name)-Inbox", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let file = inbox.appending(path: name)
            try Data([1]).write(to: file)
            two.core.offer(file)
            return try #require(two.core.offered.last)
        }
        func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }
        let (first, second) = (try give("one.txt"), try give("two.txt"))
        #expect(two.core.offered == [first, second] && two.core.pages.last == .share)
        two.core.leave()
        two.core.comeBack()
        #expect(two.core.offered == [first, second], "the person has only looked away")
        two.core.leave()
        let third = try give("three.txt")
        two.core.comeBack()
        #expect(two.core.offered == [third] && !exists(first) && !exists(second) && exists(third))
        // Behind the password nothing of it waits, but what has come meanwhile does.
        two.core.settings.askAfter = 0
        two.core.leave()
        #expect(two.core.hidden && two.core.offered.isEmpty && !two.core.pages.contains(.share) && !exists(third))
        let fourth = try give("four.txt")
        two.core.comeBack()
        #expect(two.core.offered == [fourth] && two.core.pages.last == .share)
    }

    @Test func aFilmFromElsewhereGoesWithItsChat() async throws {
        let two = try await Two.met()
        // Each in a folder of its own, as `adopt` puts them.
        let files = try ["one", "two"].map { name in
            let folder = two.folder.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "photo.jpg")
            try Data([1]).write(to: file)
            return file
        }
        func there() -> Int { files.count { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } }
        two.core.visit(two.them)
        two.core.handed = files.map { Handed(chat: two.them, what: .photo($0)) }
        // Another page over the chat leaves them waiting, the way back to the list takes them away.
        two.core.go(.settings)
        #expect(two.core.handed.count == 2 && there() == 2)
        two.core.pages = []
        #expect(two.core.handed.isEmpty && there() == 0)
        let chat = two.them
        let still = await two.core.ask { try $0.messages(chat: chat, limit: 1).count }
        #expect(still != nil)
    }

    @Test func whatIsTypedOutlivesTheLock() async throws {
        let two = try await Two.met()
        two.core.keepDraft(two.them, words("Not finis"))
        #expect(await two.core.draft(two.them)?.text == "Not finis")
        two.core.lock()
        #expect(two.core.session == nil && two.core.talks == nil && two.core.exists)
        #expect(await two.core.unlock("wrong") != nil)
        // The lock waits in line with the writing, and the next opening may come before it is done.
        try await until("it opens") { await two.core.unlock(password) == nil ? true : nil }
        #expect(await two.core.draft(two.them)?.text == "Not finis")
        #expect(await two.core.send(two.them, to: nil, words("Finished")))
        #expect(await two.core.draft(two.them)?.text == "")
    }

    @Test func whatHasGoneIsNoDraft() async throws {
        let two = try await Two.met()
        // Typed after the press: a page that is opened anew before the letter has gone shows only that.
        let first = Task { await two.core.send(two.them, to: nil, words("One")) }
        while !two.core.isSending(two.them) { await Task.yield() }
        two.core.keepDraft(two.them, words("One, two"))
        #expect(await two.core.draft(two.them)?.text == ", two")
        #expect(await first.value)
        // The same if the database is locked before that.
        let second = Task { await two.core.send(two.them, to: nil, words(", two")) }
        while !two.core.isSending(two.them) { await Task.yield() }
        two.core.keepDraft(two.them, words(", two, three"))
        two.core.lock()
        _ = await second.value
        try await until("it opens") { await two.core.unlock(password) == nil ? true : nil }
        #expect(await two.core.draft(two.them)?.text == ", three")
    }

    @Test func leavingHidesWhatIsHidden() async throws {
        let two = try await Two.met()
        #expect(await two.core.hide(two.them, "swordfish"))
        try await until("the chat is hidden") { two.core.talks?.isEmpty == true ? true : nil }
        #expect(await two.core.reveal("other", veils: two.veils) == false)
        #expect(await two.core.reveal("swordfish", veils: two.veils))
        try await until("the chat is back") { two.talk }
        two.core.visit(two.them)

        two.core.leave()
        #expect(two.core.covered && two.core.pages.isEmpty)
        #expect(two.core.talks?.isEmpty == true)
        #expect(await two.core.reveal("swordfish", veils: two.veils) == false)
        two.core.comeBack()
        #expect(!two.core.covered && !two.core.hidden)
    }

    @Test func asksForThePasswordAfterLeaving() async throws {
        let two = try await Two.met()
        two.core.settings.askAfter = 0
        defer { two.core.settings.askAfter = -1 }
        two.core.leave()
        two.core.comeBack()
        #expect(two.core.hidden && two.core.session != nil)
        #expect(await two.core.uncover("wrong") != nil)
        #expect(two.core.hidden)
        #expect(await two.core.uncover(password) == nil)
        #expect(!two.core.hidden)
    }

    /// The program is left while the password is still being checked.
    @Test func leavingIsStrongerThanAnEarlierPassword() async throws {
        let two = try await Two.met()
        two.core.settings.askAfter = 0
        defer { two.core.settings.askAfter = -1 }
        two.core.leave()
        two.core.comeBack()
        let late = Task { await two.core.uncover(password) }
        await Task.yield()
        two.core.leave()
        #expect(await late.value == nil)
        two.core.comeBack()
        #expect(two.core.hidden && two.core.closed)
    }

    /// The program is left while the database is still being opened, and it is open by the time the person is back.
    @Test func leavingIsStrongerThanALoginThatHasBegun() async throws {
        let two = try await Two.met()
        two.core.settings.askAfter = 0
        defer { two.core.settings.askAfter = -1 }
        two.core.lock()
        async let late = two.core.unlock(password)
        while !two.core.entering { await Task.yield() }
        two.core.leave()
        two.core.comeBack()
        #expect(await late == nil)
        #expect(two.core.session != nil && two.core.hidden)
    }

    /// What was said before the screen was left is not told to whoever comes back.
    @Test func aNoticeDoesNotOutliveTheScreen() throws {
        let two = try Two()
        two.core.say("hidden")
        #expect(two.core.notice == "hidden")
        two.core.leave()
        #expect(two.core.notice == nil)
        two.core.say("hidden")
        two.core.comeBack()
        #expect(two.core.notice == nil)
    }

    /// Nothing is seen while the screen is being recorded, and the core does not take the chat for an open one.
    @Test func aRecordedScreenIsClosed() throws {
        let two = try Two()
        #expect(!two.core.closed)
        two.core.captured = true
        #expect(two.core.closed && two.core.taken)
        two.core.settings.noShots = false
        defer { two.core.settings.noShots = true }
        #expect(!two.core.closed)
    }

    @Test func aOneTimePhotoIsSeenOnceAndOnlyOnItsPage() async throws {
        let two = try await Two.met()
        // The smallest picture there is: one white point.
        let point = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg=="))
        for _ in 0..<2 { try two.friend.sendPhoto(chat: two.us, to: nil, file: point, once: true) }
        let both = try await until("the photos have come") { () -> [Letter]? in
            let all = await two.ours().filter { if case .photo(_, _, _, true) = $0.content { $0.once } else { false } }
            return all.count == 2 ? all : nil
        }
        let (one, other) = (Page.once(two.them, seq: both[0].seq), Page.once(two.them, seq: both[1].seq))
        two.core.visit(two.them)
        #expect(await two.core.view(one) == nil, "it is not opened without its page")
        two.core.go(one)
        let blob = try #require(await two.core.view(one))
        #expect(await two.core.ask { try $0.photo(blob: blob).width } == 1)
        // Another page over it, and it is gone for good.
        two.core.go(.about(two.them))
        #expect(two.core.pages == [.chat(two.them), .about(two.them)])
        try await until("its file is erased") { await two.core.ask { (try? $0.photo(blob: blob)) == nil } == true ? true : nil }
        two.core.go(one)
        #expect(await two.core.view(one) == nil, "there is no second time")
        two.core.leave(one)
        // The program is left: the page does not wait for the person.
        two.core.go(other)
        let last = try #require(await two.core.view(other))
        two.core.leave()
        two.core.comeBack()
        #expect(!two.core.pages.contains(other))
        try await until("the other one is spent") { await two.ours().first { $0.seq == both[1].seq }?.spent == true ? true : nil }
        try await until("its file is erased") { await two.core.ask { (try? $0.photo(blob: last)) == nil } == true ? true : nil }
    }

    @Test func aSketchTurnsWithWhatIsDrawnOnIt() {
        let sketch = Sketch(CGSize(width: 4000, height: 1000))
        #expect(!sketch.touched && sketch.sent == CGSize(width: 2048, height: 512))
        sketch.pull(left: true, top: true, by: CGSize(width: 0.5, height: 0.2))
        sketch.lines = [.init(color: 0xFF0000, width: 0.01, points: [CGPoint(x: 1, y: 0)])]
        sketch.turn()
        #expect(sketch.size == CGSize(width: 1000, height: 4000))
        // The right upper corner has become the right lower one.
        #expect(sketch.lines[0].points == [CGPoint(x: 1, y: 1)])
        #expect(abs(sketch.crop.minX) < 1e-9 && abs(sketch.crop.minY - 0.5) < 1e-9 && abs(sketch.crop.width - 0.8) < 1e-9)
        for _ in 0..<3 { sketch.turn() }
        #expect(abs(sketch.crop.minX - 0.5) < 1e-9 && abs(sketch.crop.minY - 0.2) < 1e-9)
        // Neither past the edge nor to nothing.
        sketch.shift(by: CGSize(width: 9, height: -9))
        #expect(abs(sketch.crop.maxX - 1) < 1e-9 && sketch.crop.minY == 0)
        sketch.pull(left: false, top: false, by: CGSize(width: -9, height: -9))
        #expect(sketch.crop.width > 0.09 && sketch.crop.height > 0.09)
        sketch.uncrop()
        #expect(sketch.crop == Sketch.whole)
    }

    @Test func theSameLetterMayBeWrittenInTwoWays() {
        #expect("\u{e9}" == "e\u{301}" && !same("\u{e9}", "e\u{301}"))
        #expect(problem("caf\u{e9}-long", "cafe\u{301}-long") == "password_differs")
    }

    /// The last of three drafts reads like the first one.
    @Test func theLastDraftStays() async throws {
        let two = try await Two.met()
        for text in ["A", "B", "A"] { two.core.keepDraft(two.them, words(text)) }
        two.core.leave()
        two.core.comeBack()
        two.core.keepDraft(two.them, words("B"))
        two.core.leave()
        two.core.keepDraft(two.them, words("A"))
        two.core.lock()
        try await until("it opens") { await two.core.unlock(password) == nil ? true : nil }
        #expect(await two.core.draft(two.them)?.text == "A")
    }

    @Test func thePasswordOfDuressErasesEverything() async throws {
        let two = try await Two.met()
        #expect(await two.core.ask(password) { try $0.setDuress(password: $1, duress: "under duress") } == .done)
        two.core.settings.askAfter = 0
        defer { two.core.settings.askAfter = -1 }
        two.core.leave()
        two.core.comeBack()
        #expect(await two.core.uncover("under duress") == nil)
        #expect(!two.core.hidden)
        try await until("there is a new database") { two.core.talks }
        #expect(two.core.talks?.isEmpty == true)
    }

    @Test func aChatIsErasedWithItsPages() async throws {
        let two = try await Two.met()
        two.core.go(.about(two.them))
        two.core.go(.about(two.them))
        #expect(two.core.pages.count == 1)
        two.core.erase(try #require(two.talk))
        try await until("it is gone") { two.core.talks?.isEmpty == true ? true : nil }
        #expect(two.core.pages.isEmpty)
    }

    @Test func nothingIsLeftOfAnAccount() async throws {
        let two = try await Two.met()
        await two.core.destroy()
        #expect(two.core.session == nil && !two.core.exists)
        #expect(await two.core.create(password, words: nil) == nil)
        try await until("it is empty") { two.core.talks?.isEmpty == true ? true : nil }
    }

    @Test func theNewPersonIsToldToTheCore() async throws {
        let two = try Two()
        two.core.me.name = "Robin"
        two.core.me.about = "On the road"
        #expect(await two.core.create(password, words: nil) == nil)
        let words = try #require(two.core.fresh)
        #expect(words.split(separator: " ").count >= 12)
        #expect(two.core.me.name.isEmpty)
        let card = try #require(await two.core.ask { try $0.card() })
        #expect(card.name == "Robin" && card.about == "On the road")
    }

    /// A microphone that says this and then waits to be stopped, or is taken away by a call.
    private func microphone(_ ms: Int64, call: Bool = false) -> @Sendable () async -> Hearing? {
        {
            let (pieces, into) = AsyncStream<Data>.makeStream()
            let step = 100 * Sound.second / 1000
            for at in 0..<ms / 100 {
                into.yield(Data((0..<step / 2).flatMap { i in withUnsafeBytes(of: Int16(6000 * sin(Double(Int(at) * step / 2 + i) * 0.17)).littleEndian, Array.init) }))
            }
            if call { into.finish() }
            return Hearing(pieces: pieces) { into.finish() }
        }
    }

    @Test func aVoiceGoesWhenTheFingerIsLifted() async throws {
        let two = try await Two.met()
        let studio = two.core.studio
        studio.listen = microphone(3000)
        #expect(!studio.record(two.them), "nobody knows yet whether another one waits there")
        await studio.look(two.them)
        #expect(studio.record(two.them))
        #expect(!studio.record(two.them), "there is one microphone")
        try await until("it is heard") { studio.take?.ms == 3000 ? true : nil }
        #expect(studio.take?.levels.allSatisfy { $0 > 0.3 && $0 < 0.5 } == true)
        #expect(await studio.end(.send))
        #expect(studio.take == nil && studio.reviews.isEmpty)
        let came = try await until("the voice has come") { try two.theirs().last { if case .voice(_, _, true) = $0.content { true } else { false } } }
        guard case .voice(let blob, let ms, _) = came.content else { return }
        #expect(abs(ms - 3000) < 100)
        #expect(abs(Sound.ms(try two.friend.voice(blob: blob)) - 3000) < 100)
    }

    @Test func whatWaitsIsNotLostWhenItCannotBeRead() async throws {
        let two = try await Two.met()
        let studio = two.core.studio
        await studio.look(two.them)
        let reads = studio.unsent
        studio.unsent = { _, _ in throw Trouble.Said(message: "The disk does not answer") }
        studio.listen = microphone(2000, call: true)
        #expect(studio.record(two.them))
        studio.mark(try #require(studio.take), once: true)
        try await until("the recording has ended") { studio.take == nil ? true : nil }
        #expect(!studio.knows(two.them) && studio.reviews[two.them] == nil)
        #expect(!studio.record(two.them), "a new one would take the place of the one that waits")
        // Nor has the disk taken the mark.
        studio.unsent = {
            var now = try reads($0, $1)
            now.once = false
            return now
        }
        await studio.learn(two.them)
        #expect(studio.knows(two.them) && studio.reviews[two.them]?.once == true)

        // The other way round: taken back in the last moment, and the disk still has it.
        await studio.discard(two.them)
        studio.unsent = {
            var now = try reads($0, $1)
            now.once = true
            return now
        }
        #expect(studio.record(two.them))
        let take = try #require(studio.take)
        studio.mark(take, once: true)
        studio.mark(take, once: false)
        let review = try await until("it waits") { studio.take == nil ? studio.reviews[two.them] : nil }
        #expect(!review.once)
        await studio.discard(two.them)
        // The same when it cannot be read at first.
        let still = studio.unsent
        studio.unsent = { _, _ in throw Trouble.Said(message: "The disk does not answer") }
        #expect(studio.record(two.them))
        let other = try #require(studio.take)
        studio.mark(other, once: true)
        studio.mark(other, once: false)
        try await until("this one has ended") { studio.take == nil ? true : nil }
        #expect(studio.reviews[two.them] == nil)
        studio.unsent = still
        await studio.learn(two.them)
        let last = try #require(studio.reviews[two.them])
        #expect(!last.once)

        // Thrown away while an earlier reading still has it: it does not come back, and nobody can send it meanwhile.
        let old = try reads(try #require(two.core.session), two.them)
        studio.unsent = { _, _ in old }
        let held = Mutex(true)
        let writing = Task { await two.core.inLine { _ in while held.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.01) } } }
        let thrown = Task { await studio.discard(two.them) }
        try await until("it is being thrown away") { last.busy ? true : nil }
        #expect(await !studio.send(two.them, to: nil))
        held.withLock { $0 = false }
        _ = await writing.value
        await thrown.value
        #expect(studio.reviews[two.them] == nil && studio.knows(two.them))
    }

    @Test func aVoiceWaitsInTheChat() async throws {
        let two = try await Two.met()
        let studio = two.core.studio
        await studio.look(two.them)
        // A call takes the microphone away.
        studio.listen = microphone(2000, call: true)
        #expect(studio.record(two.them))
        studio.mark(try #require(studio.take), once: true)
        let review = try await until("it waits") { studio.take == nil ? studio.reviews[two.them] : nil }
        #expect(review.once)
        await review.load(two.core)
        #expect(abs(review.ms - 2000) < 100 && review.bars.contains { $0 > 0.2 })
        #expect(!studio.record(two.them), "a new one would take its place")

        // At least half a second stays, whichever end is pulled.
        review.begin(at: 0.9)
        #expect(review.span.upperBound - review.span.lowerBound >= Take.shortest - 1)
        review.begin(at: 0.25)
        review.finish(at: 0.1)
        #expect(review.span.upperBound - review.span.lowerBound >= Take.shortest - 1)
        review.finish(at: 0.75)
        studio.mark(two.them, once: false)
        #expect(await studio.send(two.them, to: nil))
        #expect(studio.reviews[two.them] == nil)
        let came = try await until("the voice has come") { try two.theirs().last { if case .voice(_, _, true) = $0.content { true } else { false } } }
        guard case .voice(_, let ms, _) = came.content else { return }
        #expect(abs(ms - 1000) < 100)
        #expect(!came.once)

        // A touch is no recording, and what is thrown away does not come back.
        studio.listen = microphone(200)
        #expect(studio.record(two.them))
        try await until("it is heard") { studio.take?.ms == 200 ? true : nil }
        #expect(await !studio.end(.send))
        #expect(studio.reviews[two.them] == nil)
        // The screen is left in the middle.
        studio.listen = microphone(1000)
        #expect(studio.record(two.them))
        try await until("it is heard") { studio.take?.ms == 1000 ? true : nil }
        two.core.leave()
        try await until("it waits") { studio.take == nil ? studio.reviews[two.them] : nil }
        two.core.comeBack()
        await studio.discard(two.them)
        #expect(studio.reviews[two.them] == nil)
    }

    @Test func aFileGoesAsItIs() async throws {
        let two = try await Two.met()
        let studio = two.core.studio
        let file = two.folder.appending(path: "Report.bin")
        let raw = Data((0..<2_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) })
        try raw.write(to: file)
        studio.send(Gift(name: "Report.bin", size: Int64(raw.count)) { try $0(file) }, two.them, to: nil)
        studio.send(Gift(name: "Lost.bin", size: 1) { _ in throw Unread() }, two.them, to: nil)
        // What calls itself a set of stickers and is none goes in no form.
        await studio.send(Gift(name: "Cat.PwngerStick", size: Int64(raw.count)) { try $0(file) }, two.them, to: nil)?.value
        #expect(two.core.notice != nil && two.core.notice != said("file_failed"))
        // What another program has given lies open in a folder of ours: given up before its turn, it goes too.
        let inbox = two.folder.appending(path: "Inbox-1")
        func given(_ name: String) throws -> URL {
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            try raw.write(to: inbox.appending(path: name))
            return try Core.adopt(inbox.appending(path: name))
        }
        func there(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }
        let unwanted = try given("Unwanted.bin")
        #expect(there(unwanted) && unwanted.lastPathComponent == "Unwanted.bin" && !there(inbox.appending(path: "Unwanted.bin")))
        var gift = Gift(name: "Unwanted.bin", size: Int64(raw.count)) { try $0(unwanted) }
        gift.done = { Core.takeBack(unwanted) }
        // Even behind one that a cloud does not give.
        let cloud = DispatchSemaphore(value: 0)
        studio.send(Gift(name: "Cloud.bin", size: 1) { _ in
            cloud.wait()
            throw Unread()
        }, two.them, to: nil)
        studio.send(gift, two.them, to: nil)
        studio.makings.last?.cancel()
        #expect(!studio.makings.isEmpty && !there(unwanted))
        cloud.signal()
        try await until("all is done") { studio.makings.isEmpty ? true : nil }
        #expect(two.core.notice == said("file_failed"))
        let ours = await two.ours().filter { $0.content.file != nil }
        #expect(ours.map(\.content.gist) == ["Report.bin"])
        let (blob, _) = try #require(ours.first?.content.file)

        // What is saved is the same file, and our open copy does not stay.
        let lent = try #require(await two.core.lend(blob, as: "Report.bin"))
        #expect(try Data(contentsOf: lent) == raw)
        Core.takeBack(lent)
        #expect(!there(lent))

        // Locked, all of them go, but not what comes for the next session.
        let old = try given("old.bin")
        two.core.offered = [old]
        two.core.pages = [.share]
        two.core.lock()
        #expect(two.core.offered.isEmpty && !there(old))
        let new = try given("new.bin")
        two.core.offered = [new]
        try await until("it opens") { await two.core.unlock(password) == nil ? true : nil }
        #expect(there(new))
        // Turned down, it does not stay either.
        two.core.pages = [.share, .settings]
        #expect(there(new))
        two.core.pages = []
        #expect(two.core.offered.isEmpty && !there(new))

        // Of several that come together all are taken, or none.
        func sent(_ name: String) throws -> URL {
            let box = two.folder.appending(path: "Inbox")
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            try raw.write(to: box.appending(path: name))
            return box.appending(path: name)
        }
        two.core.offer(unwanted)
        #expect(two.core.pages.isEmpty)
        two.core.offer(try sent("one.bin"))
        let one = try #require(two.core.offered.first)
        #expect(two.core.pages == [.share] && there(one))
        two.core.offer(two.folder.appending(path: "Inbox/nothing.bin"))
        let late = try sent("two.bin")
        two.core.offer(late)
        #expect(two.core.pages.isEmpty && two.core.offered.isEmpty && !there(one) && !there(late))
    }

    @Test func aVoiceIsAnOrdinaryFile() {
        let raw = Data((0..<Sound.second).map { UInt8(truncatingIfNeeded: $0) })
        let file = Sound.wav(raw)
        #expect(file.count == 44 + raw.count && file.prefix(4) == Data("RIFF".utf8) && file.dropFirst(44) == raw)
        #expect(file.dropFirst(24).prefix(4) == Data([0x80, 0x3E, 0, 0]))
        #expect(Sound.part(raw, 250...500).count == Sound.second / 4)
        #expect(Sound.part(raw, 900...2000).count == Sound.second / 10)
        #expect(Sound.waves(Data()).allSatisfy { $0 == 0 })
        #expect(Sound.loudness(Data([0, 0x80])) == 1)
    }

    @Test func aListIsWrittenAndTicked() async throws {
        let two = try await Two.met()
        #expect(await two.core.listDraft(two.them) == Listed(title: "", points: []))
        var paper = Sheaf(nil, most: 3)
        paper.title = " Trip "
        paper.write(0, "Tickets")
        paper.write(1, " ")
        #expect(paper.lines.map(\.id) == [0, 1], "an empty line is enough")
        paper.write(1, "Water")
        paper.write(2, "Map")
        #expect(paper.lines.count == 3 && paper.after(-1) == 0 && paper.after(0) == 1 && paper.after(2) == 2)
        paper.remove(1)
        #expect(paper.list == Listed(title: "Trip", points: ["Tickets", "Map"]) && paper.lines.last?.words == "")

        // What is not sent waits, even if the program is locked in the middle of a word.
        two.core.keepList(two.them, paper.list)
        two.core.lock()
        #expect(await two.core.unlock(password) == nil)
        #expect(await two.core.listDraft(two.them) == paper.list)

        #expect(await two.core.send(two.them, to: nil, paper.list))
        #expect(await two.core.listDraft(two.them)?.kept == nil)
        let came = try await until("the list has come") { try two.theirs().last { if case .checklist = $0.content { true } else { false } } }
        #expect(came.content == .checklist(list: paper.list))
        let ours = try await until("it is ours") { await two.ours().last { if case .checklist = $0.content { true } else { false } } }
        two.core.tick(two.them, ours, 1)
        let ticked = try await until("it is ticked there") { try two.theirs().last { !$0.ticks.isEmpty } }
        #expect(ticked.ticked(1).map(\.mine) == [false] && ticked.ticked(0).isEmpty)
        #expect(paper.list.lines == "Trip\n• Tickets\n• Map")
    }

    @Test func theFaceOpensUntilItMustNot() async throws {
        let two = try await Two.met()
        let core = two.core
        // A keychain that knows its owner.
        let kept = Mutex<[String: String]>([:])
        core.latch = Latch(
            has: { name in kept.withLock { $0[name] != nil } }, keep: { name, password in kept.withLock { $0[name] = password } ; return .kept },
            read: { name in kept.withLock { $0[name] }.map(Latch.Found.password) ?? .lost }, forget: { name in kept.withLock { $0[name] = nil } })
        #expect(!core.latched)
        #expect(await core.fasten(password) == .kept && core.latched)

        // Over the open database it only lifts the curtain.
        core.settings.askAfter = 0
        defer { core.settings.askAfter = -1 }
        core.leave()
        core.comeBack()
        #expect(core.hidden)
        #expect(await core.unlatch() == nil && !core.hidden)
        core.lock()
        #expect(core.byHand && core.latched)
        #expect(await core.unlatch() == nil && core.session != nil)

        // Forbidden in the settings of the phone: it is said, and it may be allowed again.
        core.lock()
        let keychain = core.latch
        core.latch.read = { _ in .tired }
        #expect(await core.unlatch() == said("latch_tired", knownBy ?? "Face ID") && core.latched && core.session == nil)
        core.latch.read = { _ in .barred }
        #expect(await core.unlatch() == said("latch_none", knownBy ?? "Face ID") && core.latched && core.session == nil)
        core.latch = keychain
        #expect(await core.unlatch() == nil && core.session != nil)

        // Another face was added to the phone: the keychain has dropped the password.
        core.lock()
        kept.withLock { $0 = [:] }
        #expect(await core.unlatch() == said("latch_lost") && !core.latched && core.session == nil)

        // The password of duress takes the real one away with the messages.
        #expect(await core.unlock(password) == nil)
        #expect(await core.ask(password) { try $0.setDuress(password: $1, duress: "another long password") } == .done)
        #expect(await core.fasten(password) == .kept)
        core.lock()
        #expect(await core.unlock("another long password") == nil)
        #expect(kept.withLock { $0.isEmpty })
        #expect(core.latched, "the page that is going away still shows it")
        try await until("it is seen") { core.latched ? nil : true }

        // Logged out before the answer: what was done is known all the same, and what lies behind the face goes.
        func late(_ typed: String, leaves: Bool = false, _ work: @escaping @Sendable (Session, String) throws -> Void) async -> Core.Answer {
            let held = Mutex(true)
            let begun = Mutex(false)
            async let answer = core.ask(typed) { s, now in
                begun.withLock { $0 = true }
                while held.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.01) }
                try work(s, now)
            }
            _ = try? await until("it has begun") { begun.withLock { $0 } ? true : nil }
            #expect(core.checking == 1)
            if leaves {
                core.leave()
                core.comeBack()
                #expect(await core.unlatch() == nil && core.hidden, "what lies behind the face may be going")
                core.leave()
            } else {
                core.lock()
            }
            held.withLock { $0 = false }
            return await answer
        }
        // Under the curtain nobody would see it: it waits until that is lifted.
        core.settings.askAfter = 0
        core.leave()
        core.comeBack()
        #expect(core.hidden && !core.covered)
        let login = core.logins
        let word = Task { await core.sayOnReturn("It is done", since: login, aloud: true) }
        let secret = Task { await core.sayOnReturn("It is set", since: login, aloud: false) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(core.notice != "It is done")
        core.lock()
        await secret.value
        #expect(core.notice != "It is set", "the entrance tells it to anybody")
        await word.value
        #expect(core.notice == "It is done")
        #expect(await core.unlock("another long password") == nil)
        let last = "the last long password"
        #expect(await late("another long password") { try $0.changePassword(old: $1, new: last) } == .late)
        #expect(await core.unlock(last) == nil)
        #expect(await late("a wrong long password") { try $0.changePassword(old: $1, new: "one more password") } == .over)
        #expect(await core.unlock(last) == nil)
        #expect(await core.ask(last) { try $0.setDuress(password: $1, duress: "under duress again") } == .done)
        #expect(await core.fasten(last) == .kept)
        #expect(await late("under duress again") { try $0.checkPassword(password: $1) } == .over)
        #expect(!core.latched && kept.withLock { $0.isEmpty })

        // Left while the new database opens: the curtain that stays does not ask for the face.
        #expect(await core.unlock("under duress again") == nil)
        #expect(await core.ask("under duress again") { try $0.setDuress(password: $1, duress: "the third duress") } == .done)
        #expect(await core.fasten("under duress again") == .kept)
        // What waits for the return tells of the chats that go now.
        core.leave()
        core.comeBack()
        #expect(core.hidden)
        let waiting = Task { [login = core.logins] in await core.sayOnReturn("It is set", since: login, aloud: false) }
        let coerced = Task { await core.uncover("the third duress") }
        try await until("the new one opens") { core.entering ? true : nil }
        core.leave()
        #expect(await coerced.value == nil)
        #expect(!core.latched && core.session != nil)
        core.settings.askAfter = -1
        core.comeBack()
        _ = await core.uncover("the third duress")
        #expect(!core.closed)
        await waiting.value
        #expect(core.notice != "It is set")

        // Left while it is still being looked at, and not back yet when the new one opens.
        #expect(await core.ask("the third duress") { try $0.setDuress(password: $1, duress: "the fourth duress") } == .done)
        #expect(await core.fasten("the third duress") == .kept)
        core.settings.askAfter = 0
        #expect(await late("the fourth duress", leaves: true) { try $0.checkPassword(password: $1) } == .over)
        core.comeBack()
        #expect(core.hidden && core.session != nil && core.checking == 0)

        // A mistake of whoever has left is not told to the next one.
        let wrong = Task { await core.uncover("a wrong long password") }
        // A moment shorter than the pauses of `until`.
        for _ in 0..<10_000 where core.checking == 0 { await Task.yield() }
        #expect(core.checking == 1)
        core.leave()
        core.comeBack()
        #expect(await wrong.value == nil && core.hidden)

        // Left while the page with the password is still going away: the curtain asks for no face that opens nothing.
        #expect(await core.uncover("the fourth duress") == nil && !core.hidden)
        #expect(await core.ask("the fourth duress") { try $0.setDuress(password: $1, duress: "the fifth duress") } == .done)
        #expect(await core.fasten("the fourth duress") == .kept)
        #expect(await core.ask("the fifth duress") { try $0.checkPassword(password: $1) } == .over)
        #expect(core.latched)
        core.leave()
        #expect(!core.latched)
    }

    @Test func aBackupBringsEverythingBack() async throws {
        let two = try await Two.met()
        let core = two.core
        _ = await core.ask { [id = two.them] in try $0.sendText(chat: id, to: nil, words: words("Worth keeping")) }
        let paper = await core.ask { try $0.words(password: password) }
        let twentyFour = try #require(paper)
        // Gone from its page and back again before the copy is there: nobody waits for it any more.
        core.go(.backup)
        let begun = Mutex(false)
        let held = Mutex(true)
        async let late = core.lend(as: "late.bin") { _, _ in
            begun.withLock { $0 = true }
            while held.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.01) }
        }
        _ = try? await until("it has begun") { begun.withLock { $0 } ? true : nil }
        core.leave(.backup)
        core.go(.backup)
        held.withLock { $0 = false }
        #expect(await late == nil)
        let lent = try #require(await core.lendBackup())
        #expect(lent.lastPathComponent.hasPrefix("backup-20") && lent.pathExtension == "bin")
        let kept = two.folder.appending(path: "kept.bin")
        try FileManager.default.moveItem(at: lent, to: kept)
        core.lock()

        let gift = Gift(name: "kept.bin", size: nil) { try $0(kept) }
        let other = Core(folder: two.folder.appending(path: "other", directoryHint: .isDirectory))
        // The words of somebody else open nothing and leave nothing behind.
        let theirs = try two.friend.words(password: password)
        #expect(await other.create(password, words: theirs, copy: core.near(gift)) != nil)
        #expect(!other.exists)
        // A cloud that gives nothing, and one that the person has left in the middle of it.
        #expect(await other.near(Gift(name: "none", size: nil) { _ in throw Unread() }) == nil)
        let before = other.departures
        let near = try #require(await other.near(gift))
        other.leave()
        other.comeBack()
        other.settings.askAfter = 0
        defer { other.settings.askAfter = -1 }
        #expect(await other.create("another long password", words: twentyFour, copy: near, before: before) == nil)
        #expect(other.hidden && !FileManager.default.fileExists(atPath: near.path(percentEncoded: false)))
        #expect(await other.uncover("another long password") == nil)
        // Not while it is out of sight, but after that.
        other.cover()
        try await Task.sleep(for: .milliseconds(500))
        #expect(other.notice == nil)
        other.comeBack()
        #expect(try await until("it is told") { other.notice } == said("restored"))
        let chat = try await until("the chats are there") { other.talks?.first { $0.name == "Alice" }?.id }
        let letters = await other.ask { try $0.messages(chat: chat, limit: 10) } ?? []
        #expect(letters.contains { if case .text(let text, _, _, _) = $0.content { text.text == "Worth keeping" } else { false } })
        other.lock()
    }

    @Test func lettersComeInOurLanguage() async throws {
        let two = try await Two.met()
        let (core, chat) = (two.core, two.them)
        func come(_ text: String) async throws -> Letter {
            try two.friend.sendText(chat: two.us, to: nil, words: words(text))
            return try await until("\(text) has come") { await two.ours().last { $0.content.gist == text } }
        }
        func now(_ m: Letter) async -> Letter? { await two.ours().first { $0.seq == m.seq } }

        // Nothing has been downloaded, and nothing is without a question: the general package is asked about, by hand or not.
        let first = try await come("Ahoj, jak se máš?")
        #expect(first.turns)
        core.visit(chat)
        await core.turn(chat, first)
        #expect(core.lacks == "en")
        core.cover()
        #expect(core.lacks == nil, "a question does not stand over the curtain")
        core.comeBack()

        let offers = try #require(await core.ask { $0.tongueOffers() })
        #expect(offers.first { $0.code == "ru" }?.own ?? 0 > 0 && offers.first { $0.code == "cs" }?.read ?? 0 > 0)
        _ = await core.ask { try $0.setTongue(code: "ru", direct: nil) }
        _ = await core.ask { try $0.takeTongue(code: "cs", direct: true) }
        try await until("both languages are here") { await core.ask { try $0.tongues().all.count { $0.ready } } == 2 ? true : nil }
        #expect(await now(first)?.turned == Turned.no, "nobody has asked for it")

        // One letter by hand, and back.
        await core.turn(chat, first)
        let turned = try #require(await now(first))
        #expect(turned.turned == .translated && turned.content.gist == "Привет, как дела?")
        await core.turn(chat, turned)
        let back = try #require(await now(first))
        #expect(back.turned == .original && back.content.gist == "Ahoj, jak se máš?")

        // From now on by themselves, as soon as they are seen.
        await core.translate(chat, true)
        #expect(core.lacks == nil)
        let heard = await core.ask { try $0.chatTongue(chat: chat) } ?? nil
        #expect(heard?.language == "cs")
        let second = try await come("Uvidíme se večer")
        _ = await core.ask { try $0.markRead(chat: chat, seen: second.seq, newest: second.seq, shown: [first.seq, second.seq]) }
        try await until("it is translated") { await now(second)?.content.gist == "Увидимся вечером" ? true : nil }
        #expect(await now(first)?.turned == .original, "the person has said so")
        #expect(!(try #require(try two.theirs().last)).turns, "our own ones are not ours to read")

        // One more language, and it is asked about where the letter is.
        let third = try await come("Morgen habe ich frei. Fahren wir in die Berge?")
        await core.turn(chat, third)
        #expect(core.lacks == "de")
    }

    @Test func stickersGoAndStay() async throws {
        let two = try await Two.met()
        let sets = try #require(await two.core.ask { try $0.stickerSets() })
        let first = try #require(sets.first?.stickers.first)
        let gone: Void? = await two.core.ask { [id = two.them] in try $0.sendSticker(chat: id, to: nil, place: first.place) }
        #expect(gone != nil)
        let came = try await until("the sticker has come") { try two.theirs().last { $0.content.isSticker } }
        guard case .sticker(let set, let number, _) = came.content else { return }
        let reel = try #require(ourSticker(set: set, number: number))
        let shot = try #require(reel.still(side: 72))
        #expect(shot.picture.rgba.count == Int(shot.picture.width * shot.picture.height) * 4 && max(shot.picture.width, shot.picture.height) <= 72)
        #expect(!Kept.allCases.contains { $0.holds(came.content) })
    }

    @Test func aSetIsKeptAndPassedOn() async throws {
        let two = try await Two.met()
        let circle = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAGAAAABgCAMAAADVRocKAAAACVBMVEX////jAH/kAH+zjGRqAAAAAXRSTlMAQObYZgAAAPdJREFUaN7tmUsWgkAQA03d/9DqVkV+XcMbXmfjrosMinTyeLRaI5WEt16f9bP5VtTpdYzl6SUMtsi7+pOIzeMPHhT7ZF7+ERMckT1/BwFcArgEcAngEsAlgEtIASCygb8WwCWkCBDZwKKFlAEiG1iwADLBBqQUENnALws2IMgEZgeUn9Dn9whkCw1YA0QA5F4AkG9CA64H9O9g/XndT9PrAfp/8vyvLeVnlPu9/Pr7wfwrlL9l+nuyvun7WYWetvh5kZ946Zmdnzr6uamf/PrZtZ+++/2B34D4HY7fQg3o0XYgTvSZ1umMa2MH9MkjGvERnX5rZj0B4XArtQmF/yIAAAAASUVORK5CYII="))
        let away: Void? = await two.core.ask { [id = two.them] in try $0.sendOwnSticker(chat: id, to: nil, file: circle) }
        #expect(away != nil)
        let own = try #require(await two.ours().last)
        guard case .ownSticker(let blob, _, _, _, _) = own.content else { return #expect(Bool(false), "no sticker") }
        let stored = await two.core.ask { try $0.readFile(blob: blob, at: 0, len: Int32($0.fileSize(blob: blob))) }
        let picture = try #require(stored)
        let raw = pack("Dots", [("Dot", ["🔴"]), ("Point", ["🔴", "📍"])], of: picture)
        try two.friend.sendSet(chat: two.us, to: nil, pack: openPack(name: nil, file: raw))
        let came = try await until("the set has come") { await two.ours().last { if case .pack(_, "Dots", 2, true) = $0.content { true } else { false } } }

        let inside = await two.core.ask { [id = two.them] in try $0.setIn(chat: id, seq: came.seq) }
        let set = try #require(inside)
        #expect(set.stickers().map(\.name) == ["Dot", "Point"])
        _ = await two.core.ask { try $0.addSet(pack: set) }
        let fits = await two.core.ask { try $0.matchingStickers(text: "📍") }
        #expect(fits?.contains { $0.about.name == "Point" } == true)
        // The copy for the phone is the very same file, and its name carries its hash.
        let file = try #require(await two.core.lend(set))
        #expect(try Data(contentsOf: file) == raw)
        #expect(file.lastPathComponent == "\(set.full()).pwngerStick")
        #expect(throws: Never.self) { try openPack(name: file.lastPathComponent, file: raw) }
        #expect(throws: Trouble.self) { try openPack(name: "Dots__\(String(repeating: "0", count: 30)).pwngerStick", file: raw) }
        Core.takeBack(file)
    }

    @Test func aFilmIsReadAsItWasWritten() throws {
        var file = Data()
        func write(_ at: Int64, _ data: Data) {
            file += Data(count: max(Int(at) + data.count - file.count, 0))
            file.replaceSubrange(Int(at)..<Int(at) + data.count, with: data)
        }
        #expect(try film(3000, height: Round.tall, both: true, weight: 20_000, write) == 3000)
        let back = try #require(try Footage(Int64(file.count)) { Data(file.dropFirst(Int($0)).prefix($1)) })
        #expect(back.width == Round.side && back.height == Round.tall && back.both && back.ms == 3000 && back.skip == 2112 && back.config == Data([1, 2, 3]))
        #expect(back.pictures.count == 30 && back.pictures.filter(\.key).map(\.start) == [0, 90_000, 180_000])
        #expect(back.pictures.allSatisfy { file[Int($0.place)] == UInt8($0.start / 9000) && $0.size == 20_000 })
        // A second from the middle: what is not meant to be heard is there only for the decoder.
        let cut = back.sound(1000...2000)
        #expect(cut.packets.first?.start == 0 && cut.skip >= Reel.packet && cut.skip < 2 * Reel.packet)
        #expect(Int64(cut.packets.count) * Reel.packet - cut.skip >= 44_100)
        // Cut off anywhere, or with a wrong number in it, it is no film and no trouble either.
        for at in stride(from: 0, to: file.count, by: 4_999) { #expect(try Footage(Int64(at)) { Data(file.dropFirst(Int($0)).prefix($1)) } == nil) }
        for at in (file.count - 900)..<file.count {
            var bad = file
            bad[at] ^= 0xFF
            _ = try Footage(Int64(bad.count)) { Data(bad.dropFirst(Int($0)).prefix($1)) }
        }
    }

    /// A recorded screen that stood still for a while: the last picture lasts as long as it did, not as long as the one before it.
    @Test func aStillPictureDoesNotMakeAFilmLonger() throws {
        func lasts(until known: Int64) throws -> Int64? {
            let reel = Reel { _, _ in }
            reel.shape(width: Round.side, height: Round.side, config: Data([1, 2, 3]))
            for at in [0, 450_000] { try reel.add(Data([1]), at: Int64(at), to: .picture) }
            return try reel.close(until: known)
        }
        #expect(try lasts(until: 495_000) == 5500)
        #expect(try lasts(until: 0) == 6000)
    }

    @Test func theWindowNeverLeavesTheCircle() {
        var spot = Inset()
        for (x, y, zoom) in [(1.0, 0.0, 1.0), (-3, 2, 3), (0, 0, 0.01), (0.2, -0.1, 1.5), (-0.4, -0.4, 1)] {
            spot.move(x, y, zoom: zoom)
            let far = ((spot.x - 0.5) * (spot.x - 0.5) + (spot.y - 0.5) * (spot.y - 0.5)).squareRoot()
            #expect(far + spot.half <= 0.5001 && spot.half >= 0.08 && spot.half <= 0.4)
        }
    }

    @Test func whatIsChosenIsMeasured() {
        func clip(_ ms: Int64, _ short: Int = 720, rate: Int = 0) -> Clip { Clip(file: URL(filePath: "/none.mov"), width: short * 16 / 9, height: short, ms: ms, rate: rate) }
        #expect(clip(200).slices == [0...200] && clip(60_400).slices == [0...60_400])
        #expect(clip(130_000).slices == [0...60_000, 60_000...120_000, 120_000...130_000])
        #expect(Quality.choices(clip(1, 240)) == [.low] && Quality.choices(clip(1, 500)) == [.low, .medium, .good] && Quality.choices(clip(1, 2160)) == Quality.allCases)
        #expect(Quality.best.rate(clip(1, rate: 900_000)) == 900_000 && Quality.low.rate(clip(1)) == 600_000)
    }

    @Test func circlesGoAsTheyWereDecided() async throws {
        let two = try await Two.met()
        let (core, chat) = (two.core, two.them)
        let orders = Mutex<[Order]>([])
        core.studio.press = { s, order, blob, step in
            orders.withLock { $0.append(order) }
            guard step(0.5) else { return nil }
            // An encoder that takes the rate for advice.
            let ms = try film(1000, weight: order.rate / 100) { try s.writeFile(blob: blob, at: $0, data: $1) }
            return (Round.side, Round.side, ms)
        }
        await core.studio.look(chat)

        // No camera.
        #expect(!core.studio.record(chat, circle: true) && core.studio.take == nil)
        // One camera and a finger that is lifted: the empty half of the frame is cut off on the way.
        core.studio.film = { Cameras(2000) }
        #expect(core.studio.record(chat, circle: true))
        try await until("it films") { core.studio.take?.ms == 2000 ? true : nil }
        #expect(await core.studio.end(.send))
        let first = try await until("the circle has come") { try two.theirs().last { if case .circle(_, 1000, _, true) = $0.content { true } else { false } } }
        #expect(!first.once && orders.withLock { $0.count } == 1 && core.studio.reviews[chat] == nil)

        // Two cameras: the person decides first. What was decided goes along.
        core.studio.film = { Cameras(2000, both: true) }
        #expect(core.studio.record(chat, circle: true))
        try await until("it films") { core.studio.take?.ms == 2000 ? true : nil }
        #expect(await !core.studio.end(.send))
        let review = try #require(core.studio.reviews[chat])
        await review.load(core)
        #expect(review.circle && review.ms == 2000 && review.film?.both == true)
        // It waits for the next time too.
        core.lock()
        #expect(await core.unlock(password) == nil)
        await core.studio.look(chat)
        let again = try #require(core.studio.reviews[chat])
        await again.load(core)
        again.inset.move(-0.3, 0)
        again.begin(at: 0.5)
        core.studio.mark(chat, once: true)
        #expect(await core.studio.send(chat, to: first.seq))
        let order = try #require(orders.withLock { $0.last })
        #expect(order.part == 1000...2000 && order.inset == again.inset)
        let second = try await until("the one that was cut") { try two.theirs().last { $0.seq > first.seq && $0.content.file?.ready == true } }
        #expect(second.once)

        // Too short.
        core.studio.film = { Cameras(300) }
        #expect(core.studio.record(chat, circle: true))
        try await until("it films") { core.studio.take?.ms == 300 ? true : nil }
        #expect(await !core.studio.end(.send))
        #expect(core.notice == said("record_short") && core.studio.reviews[chat] == nil)
    }

    @Test func storiesGoAllOrNone() async throws {
        let two = try await Two.met()
        let core = two.core
        let tried = Mutex<[Int]>([])
        core.studio.press = { s, order, blob, step in
            tried.withLock { $0.append(order.rate) }
            guard step(0.1) else { return nil }
            // It gives twice as much as it was asked for.
            let ms = try film(1000, weight: min(order.rate, 600_000) * 2) { try s.writeFile(blob: blob, at: $0, data: $1) }
            return (640, 480, ms)
        }
        let file = URL.temporaryDirectory.appending(path: "chosen-\(UUID().uuidString).mov")
        try Data([1]).write(to: file)
        core.studio.publish(Clip(file: file, width: 1280, height: 720, ms: 70_000, rate: 0))
        try await until("it is being made") { core.studio.makings.map(\.chat) == [ours()] ? true : nil }
        let own = try await until("they are published") { await core.ask { try $0.ownStories() }.flatMap { $0.count == 2 ? $0 : nil } }
        #expect(tried.withLock { $0.first == 600_000 && $0.count > 2 && $0[1] < 600_000 })
        try await until("the copy is gone") { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? nil : true }
        #expect(own.allSatisfy { $0.people == 1 })

        // The friend opens one, and we see who it was. Until then nothing of it is loaded.
        let tale = try await until("the friend knows of them") { try two.friend.stories().first }
        #expect(tale.state == .no)
        try two.friend.openStory(contact: two.us, story: tale.id)
        try await until("it is loaded") { try two.friend.stories().first { $0.id == tale.id }?.state == .ready ? true : nil }
        try two.friend.watchStory(contact: two.us, story: tale.id)
        try await until("it is seen") { await core.ask { try $0.ownStories() }?.contains { $0.seen.map(\.contact) == [two.them] } == true ? true : nil }

        // There is no room for so many: none is made.
        let before = tried.withLock { $0.count }
        core.studio.publish(Clip(file: file, width: 1280, height: 720, ms: 60_000 * 40, rate: 0))
        try await until("it is refused") { core.notice == said("story_many", Int(mostStories()) - 2) ? true : nil }
        #expect(tried.withLock { $0.count } == before)
    }
}

struct RowTests {
    func letter(_ seq: Int64, at minutes: Int64, mine: Bool = false, lasts: Int32 = 0, _ content: Content = .joined) -> Letter {
        Letter(
            seq: seq, timeMs: minutes * 60_000, outgoing: mine, fate: mine ? .sent : .received, content: content, from: nil, people: 0, missed: 0,
            lasts: lasts, dueMs: nil, reactions: [], ticks: [], answers: false, quote: nil, percent: nil, held: false, once: false, spent: false, tale: nil, turned: .no, views: nil, open: true)
    }

    private func said(_ text: String) -> Content { .text(words: Words(text: text, marks: []), links: [], veiled: text, short: nil) }

    private var utc: Calendar {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return utc
    }

    @Test func lettersOfOnePersonStickTogether() {
        let rows = Row.all([letter(1, at: 0, said("a")), letter(2, at: 4, said("b")), letter(3, at: 9, said("c")), letter(4, at: 10, mine: true, said("d"))], utc)
        #expect(rows.map(\.first) == [true, false, true, true])
        #expect(rows.map(\.last) == [false, true, true, true])
        #expect(rows.map { $0.day != nil } == [true, false, false, false])
    }

    @Test func aNewDayAndAnEventBreakTheRun() {
        let rows = Row.all([letter(1, at: 1439, said("a")), letter(2, at: 1441, said("b")), letter(3, at: 1442), letter(4, at: 1443, said("c"))], utc)
        #expect(rows.map(\.first) == [true, true, true, true])
        #expect(rows.map { $0.day != nil } == [true, true, false, false])
    }

    @Test func tellsWhatHasBeenRead() {
        let rows = Row.all([letter(1, at: 0, said("a")), letter(2, at: 1, said("b")), letter(3, at: 2, said("c"))], utc)
        #expect(rows.news([1, 2], before: [], low: nil))
        #expect(!rows.news([1, 2], before: [1, 2], low: 2))
        // The same letters, and the lowest has been lower already.
        #expect(!rows.news([1], before: [1, 2], low: 2))
        #expect(rows.news([1, 2], before: [1, 2], low: 1))
        #expect([Row]().news([], before: [], low: nil))
        #expect(![Row]().news([], before: [], low: 0))
        // The time of a disappearing letter has not started yet.
        #expect(Row.all([letter(1, at: 0, lasts: 60, said("a"))], utc).news([1], before: [1], low: 1))
    }

    @Test func aLineForEveryLetter() {
        #expect(letter(1, at: 0, mine: true, said("Hello")).summary.hasSuffix(": Hello"))
        #expect(letter(1, at: 0, said("Hello")).summary == "Hello")
        #expect(length(61_500) == "1:01")
    }

    @Test func looksAreGivenAndTaken() {
        // What has been typed while the letter was on its way stays, with its look.
        let typed = Words(text: "Не 🙂 сегодня, а завтра", marks: [Mark(0..<2, Look.bold.bit), Mark(17..<23, Look.italic.bit)])
        #expect(typed.after(Words(text: "Не 🙂 сегодня", marks: [])) == Words(text: ", а завтра", marks: [Mark(4..<10, Look.italic.bit)]))
        #expect(typed.after(typed) == Words(text: "", marks: []) && typed.after(Words(text: "Да", marks: [])) == typed)
        #expect("«\u{A0}a\u{A0}» — “b”…".straight == "\"a\" -- \"b\"...")
        let plain = Words(text: "Не 🙂 сегодня", marks: [])
        let word = NSRange(location: 6, length: 7)
        let bold = plain.switched(.bold, in: word)
        #expect(bold.marks == [Mark(6..<13, Look.bold.bit)])
        // Half of it is bold already: all of it becomes so.
        let wide = bold.switched(.bold, in: NSRange(location: 3, length: 10))
        #expect(wide.marks == [Mark(3..<13, Look.bold.bit)])
        let both = bold.switched(.hidden, in: NSRange(location: 8, length: 2))
        #expect(both.marks.map(\.looks) == [Look.bold.bit, Look.bold.bit | Look.hidden.bit, Look.bold.bit])
        #expect(both.switched(.hidden, in: NSRange(location: 8, length: 2)) == bold)
        #expect(bold.switched(.bold, in: word) == plain)
        #expect(plain.switched(.bold, in: NSRange(location: 10, length: 9)) == plain)

        // Inside a marked part new letters belong to it, at its edge they do not.
        #expect(bold.looks(typed: NSRange(location: 8, length: 0)) == Look.bold.bit)
        #expect(bold.looks(typed: NSRange(location: 6, length: 0)) == 0)
        #expect(bold.looks(typed: NSRange(location: 13, length: 0)) == 0)
        #expect(bold.looks(typed: word) == Look.bold.bit)
        #expect(bold.place(Mark(6..<14, 1)) == nil)
    }
}

import AVFoundation
import CoreImage
import Synchronization
import Testing

@testable import Pwnger

/// What only the system itself can check: films that it compresses, opens and plays.
@Suite(.serialized) @MainActor
struct FilmTests {
    private let folder = URL.temporaryDirectory.appending(path: "films-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let core: Core

    init() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = lab
        core = Core(folder: folder.appending(path: "ours", directoryHint: .isDirectory))
        #expect(await core.create("correct horse battery", words: nil) == nil)
    }

    private func until<T>(_ what: Comment, _ ready: () throws -> T?) async throws -> T {
        for _ in 0..<600 {
            if let got = try ready() { return got }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record(what)
        throw Unread()
    }

    /// Two seconds of it: red on the left, blue on the right, and a tone.
    private func film(_ width: Int, _ height: Int) throws -> Int64 {
        let s = try #require(core.session)
        let blob = try s.newFile()
        let strip = try Strip(Reel { try s.writeFile(blob: blob, at: $0, data: $1) }, width: width, height: height, rate: 1_000_000)
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let picture = CIImage(color: .red).cropped(to: whole.divided(atDistance: Double(width) / 2, from: .minXEdge).slice).composited(over: CIImage(color: .blue).cropped(to: whole))
        for i in 0..<60 {
            try strip.add(picture, at: Int64(i) * 3000)
            let sound = (0..<1470).map { Int16(8000 * sin(Double(i * 1470 + $0) / 44_100 * 2764)) }
            try strip.add(sound: sound.withUnsafeBytes { Data($0) }, late: 0)
        }
        try strip.finish()
        #expect(try strip.close() == 2000)
        return blob
    }

    /// An open copy, for the system to look at.
    private func lent(_ blob: Int64) throws -> URL {
        let file = folder.appending(path: "\(blob).mp4")
        let s = try #require(core.session)
        // Not `file`: that one is for what has been sent.
        try s.readFile(blob: blob, at: 0, len: Int32(s.fileSize(blob: blob))).write(to: file)
        return file
    }

    /// The colours of a film at a second, at these places, as parts of its width and height.
    private func colours(_ file: URL, _ second: Double, _ places: [CGPoint]) async throws -> [(red: Int, green: Int, blue: Int)] {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        maker.appliesPreferredTrackTransform = true
        let image = try await maker.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
        let (width, height) = (image.width, image.height)
        var points = [UInt8](repeating: 0, count: width * height * 4)
        let canvas = try #require(CGContext(
            data: &points, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return places.map { place in
            let at = (Int(place.y * Double(height)) * width + Int(place.x * Double(width))) * 4
            return (Int(points[at]), Int(points[at + 1]), Int(points[at + 2]))
        }
    }

    /// On a thread of its own, as the program does it: that one waits for the reader of the system.
    private func make(_ order: Order, going: Bool = true) async throws -> Made? {
        let s = try #require(core.session)
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global().async {
                done.resume(with: Result {
                    let blob = try s.newFile()
                    return try Press.make(s, order, blob) { _ in going }.map { Made(blob: blob, width: $0.width, height: $0.height, ms: $0.ms) }
                })
            }
        }
    }

    @Test func aPlaceIsWrittenForEveryMap() throws {
        let at = try #require(Point(.spot(lat: -33.8568, lon: 151.2153, accuracy: 8)))
        #expect(at.text == "-33.856800, 151.215300" && at.organic.hasSuffix("&ll=-33.856800,151.215300"))
        #expect(at.maps.count == 5 && at.maps.allSatisfy { URL(string: $0.address)?.scheme == "https" && $0.address.contains("151.215300") })
        #expect(Point(.joined) == nil)
    }

    @Test func aChosenFilmBecomesSmaller() async throws {
        let file = try lent(film(1280, 720))
        let opened = await Clip(file)
        let clip = try #require(opened)
        #expect(clip.width == 1280 && clip.height == 720 && abs(clip.ms - 2000) < 60 && clip.rate > 0)
        let first = try await make(Order(from: .file(file), short: 360, rate: 400_000))
        let small = try #require(first)
        #expect(small.width == 640 && small.height == 360 && abs(small.ms - 2000) < 60)
        let (new, sides) = (try lent(small.blob), [CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.75, y: 0.5)])
        let seen = try await colours(new, 1, sides)
        #expect(seen[0].red > 180 && seen[0].blue < 70 && seen[1].blue > 180 && seen[1].red < 70)
        let sounds = try await AVURLAsset(url: new).loadTracks(withMediaType: .audio)
        let sound = try #require(sounds.first)
        let heard = try await sound.load(.timeRange)
        #expect(abs(heard.duration.seconds - 2) < 0.1)
        // A part of it.
        let second = try await make(Order(from: .file(file), part: 500...1500, short: 360, rate: 400_000))
        let part = try #require(second)
        #expect(abs(part.ms - 1000) < 70)
        // Given up.
        let none = try await make(Order(from: .file(file), short: 360, rate: 400_000), going: false)
        #expect(none == nil)
        // No film at all.
        let text = folder.appending(path: "text.mp4")
        try Data("nothing to see".utf8).write(to: text)
        let nothing = await Clip(text)
        #expect(nothing == nil)
    }

    @Test func aFilmOfAPhoneHeldUprightStandsUpright() async throws {
        let file = try lent(film(640, 360))
        var raw = try Data(contentsOf: file)
        // A phone films lying down and writes how to turn it: the matrix stands 40 bytes after the name of its box.
        let at = try #require(raw.range(of: Data("tkhd".utf8))).upperBound + 40
        let turned: [UInt32] = [0, 0x10000, 0, UInt32(bitPattern: -0x10000), 0, 0]
        raw.replaceSubrange(at..<at + 24, with: turned.flatMap { withUnsafeBytes(of: $0.bigEndian, Array.init) })
        try raw.write(to: file)
        let opened = await Clip(file)
        let clip = try #require(opened)
        #expect(clip.width == 360 && clip.height == 640)
        let made = try await make(Order(from: .file(file), short: 360, rate: 400_000))
        let new = try #require(made)
        #expect(new.width == 360 && new.height == 640)
        // What was on the left is above now.
        let seen = try await colours(lent(new.blob), 1, [CGPoint(x: 0.5, y: 0.25), CGPoint(x: 0.5, y: 0.75)])
        #expect(seen[0].red > 180 && seen[1].blue > 180)
    }

    @Test func bothCamerasComeIntoOneCircle() async throws {
        setenv("PWNGER_CAMERA", "two", 1)
        defer { unsetenv("PWNGER_CAMERA") }
        let s = try #require(core.session)
        let (blob, filmer) = (try s.newFile(), Filmer())
        let lasts = Mutex<Int64>(0)
        async let done = filmer.run({ try s.writeFile(blob: blob, at: $0, data: $1) }, { ms in lasts.withLock { $0 = ms } })
        _ = try await until("the cameras are there") { filmer.paired ? true : nil }
        #expect(filmer.flips && filmer.front && !filmer.both)
        filmer.pair()
        _ = try await until("it films") { lasts.withLock { $0 } > 1600 ? true : nil }
        filmer.stop()
        let end = await done
        let filmed = try #require(end)
        #expect(filmed.both && filmed.whole && filmed.ms >= 1600)
        let film = try #require(try s.footage(blob))
        #expect(film.width == Round.side && film.height == Round.tall && film.both && !film.sound.isEmpty)

        var inset = Inset()
        inset.move(-0.46, -0.46)
        let order = Order(from: .ours(blob, film), part: 700...1500, inset: inset, rate: Round.rate)
        let made = try await make(order)
        let round = try #require(made)
        #expect(round.width == Round.side && round.height == Round.side && abs(round.ms - 800) < 70)
        let seen = try await colours(lent(round.blob), 0.4, [CGPoint(x: inset.x, y: inset.y), CGPoint(x: 0.5, y: 0.5)])
        // The second camera in its window, and the main one around it.
        #expect(seen[0].blue > seen[0].green + 30 && seen[1].green >= seen[1].blue)
        let sounds = try await AVURLAsset(url: lent(round.blob)).loadTracks(withMediaType: .audio)
        let heard = try await sounds.first?.load(.timeRange)
        #expect((heard?.duration.seconds ?? 0) > 0.7)

        // It films once.
        let again = await filmer.run({ _, _ in }, { _ in })
        #expect(again == nil)
    }

    @Test func theSystemPlaysOutOfTheDatabase() async throws {
        let (blob, cinema) = (try film(640, 360), Cinema(core, Player(core)))
        let picture = await core.still(blob)
        let still = try #require(picture)
        #expect(still.width == 640 && still.height == 360)
        cinema.open(blob, letter: 7)
        #expect(cinema.shows(blob) && cinema.letter == 7)
        _ = try await until("it plays") { cinema.ms > 300 ? true : nil }
        #expect(abs(cinema.length - 2000) < 60)
        cinema.pause()
        #expect(!cinema.playing)
        cinema.cut(500...1500)
        _ = try await until("it stands at the beginning of the part") { abs(cinema.ms - 500) < 40 ? true : nil }
        cinema.play()
        _ = try await until("the part is over") { cinema.ends == 1 ? true : nil }
        #expect(abs(cinema.ms - 1500) < 60 && !cinema.playing)
        // The page of another film goes away, and then its own.
        cinema.close(Cinema.place(blob + 1))
        #expect(cinema.shows(blob))
        cinema.close(Cinema.place(blob))
        #expect(cinema.now == nil && cinema.letter == nil)
        // What is no film says so.
        let s = try #require(core.session)
        let wrong = try s.newFile()
        try s.writeFile(blob: wrong, at: 0, data: Data(repeating: 1, count: 5000))
        cinema.open(wrong)
        _ = try await until("it is broken") { cinema.broken ? true : nil }
        cinema.stop()
        let nothing = await core.still(wrong)
        #expect(nothing == nil)
    }

    @Test func onlyWhatIsForOneViewingOpensAsSuch() {
        let circle = { Content.circle(blob: 1, ms: 900, size: 5, ready: $0) }
        var letter = RowTests().letter(1, at: 0, circle(true))
        #expect(!Sealed.open(letter))
        letter.once = true
        #expect(Sealed.open(letter) && Sealed.state(letter) == "once_open")
        letter.content = circle(false)
        #expect(!Sealed.open(letter) && Sealed.state(letter) == "once")
        letter.spent = true
        letter.content = circle(true)
        #expect(!Sealed.open(letter) && Sealed.state(letter) == "once_gone")
    }
}

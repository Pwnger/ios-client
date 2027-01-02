import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Gives the player of the system a film out of the database, piece by piece: nothing of it lies open anywhere.
nonisolated private final class Feeder: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let session: Session
    private let blob: Int64
    private let queue = DispatchQueue(label: "feeder", qos: .userInitiated)
    let film: AVURLAsset

    init(_ session: Session, _ blob: Int64) {
        (self.session, self.blob, film) = (session, blob, .closed(Cinema.place(blob)))
        super.init()
        // It holds us only weakly.
        film.resourceLoader.setDelegate(self, queue: queue)
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource asked: AVAssetResourceLoadingRequest) -> Bool {
        guard let size = try? session.fileSize(blob: blob) else { return false }
        if let about = asked.contentInformationRequest {
            // What is no such film stays shut: a list of addresses would make the system go for them by itself, past Tor.
            guard let head = try? session.readFile(blob: blob, at: 4, len: 4), head == Data("ftyp".utf8) else { return false }
            (about.contentType, about.contentLength, about.isByteRangeAccessSupported) = (UTType.mpeg4Movie.identifier, size, true)
            about.isEntireLengthAvailableOnDemand = true
        }
        guard let data = asked.dataRequest else {
            asked.finishLoading()
            return true
        }
        feed(asked, data, to: data.requestsAllDataToEndOfResource ? size : min(data.requestedOffset + Int64(data.requestedLength), size))
        return true
    }

    /// Between two pieces others have their turn: the player asks for the whole film and then changes its mind.
    private func feed(_ asked: AVAssetResourceLoadingRequest, _ data: AVAssetResourceLoadingDataRequest, to end: Int64) {
        guard !asked.isCancelled, !asked.isFinished else { return }
        guard data.currentOffset < end else { return asked.finishLoading() }
        do {
            let piece = try session.readFile(blob: blob, at: data.currentOffset, len: Int32(min(end - data.currentOffset, 1 << 18)))
            guard !piece.isEmpty else { throw Unread() }
            data.respond(with: piece)
        } catch {
            return asked.finishLoading(with: error)
        }
        queue.async { self.feed(asked, data, to: end) }
    }
}

nonisolated extension AVURLAsset {
    /// A film that somebody has sent may name an address where the rest of it lies. Nobody goes there.
    static func closed(_ place: URL) -> AVURLAsset {
        AVURLAsset(url: place, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
    }
}

/// The player of films. One for all pages: two of them never run at once.
@MainActor @Observable
final class Cinema {
    @ObservationIgnored let player = AVPlayer()
    /// What is on.
    private(set) var now: URL?
    private(set) var playing = false
    private(set) var broken = false
    /// It is to play as soon as the sound is ours: until then a pause is that of the film before it.
    @ObservationIgnored private var waits = false
    /// How many times a film has come to its end.
    private(set) var ends = 0
    /// A picture of it is on the screen.
    private(set) var drawn = false
    private(set) var length: Int64 = 0
    /// In a tall draft the second camera is on right now.
    private(set) var second = false
    /// Where its two cameras are shown.
    @ObservationIgnored let panes = (main: Pane(), second: Pane())
    @ObservationIgnored private var feeder: Feeder?
    @ObservationIgnored private var span: (from: CMTime, to: CMTime)?
    @ObservationIgnored private var watching: [NSKeyValueObservation] = []
    @ObservationIgnored private var output: AVPlayerItemVideoOutput?
    @ObservationIgnored private var link: CADisplayLink?
    /// How many times in a row it has found no new picture.
    @ObservationIgnored private var idle = 0
    @ObservationIgnored private let center = NotificationCenter.default
    /// The letter that plays in its chat, if it is one.
    @ObservationIgnored private(set) var letter: Int64?
    private let core: Core
    private let voices: Player

    init(_ core: Core, _ voices: Player) {
        (self.core, self.voices) = (core, voices)
        // Two of them never sound at once.
        voices.others = { [weak self] in self?.stop() }
        // A film for one viewing must not appear on somebody's television.
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        // A call or the headphones may stop it too.
        watching = [player.observe(\.timeControlStatus) { [weak self] player, _ in
            let paused = player.timeControlStatus == .paused
            Task { @MainActor in if let self, paused, !self.waits, self.player.timeControlStatus == .paused { self.playing = false } }
        }]
        center.addObserver(self, selector: #selector(ended), name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
        center.addObserver(self, selector: #selector(failed), name: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil)
    }

    nonisolated static func place(_ blob: Int64) -> URL { URL(string: "pwnger-film:///\(blob)")! }

    /// Whether this film is on.
    func shows(_ blob: Int64) -> Bool { now == Self.place(blob) && !broken }

    /// A film of the database. Of a `tall` one the two cameras go to places of their own.
    func open(_ blob: Int64, letter: Int64? = nil, play: Bool = true, tall: Bool = false) {
        guard let session = core.session else { return }
        let new = Feeder(session, blob)
        start(new.film, Self.place(blob), play, tall)
        (feeder, self.letter) = (new, letter)
    }

    func open(_ file: URL, play: Bool = true) { start(.closed(file), file, play, false) }

    private func start(_ film: AVURLAsset, _ place: URL, _ play: Bool, _ tall: Bool) {
        voices.stop()
        stop()
        let item = AVPlayerItem(asset: film)
        now = place
        watching.append(item.observe(\.status) { [weak self] item, _ in
            let (fine, length) = (item.status != .failed, item.duration)
            Task { @MainActor in
                guard let self, self.now == place else { return }
                if !fine { (self.broken, self.playing) = (true, false) } else if length.isNumeric { self.length = Int64(length.seconds * 1000) }
            }
        })
        if tall {
            let new = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
            ])
            item.add(new)
            output = new
            link = CADisplayLink(target: self, selector: #selector(draw))
            link?.add(to: .main, forMode: .common)
        }
        player.replaceCurrentItem(with: item)
        if play { self.play() }
    }

    /// Its page goes away. Another one may have begun by then.
    func close(_ film: URL) { if now == film { stop() } }

    func stop() {
        link?.invalidate()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if now != nil { Player.quiet() }
        watching.removeLast(watching.count - 1)
        (feeder, output, link, span, letter) = (nil, nil, nil, nil, nil)
        (now, playing, waits, broken, drawn, length, second) = (nil, false, false, false, false, 0, false)
        panes.main.show(nil)
        panes.second.show(nil)
    }

    func play() {
        guard let item = player.currentItem, !broken else { return }
        (playing, waits) = (true, true)
        wake()
        Task {
            let ready = await Player.ready()
            guard player.currentItem === item else { return }
            defer { waits = false }
            guard playing else { return }
            guard ready else {
                playing = false
                return core.say(said("no_sound"))
            }
            // At the end it begins again.
            let end = span?.to ?? item.duration
            if end.isNumeric, item.currentTime() >= end - CMTime(value: 1, timescale: 20) { await item.seek(to: span?.from ?? .zero, toleranceBefore: .zero, toleranceAfter: .zero) }
            guard player.currentItem === item else { return }
            // The curtain has closed meanwhile.
            if core.closed { playing = false }
            if playing { player.play() }
        }
    }

    func pause() {
        playing = false
        player.pause()
    }

    func toggle() { if playing { pause() } else { play() } }

    /// Of a cut film only this is played.
    func cut(_ part: ClosedRange<Int64>) {
        let (from, to) = (CMTime(value: part.lowerBound, timescale: 1000), CMTime(value: part.upperBound, timescale: 1000))
        let begins = span?.from != from
        span = (from, to)
        player.currentItem?.forwardPlaybackEndTime = to
        pause()
        // Of a beginning that moves the first picture is shown, else the last one.
        seek(begins ? from : to)
    }

    func seek(part: Double) { seek(CMTime(value: Int64(part * Double(length)), timescale: 1000)) }

    private func seek(_ at: CMTime) {
        wake()
        player.currentItem?.seek(to: at, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
    }

    var ms: Int64 {
        let now = player.currentTime()
        return now.isNumeric ? max(Int64(now.seconds * 1000), 0) : 0
    }

    /// How much of it has been seen, from 0 to 1.
    var part: Double { length > 0 ? min(Double(ms) / Double(length), 1) : 0 }

    fileprivate func saw(_ which: ObjectIdentifier?) { if now != nil, which != nil, which == player.currentItem.map(ObjectIdentifier.init) { drawn = true } }

    @objc nonisolated private func ended(_ note: Notification) {
        let which = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
        Task { @MainActor in
            guard let item = player.currentItem, which == ObjectIdentifier(item) else { return }
            playing = false
            ends += 1
        }
    }

    @objc nonisolated private func failed(_ note: Notification) {
        let which = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
        Task { @MainActor in
            guard let item = player.currentItem, which == ObjectIdentifier(item) else { return }
            (playing, broken) = (false, true)
        }
    }

    /// A picture that stands still has nothing to be looked for.
    private func wake() {
        idle = 0
        link?.isPaused = false
    }

    @objc private func draw() {
        guard let output, let now = player.currentItem?.currentTime(), output.hasNewPixelBuffer(forItemTime: now), let picture = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) else {
            idle += 1
            if drawn, !playing, idle > 120 { link?.isPaused = true }
            return
        }
        idle = 0
        panes.main.show(picture, Pane.main)
        panes.second.show(picture, Pane.second)
        if second != picture.second { second.toggle() }
        drawn = true
    }
}

/// Where a film is seen. `fill` — no edges are left, whatever its shape.
struct Projection: UIViewRepresentable {
    let cinema: Cinema
    var fill = false

    func makeUIView(context: Context) -> Sheet { Sheet(cinema, fill) }
    func updateUIView(_ sheet: Sheet, context: Context) {}
    static func dismantleUIView(_ sheet: Sheet, coordinator: ()) { sheet.screen.player = nil }

    final class Sheet: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var screen: AVPlayerLayer { layer as! AVPlayerLayer }
        private var watch: NSKeyValueObservation?

        init(_ cinema: Cinema, _ fill: Bool) {
            super.init(frame: .zero)
            (screen.player, screen.videoGravity) = (cinema.player, fill ? .resizeAspectFill : .resizeAspect)
            watch = screen.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak cinema] screen, _ in
                guard screen.isReadyForDisplay else { return }
                // By then another film may be in its place.
                Task { @MainActor [which = screen.player?.currentItem.map(ObjectIdentifier.init)] in cinema?.saw(which) }
            }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code only") }
    }
}

extension Core {
    /// The first picture of a film.
    func still(_ blob: Int64) async -> CGImage? {
        let (name, before) = ("film \(blob)" as NSString, concealed)
        if let known = pictures.object(forKey: name) { return (known as! CGImage) }
        guard let session else { return nil }
        let feeder = Feeder(session, blob)
        let maker = AVAssetImageGenerator(asset: feeder.film)
        (maker.appliesPreferredTrackTransform, maker.maximumSize) = (true, CGSize(width: 1024, height: 1024))
        let image = try? await maker.image(at: .zero).image
        withExtendedLifetime(feeder) {}
        // The database may have been closed meanwhile.
        guard self.session === session else { return nil }
        if let image, before == concealed { pictures.setObject(image, forKey: name, cost: image.bytesPerRow * image.height) }
        return image
    }
}

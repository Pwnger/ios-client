import AVFoundation
import SwiftUI

/// The system may take a second to hand the sound over, and what was asked for first has to come first.
nonisolated private let audio = DispatchQueue(label: "audio", qos: .userInitiated)

/// The microphone of the phone, as the core wants to hear it.
nonisolated final class Microphone: @unchecked Sendable {
    // Everything here is touched on the queue above only.
    private let engine = AVAudioEngine()
    private var watching: [any NSObjectProtocol] = []

    static func open() async -> Hearing? {
        await withCheckedContinuation { done in audio.async { done.resume(returning: Microphone().start()) } }
    }

    private func start() -> Hearing? {
        let session = AVAudioSession.sharedInstance()
        guard (try? session.setCategory(.record, mode: .default)) != nil, (try? session.setActive(true)) != nil else { return nil }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Without a microphone the format is empty, and the engine would bring the program down.
        guard format.sampleRate > 0, format.channelCount > 0, let mill = Mill(from: format) else {
            Player.quiet()
            return nil
        }
        let (pieces, into) = AsyncStream<Data>.makeStream()
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { @Sendable buffer, _ in
            if let piece = mill.grind(buffer) { into.yield(piece) }
        }
        into.onTermination = { _ in audio.async { self.end() } }
        // A call, or other headphones: what has been said is kept, and the person decides.
        watching = [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange, AVAudioSession.mediaServicesWereResetNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { note in if note.breaks { into.finish() } }
        }
        engine.prepare()
        guard (try? engine.start()) != nil else {
            into.finish()
            return nil
        }
        return Hearing(pieces: pieces) { into.finish() }
    }

    private func end() {
        watching.forEach(NotificationCenter.default.removeObserver)
        watching = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Turns the sound of any microphone into whole numbers of one channel. Only the thread of the microphone uses it.
nonisolated final class Mill: @unchecked Sendable {
    let theirs: AVAudioFormat
    private let ours: AVAudioFormat
    private let converter: AVAudioConverter
    private var next: AVAudioPCMBuffer?

    init?(from format: AVAudioFormat, rate: Double = Double(Sound.rate)) {
        guard let ours = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: ours)
        else { return nil }
        (theirs, self.ours, self.converter) = (format, ours, converter)
    }

    func grind(_ buffer: AVAudioPCMBuffer) -> Data? {
        let room = AVAudioFrameCount(Double(buffer.frameLength) * ours.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: ours, frameCapacity: room) else { return nil }
        next = buffer
        converter.convert(to: out, error: nil) { _, status in
            let now = self.next
            self.next = nil
            status.pointee = now == nil ? .noDataNow : .haveData
            return now
        }
        guard out.frameLength > 0, let samples = out.int16ChannelData else { return nil }
        return Data(bytes: samples[0], count: Int(out.frameLength) * 2)
    }
}

/// Voice player: one message sounds at a time.
@MainActor @Observable
final class Player: NSObject {
    private(set) var playing: Int64?
    /// The letter that sounds, if it is one.
    private(set) var letter: Int64?
    /// The last sound was heard to its end, not broken off.
    fileprivate(set) var ended = false
    @ObservationIgnored private var sound: AVAudioPlayer?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Stops the films.
    @ObservationIgnored var others: () -> Void = {}
    private let core: Core

    init(_ core: Core) {
        self.core = core
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(broken), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(moved), name: AVAudioSession.routeChangeNotification, object: nil)
    }

    /// How many times a call or the headphones have broken something off.
    private(set) var breaks = 0

    /// How much of it has been heard, from 0 to 1.
    var part: Double { sound.map { $0.duration > 0 ? $0.currentTime / $0.duration : 0 } ?? 0 }

    /// Takes the sound of the phone. `false` — there is a call.
    static func ready() async -> Bool {
        await withCheckedContinuation { done in
            audio.async {
                let session = AVAudioSession.sharedInstance()
                done.resume(returning: (try? session.setCategory(.playback, mode: .spokenAudio)) != nil && (try? session.setActive(true)) != nil)
            }
        }
    }

    /// Fetches the sound itself: `stop` then also gives up the reading from the database.
    func play(_ blob: Int64, letter: Int64? = nil, at part: Double = 0, _ load: @escaping @MainActor () async -> Data?) {
        // It would take the microphone away.
        if core.studio.take != nil { return core.studio.rest() }
        others()
        stop()
        (playing, self.letter, ended) = (blob, letter, false)
        work = Task {
            let raw = await load()
            guard !Task.isCancelled else { return }
            guard let raw else { return stop() }
            let ready = await Self.ready()
            guard !Task.isCancelled else { return }
            guard ready, let new = try? AVAudioPlayer(data: Sound.wav(raw)) else {
                core.say(said(ready ? "cannot_play" : "no_sound"))
                return stop()
            }
            new.delegate = self
            new.currentTime = part * new.duration
            sound = new
            if !new.play() {
                core.say(said("cannot_play"))
                stop()
            }
        }
    }

    func stop() {
        work?.cancel()
        // Whoever waits for the end must still see it: the headphones may go right after it.
        guard playing != nil else { return }
        ended = false
        sound?.stop()
        (sound, playing, letter) = (nil, nil, nil)
        Self.quiet()
    }

    /// Gives the sound back: the music of another program may go on.
    nonisolated static func quiet() { audio.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }

    /// Waits until that has been done. Never on the main thread.
    nonisolated static func settle() { audio.sync {} }

    fileprivate func over(_ which: ObjectIdentifier, _ whole: Bool) {
        guard sound.map(ObjectIdentifier.init) == which else { return }
        stop()
        ended = whole
    }

    /// A call. The system tells it on whatever thread it likes.
    @objc nonisolated private func broken(_ note: Notification) { if note.breaks { Task { @MainActor in cut() } } }

    private func cut() {
        breaks += 1
        stop()
    }

    /// The headphones have gone: the rest is not for everyone around.
    @objc nonisolated private func moved(_ note: Notification) {
        guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
        Task { @MainActor in cut() }
    }
}

private extension Notification {
    /// The system also tells when a call is over, and that breaks nothing off.
    nonisolated var breaks: Bool { userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt != AVAudioSession.InterruptionType.ended.rawValue }
}

extension Player: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully whole: Bool) {
        let which = ObjectIdentifier(player)
        Task { @MainActor in over(which, whole) }
    }
}

// MARK: Pictures of a sound

private struct Bars: SwiftUI.Shape {
    let levels: [Float]
    var grown: Double

    var animatableData: Double {
        get { grown }
        set { grown = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let step = rect.width / Double(max(levels.count, 1))
        return Path { path in
            for (i, level) in levels.enumerated() {
                let tall = max(rect.height * Double(level) * grown, 3)
                path.addRoundedRect(in: CGRect(x: step * (Double(i) + 0.22), y: rect.midY - tall / 2, width: step * 0.56, height: tall), cornerSize: CGSize(width: step * 0.28, height: step * 0.28))
            }
        }
    }
}

/// The picture of a voice: the bars grow, and the fill floats along them with the sound.
struct Waves: View {
    let bars: [Float]
    /// It sounds now.
    let on: Bool
    let part: () -> Double
    @State private var grown = 0.0

    var body: some View {
        TimelineView(.animation(paused: !on)) { _ in
            let now = on ? part() : 0
            ZStack {
                Bars(levels: bars, grown: grown).opacity(0.38)
                Bars(levels: bars, grown: grown).mask { Rectangle().scale(x: min(max(now, 0), 1), y: 1, anchor: .leading) }
            }
        }
        .foregroundStyle(Ink.primary)
        .alike()
        .onChange(of: bars.contains { $0 > 0 }, initial: true) { _, here in withAnimation(.spring(duration: 0.8, bounce: 0.35)) { grown = here ? 1 : 0 } }
        .accessibilityHidden(true)
    }
}

/// What is being said right now. The pieces come in jumps, and the picture flows by the clock between them.
private struct Levels: View {
    let take: Take
    private static let step = 5.0

    var body: some View {
        TimelineView(.animation(paused: !take.on)) { time in
            Canvas { canvas, size in
                let late = min(max(time.date.timeIntervalSince(take.heard.at) * 20, 0), Double(max(take.heard.bars, 1)))
                for (i, level) in take.levels.reversed().enumerated() {
                    let x = size.width - (Double(i) + late - Double(take.heard.bars)) * Self.step
                    guard x > -Self.step, x < size.width + Self.step else { continue }
                    let tall = max(size.height * Double(level), 3)
                    canvas.fill(Path(roundedRect: CGRect(x: x - 1.5, y: (size.height - tall) / 2, width: 3, height: tall), cornerRadius: 1.5), with: .color(Ink.signal))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A voice in a chat.
struct Voicing<Foot: View>: View {
    let letter: Letter
    let blob: Int64
    let ms: Int64
    let ready: Bool
    let chat: Int64
    let open: () -> Void
    @ViewBuilder let foot: Foot
    @Environment(Core.self) private var core
    @Environment(Player.self) private var player
    @State private var bars = [Float](repeating: 0, count: 36)

    private static var width: Double { 168 }

    var body: some View {
        let on = player.playing == blob
        HStack(spacing: 10) {
            if !ready || letter.percent != nil {
                Passage(letter: letter, chat: chat)
            } else {
                Sounding(on: on, size: 42, act: open)
            }
            VStack(alignment: .leading, spacing: 2) {
                Waves(bars: bars, on: on) { player.part }
                    .frame(width: Self.width, height: 30)
                    .contentShape(.rect)
                    // A tap on the picture goes to that place.
                    .onTapGesture { at in if ready { player.play(blob, letter: letter.seq, at: at.x / Self.width) { await core.ask { [blob] in try $0.voice(blob: blob) } } } }
                HStack {
                    Text(length(ms)).font(.caption2.monospacedDigit()).opacity(0.75)
                    Spacer(minLength: 8)
                    foot
                }
                .frame(minWidth: Self.width)
            }
        }
        .task(id: ready) {
            guard ready else { return }
            // The sound itself is not kept: in a long conversation it is tens of megabytes.
            if let drawn = await core.ask({ [blob] in Sound.waves(try $0.voice(blob: blob)) }) { bars = drawn }
        }
    }
}

/// Plays and stops, or only pauses.
struct Sounding: View {
    let on: Bool
    let size: Double
    var pauses = false
    let act: () -> Void

    var body: some View {
        Button(said(on ? pauses ? "pause" : "stop" : "play"), systemImage: on ? pauses ? "pause.fill" : "stop.fill" : "play.fill", action: act)
            .labelStyle(.iconOnly)
            .contentTransition(.symbolEffect(.replace))
            .font(.system(size: size * 0.42))
            .foregroundStyle(Ink.onPrimary)
            .frame(width: size, height: size)
            // It rests round and blooms while it sounds.
            .background(Blob(.circle, .cookie7, part: on ? 1 : 0).fill(Ink.primary))
            .contentShape(.circle)
            .buttonStyle(.plain)
            .animation(.leap, value: on)
    }
}

// MARK: The line of the entry while something is recorded and after

/// While something is being recorded.
struct Recording: View {
    let take: Take
    /// In a channel everything stays for all its readers.
    let mayVanish: Bool
    let stop: () -> Void
    @Environment(Core.self) private var core

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.fill").font(.caption).foregroundStyle(Ink.error).symbolEffect(.pulse, isActive: take.on).accessibilityHidden(true)
            Text(length(take.ms)).font(.headline.monospacedDigit()).contentTransition(.numericText())
            if take.film == nil { Levels(take: take).frame(height: 30) } else {
                Text(take.locked ? "" : said("lift_to_lock")).font(.subheadline).foregroundStyle(Ink.faint).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
            }
            if take.locked {
                if mayVanish { OnceMark(on: take.once, about: take.film == nil ? "once_voice_about" : "once_about") { core.studio.mark(take, once: $0) }.disabled(!take.on) }
                Button(said("stop"), systemImage: "stop.fill", action: stop).labelStyle(.iconOnly).font(.title3).foregroundStyle(Ink.error).frame(width: 40, height: 48).transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, take.locked ? 8 : 18)
        .frame(minHeight: 48)
        .animation(.leap, value: take.locked)
        .awake()
    }
}

/// Where a recording is listened to, cut and sent or thrown away.
struct Reviewing: View {
    let review: Review
    let chat: Int64
    let mayVanish: Bool
    @Environment(Core.self) private var core
    @Environment(Player.self) private var player
    @Environment(Cinema.self) private var cinema

    var body: some View {
        let on = review.circle ? cinema.playing : player.playing == review.blob
        HStack(spacing: 8) {
            Button(said("discard"), systemImage: "trash") {
                player.stop()
                Task { await core.studio.discard(chat) }
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(Ink.error)
            .frame(width: 40, height: 48)
            if review.damaged {
                Text(said("damaged_record")).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Sounding(on: on, size: 36, pauses: review.circle) {
                    if review.circle { return cinema.toggle() }
                    if on { return player.stop() }
                    player.play(review.blob) { [blob = review.blob, span = review.span] in await core.ask { Sound.part(try $0.voice(blob: blob), span) } }
                }
                Trimmer(review: review, on: on) {
                    review.circle ? Double(cinema.ms) / Double(max(review.ms, 1)) : review.from + player.part * (review.to - review.from)
                } halt: {
                    if review.circle { cinema.pause() } else { player.stop() }
                }
                .frame(height: 36)
                Text(length(review.span.upperBound - review.span.lowerBound)).font(.subheadline.monospacedDigit()).fixedSize()
                if mayVanish { OnceMark(on: review.once, about: review.circle ? "once_about" : "once_voice_about") { core.studio.mark(chat, once: $0) } }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(minHeight: 48)
        // It is being sent as it was decided.
        .disabled(review.busy)
        .task(id: review.blob) { await review.load(core) }
        .onDisappear { if player.playing == review.blob { player.stop() } }
    }
}

/// The picture of a recording with two handles: what is outside them is cut off.
private struct Trimmer: View {
    let review: Review
    let on: Bool
    /// The place that is being played, in the whole of it.
    let part: () -> Double
    let halt: () -> Void

    var body: some View {
        GeometryReader { room in
            let wide = room.size.width
            ZStack(alignment: .leading) {
                Waves(bars: review.bars, on: on, part: part)
                    .mask(alignment: .leading) { chosen(wide, outside: 0.3) }
                handle(review.from, wide, room.size.height) { review.begin(at: $0) }
                handle(review.to, wide, room.size.height) { review.finish(at: $0) }
            }
            .coordinateSpace(.named("trim"))
        }
        .alike()
    }

    private func chosen(_ wide: Double, outside: Double) -> some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(outside)
            Color.black.frame(width: max((review.to - review.from) * wide, 0)).offset(x: review.from * wide)
        }
    }

    private func handle(_ part: Double, _ wide: Double, _ tall: Double, move: @escaping (Double) -> Void) -> some View {
        Capsule().fill(Ink.primary).frame(width: 4, height: tall)
            .frame(width: 32, height: tall)
            .contentShape(.rect)
            .offset(x: part * wide - 16)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("trim")).onChanged { drag in
                if on { halt() }
                move(drag.location.x / max(wide, 1))
            })
            .accessibilityElement()
            .accessibilityLabel(said("trim"))
            .accessibilityValue(length(Int64(part * Double(review.ms))))
            .accessibilityAdjustableAction { way in
                let step = Double(Take.shortest) / Double(max(review.ms, 1))
                if on { halt() }
                move(part + (way == .increment ? step : -step))
            }
    }
}

/// Turns «for one viewing» on and off.
struct OnceMark: View {
    let on: Bool
    /// What is said when it is turned on.
    let about: String
    let change: (Bool) -> Void
    @Environment(Core.self) private var core

    var body: some View {
        Button(said("once"), systemImage: "1.circle") {
            change(!on)
            if !on { core.say(said(about)) }
        }
        .labelStyle(.iconOnly)
        .symbolVariant(on ? .fill : .none)
        .symbolEffect(.bounce, value: on)
        .font(.title3)
        .foregroundStyle(on ? Ink.warm : Ink.faint)
        .frame(width: 36, height: 48)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: The round button

/// The round button at the end of the line. It stays the same one whatever it turns into: a finger may be lying on it.
struct Trigger: View {
    let sign: String
    let label: String
    let take: Take?
    /// The recording as it is this moment: a touch goes on with the closures it began with, and `take` was still nil then.
    let now: () -> Take?
    /// What a tap would do this moment.
    let means: () -> String
    let tap: () -> Void
    /// Begins to record under the finger; `false` — it cannot now. Without it the button is an ordinary one.
    var hold: (() -> Bool)?
    /// The finger went up, or something else took it away.
    let release: (After) -> Void
    /// The recording goes on without the finger.
    let lock: () -> Void
    @State private var lift = 0.0

    private static let lifted = 72.0

    var body: some View {
        let held = take.map { !$0.locked } ?? false
        let loud = Double(take?.levels.last ?? 0)
        Image(systemName: sign)
            .contentTransition(.symbolEffect(.replace))
            .font(.title3.weight(.bold))
            .foregroundStyle(take == nil ? Ink.onPrimary : Ink.onSignal)
            .frame(width: 48, height: 48)
            .glassEffect(.regular.tint(take == nil ? Ink.primary : Ink.signal).interactive(), in: Blob(.circle, .cookie7, part: take == nil ? 0 : 1))
            .scaleEffect((held ? 1.35 : 1) + loud * 0.16)
            .contentShape(.circle)
            .gesture(Touch(what: { means() }, tap: tap, hold: hold, moved: slide) { how in
                withAnimation(.leap) { lift = 0 }
                if now()?.locked != true { release(how) }
            })
            .overlay(alignment: .bottom) { if held { LockHint(lift: lift).offset(y: -72 - lift * 32).transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity)) } }
            .animation(.leap, value: take == nil)
            .animation(.leap, value: held)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: loud)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            // Nobody holds a finger on the screen with VoiceOver: there the recording runs by itself.
            .accessibilityAction { if let hold, take == nil { if hold() { lock() } } else { tap() } }
    }

    private func slide(_ up: Double) {
        guard let take = now(), !take.locked else { return }
        lift = min(max(up / Self.lifted, 0), 1)
        guard lift == 1 else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        lift = 0
        lock()
    }
}

/// A tap, or a finger that stays. One recognizer for both, or the end of a long touch would be a tap as well.
private struct Touch: UIGestureRecognizerRepresentable {
    /// What the button means. Between a finger going down and up it may turn into another one: that was not what was tapped.
    let what: () -> String
    let tap: () -> Void
    let hold: (() -> Bool)?
    let moved: (Double) -> Void
    let ended: (After) -> Void

    final class Finger {
        var (from, at, what) = (0.0, 0.0, "")
        var (waiting, holds): (Task<Void, Never>?, Bool) = (nil, false)
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Finger { Finger() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let touch = UILongPressGestureRecognizer()
        (touch.minimumPressDuration, touch.allowableMovement) = (0, .greatestFiniteMagnitude)
        return touch
    }

    func handleUIGestureRecognizerAction(_ touch: UILongPressGestureRecognizer, context: Context) {
        let finger = context.coordinator
        switch touch.state {
        case .began:
            // By the window: with the keyboard gone the button itself moves.
            (finger.from, finger.what, finger.holds) = (touch.location(in: nil).y, what(), false)
            finger.at = finger.from
            finger.waiting = hold.map { hold in
                Task {
                    guard (try? await Task.sleep(for: .milliseconds(200))) != nil, !Task.isCancelled, finger.what == what() else { return }
                    // Whatever comes of it, that was no tap.
                    finger.what = ""
                    guard hold() else { return }
                    finger.holds = true
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    // It may have gone up already and rest there.
                    moved(finger.from - finger.at)
                }
            }
        case .changed:
            finger.at = touch.location(in: nil).y
            if finger.holds { moved(finger.from - finger.at) }
        case .ended:
            finger.waiting?.cancel()
            let inside = touch.view.map { $0.bounds.insetBy(dx: -24, dy: -24).contains(touch.location(in: $0)) } ?? false
            if finger.holds { ended(.send) } else if inside, finger.what == what() { tap() }
        case .cancelled, .failed:
            finger.waiting?.cancel()
            if finger.holds { ended(.keep) }
        default: break
        }
    }
}

/// Shows where to move the finger so that the recording goes on without it.
private struct LockHint: View {
    let lift: Double

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: lift > 0.7 ? "lock.fill" : "lock.open.fill").contentTransition(.symbolEffect(.replace)).foregroundStyle(lift > 0.7 ? Ink.signal : Color.primary)
            Image(systemName: "chevron.up").font(.caption.weight(.bold)).foregroundStyle(Ink.faint)
        }
        .frame(width: 44, height: 72)
        .glassEffect(.regular, in: .capsule)
        .accessibilityHidden(true)
    }
}

// MARK: For one hearing

/// The only time a one-time voice is heard. It plays at once, and when it is over there is nothing left to come back to.
struct Listening: View {
    let page: Page
    @Environment(Core.self) private var core
    @Environment(Player.self) private var player
    @State private var bars = [Float](repeating: 0, count: 36)
    @State private var heard: (blob: Int64, sound: Data)?

    var body: some View {
        let on = player.playing != nil
        VStack(spacing: 24) {
            Waves(bars: bars, on: on) { player.part }.frame(maxWidth: 420).frame(height: 96)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let whole = Double(heard.map { Sound.ms($0.sound) } ?? 0)
                Text(length(Int64(whole * (1 - (on ? player.part : 0))))).font(.title.monospacedDigit())
            }
            // A call or the headphones have broken it off: that is not listening, and it cannot be opened again.
            if heard != nil, !on, !player.ended { Sounding(on: false, size: 64, act: play).transition(.scale.combined(with: .opacity)) }
        }
        .padding(32)
        .animation(.leap, value: on)
        .task {
            player.stop()
            // That of the voice before says nothing of this one.
            player.ended = false
            let breaks = player.breaks
            // There is no second time: it stays closed while there is a call and nothing would be heard.
            guard await Player.ready() else {
                core.say(said("no_sound"))
                return core.leave(page)
            }
            guard let blob = await core.view(page),
                let (sound, drawn) = await core.ask({ s in
                    let sound = try s.voice(blob: blob)
                    return (sound, Sound.waves(sound))
                }), !Task.isCancelled
            else {
                // The music of another program may go on, if nothing of ours has begun meanwhile.
                if player.playing == nil, core.studio.take == nil { Player.quiet() }
                return core.leave(page)
            }
            (bars, heard) = (drawn, (blob, sound))
            // Broken off before it began, or behind the curtain, it waits for the person: it cannot be opened again.
            if player.breaks == breaks, !core.closed { play() }
        }
        .onChange(of: player.ended) { if player.ended { core.leave(page) } }
        .onDisappear {
            player.stop()
            // Broken off before it began, it has taken the sound of the phone and played nothing.
            if core.studio.take == nil { Player.quiet() }
        }
    }

    private func play() {
        guard let heard else { return }
        player.play(heard.blob) { heard.sound }
    }
}

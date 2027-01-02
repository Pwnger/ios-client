import AVFoundation
import CoreImage
import Synchronization
import SwiftUI

/// A finished picture, which nobody changes any more.
nonisolated struct Still: @unchecked Sendable { let picture: CVPixelBuffer }

/// A place for moving pictures: shows the last one it was given, or a part of it.
final class Pane: UIView {
    /// While it is shown, its memory must not go to the next one.
    private var shown: CVPixelBuffer?

    func show(_ picture: CVPixelBuffer?, _ part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) {
        shown = picture
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsGravity = .resizeAspectFill
        layer.contentsRect = part
        layer.contents = picture.flatMap { CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }
        CATransaction.commit()
    }

    /// The two cameras of a tall frame.
    static let main = CGRect(x: 0, y: 0, width: 1, height: Double(Round.side) / Double(Round.tall))
    static let second = main.offsetBy(dx: 0, dy: main.height)
}

struct Paned: UIViewRepresentable {
    let pane: Pane

    func makeUIView(context: Context) -> Pane { pane }
    func updateUIView(_ pane: Pane, context: Context) {}
}

/// Films a circle with one camera or with both at once.
@MainActor @Observable
final class Filmer: Filming {
    /// Which camera is the main one.
    private(set) var front = true
    /// Both are on.
    private(set) var both = false
    /// There is another one to change to.
    private(set) var flips = false
    /// This phone can use both at once.
    private(set) var paired = false
    @ObservationIgnored let main = Pane()
    @ObservationIgnored let second = Pane()
    @ObservationIgnored private let rig = Rig()
    @ObservationIgnored private var over = false

    /// The machines of the tests have no cameras, and there nobody has to allow anything.
    private static var pretends: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["PWNGER_CAMERA"] != nil
        #else
        false
        #endif
    }

    static var allowed: Bool { pretends || AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    static func ask() async -> Bool { if pretends { true } else { await AVCaptureDevice.requestAccess(for: .video) } }

    func run(_ write: @escaping @Sendable (Int64, Data) throws -> Void, _ step: @escaping @MainActor (Int64) -> Void) async -> Filmed? {
        guard !over else { return nil }
        let found = await rig.begin(write) { [weak self] drawn in Task { @MainActor in self?.show(drawn.picture) } }
        guard let found else {
            // What it had switched on by then is let go.
            _ = await rig.end()
            return nil
        }
        (front, flips, paired) = (found.front, found.flips, found.paired)
        var (ms, moved) = (Int64(0), ContinuousClock.now)
        while !over, !rig.ended, ms < Round.longest {
            try? await Task.sleep(for: .milliseconds(33))
            if rig.ms != ms {
                (ms, moved) = (rig.ms, .now)
                step(ms)
            } else if ContinuousClock.now - moved > .seconds(ms > 0 ? 5 : 10) {
                // The camera shows nothing, or nothing more: nothing else would end it.
                rig.halt()
            }
        }
        over = true
        return await rig.end()
    }

    func stop() { over = true }

    func flip() {
        front.toggle()
        rig.look(front, both)
    }

    func pair() {
        both.toggle()
        rig.look(front, both)
    }

    private func show(_ picture: CVPixelBuffer) {
        main.show(picture, paired ? Pane.main : CGRect(x: 0, y: 0, width: 1, height: 1))
        if both { second.show(picture, Pane.second) }
    }
}

/// The cameras and the microphone, and the film that is made of what they see and hear.
nonisolated private final class Rig: NSObject, @unchecked Sendable {
    private struct Camera {
        let front: Bool
        let input: AVCaptureDeviceInput
        /// How the phone is held.
        let level: AVCaptureDevice.RotationCoordinator
        var wire: AVCaptureConnection?
        var watch: NSKeyValueObservation?
    }

    // The cameras are ruled from here. Stopping them waits for the pictures on their way, so those are taken on another queue.
    private let desk = DispatchQueue(label: "film.cameras", qos: .userInteractive)
    private var session: AVCaptureSession?
    private var cameras: [Camera] = []
    private var watching: [any NSObjectProtocol] = []
    /// The camera that was asked for last.
    private var facing = true

    // And this is touched there, or before the first picture.
    private let queue = DispatchQueue(label: "film", qos: .userInteractive)
    private var film: Strip?
    private var show: @Sendable (Still) -> Void = { _ in }
    private var (front, second, paired) = (true, false, false)
    /// The last picture of the second camera.
    private var other: CVPixelBuffer?
    /// The second camera is somewhere in the film.
    private var both = false
    private var began: CMTime?
    private var last: Int64 = -1
    private var mill: Mill?
    private var heard = false
    private var failed = false

    private let time = Atomic<Int64>(0)
    private let over = Atomic<Bool>(false)
    /// How long the film is by now.
    var ms: Int64 { time.load(ordering: .relaxed) }
    /// The system or the database has put an end to it.
    var ended: Bool { over.load(ordering: .relaxed) }

    func begin(_ write: @escaping @Sendable (Int64, Data) throws -> Void, _ show: @escaping @Sendable (Still) -> Void) async -> (front: Bool, flips: Bool, paired: Bool)? {
        await withCheckedContinuation { done in
            desk.async {
                self.show = show
                done.resume(returning: self.open(Reel(write)))
            }
        }
    }

    private func open(_ reel: Reel) -> (front: Bool, flips: Bool, paired: Bool)? {
        #if DEBUG
        if let kind = ProcessInfo.processInfo.environment["PWNGER_CAMERA"] { return pretend(reel, two: kind == "two") }
        #endif
        let found = [true, false].compactMap { front in
            // Some iPads have only a wide one in front.
            [.builtInWideAngleCamera, .builtInUltraWideCamera].lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: front ? .front : .back) }.first
                .flatMap { try? AVCaptureDeviceInput(device: $0) }
                .map { Camera(front: front, input: $0, level: .init(device: $0.device, previewLayer: nil)) }
        }
        guard let first = found.first, let ear = AVCaptureDevice.default(for: .audio).flatMap({ try? AVCaptureDeviceInput(device: $0) }) else { return nil }
        (cameras, front, facing) = (found, first.front, first.front)
        paired = found.count == 2 && AVCaptureMultiCamSession.isMultiCamSupported && join(ear)
        guard paired || single(ear), let session, start(reel) else { return nil }
        // A call, another program over this one, or the camera itself has given up.
        watching = [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: session, queue: nil) { [weak self] _ in self?.over.store(true, ordering: .relaxed) }
        }
        for i in cameras.indices {
            cameras[i].watch = cameras[i].level.observe(\.videoRotationAngleForHorizonLevelCapture) { [weak self] _, _ in
                guard let self else { return }
                desk.async { self.turn() }
            }
        }
        turn()
        // What sounded before gives the sound back first, or that would take it away from us.
        Player.settle()
        session.startRunning()
        guard session.isRunning else { return nil }
        return (front, found.count > 1, paired)
    }

    private func start(_ reel: Reel) -> Bool {
        // Two pictures are compressed once more when they are put together.
        film = try? Strip(reel, width: Round.side, height: paired ? Round.tall : Round.side, rate: paired ? 4_000_000 : Round.rate, live: true)
        return film != nil
    }

    private func eye() -> AVCaptureVideoDataOutput {
        let eye = AVCaptureVideoDataOutput()
        eye.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        eye.setSampleBufferDelegate(self, queue: queue)
        return eye
    }

    private func listen(_ session: AVCaptureSession, _ ear: AVCaptureDeviceInput) -> Bool {
        let out = AVCaptureAudioDataOutput()
        guard session.canAddInput(ear), session.canAddOutput(out) else { return false }
        session.addInput(ear)
        session.addOutput(out)
        out.setSampleBufferDelegate(self, queue: queue)
        return true
    }

    /// Both cameras in one session. `false` — this phone cannot do that after all.
    private func join(_ ear: AVCaptureDeviceInput) -> Bool {
        let new = AVCaptureMultiCamSession()
        new.beginConfiguration()
        var wires: [AVCaptureConnection] = []
        for camera in cameras {
            let (device, out) = (camera.input.device, eye())
            // The smallest that is enough for a circle.
            let plain = device.formats.filter {
                let (size, rates) = ($0.formatDescription.dimensions, $0.videoSupportedFrameRateRanges)
                return $0.isMultiCamSupported && min(size.width, size.height) >= Round.side && rates.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
            }.min { Int($0.formatDescription.dimensions.width) * Int($0.formatDescription.dimensions.height) < Int($1.formatDescription.dimensions.width) * Int($1.formatDescription.dimensions.height) }
            guard let plain, new.canAddInput(camera.input), new.canAddOutput(out), (try? device.lockForConfiguration()) != nil else { return false }
            new.addInputWithNoConnections(camera.input)
            new.addOutputWithNoConnections(out)
            device.activeFormat = plain
            (device.activeVideoMinFrameDuration, device.activeVideoMaxFrameDuration) = (CMTime(value: 1, timescale: 30), CMTime(value: 1, timescale: 30))
            device.unlockForConfiguration()
            let wire = AVCaptureConnection(inputPorts: camera.input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position), output: out)
            guard new.canAddConnection(wire) else { return false }
            new.addConnection(wire)
            // The other one sleeps until it is asked for.
            wire.isEnabled = camera.front == facing
            wires.append(wire)
        }
        guard listen(new, ear) else { return false }
        new.commitConfiguration()
        guard new.hardwareCost <= 1 else { return false }
        for (i, wire) in wires.enumerated() { cameras[i].wire = wire }
        session = new
        return true
    }

    private func single(_ ear: AVCaptureDeviceInput) -> Bool {
        let (new, out) = (AVCaptureSession(), eye())
        new.beginConfiguration()
        new.sessionPreset = .vga640x480
        guard let camera = cameras.firstIndex(where: { $0.front == facing }), new.canAddInput(cameras[camera].input), new.canAddOutput(out) else { return false }
        new.addInput(cameras[camera].input)
        new.addOutput(out)
        guard listen(new, ear) else { return false }
        new.commitConfiguration()
        cameras[camera].wire = out.connection(with: .video)
        session = new
        return true
    }

    /// The picture stands upright however the phone is held, and the other person sees us as we are and not as in a mirror.
    private func turn() {
        for camera in cameras {
            guard let wire = camera.wire else { continue }
            let angle = camera.level.videoRotationAngleForHorizonLevelCapture
            if wire.isVideoRotationAngleSupported(angle) { wire.videoRotationAngle = angle }
            if wire.isVideoMirroringSupported { (wire.automaticallyAdjustsVideoMirroring, wire.isVideoMirrored) = (false, false) }
        }
    }

    /// Which camera is the main one, and whether the other one is on too.
    func look(_ front: Bool, _ both: Bool) {
        desk.async { [self] in
            let (changed, two) = (front != facing, both && paired)
            facing = front
            queue.async { [self] in (self.front, second, other) = (front, two, nil) }
            guard let session else { return }
            if paired {
                for camera in cameras { camera.wire?.isEnabled = camera.front == front || two }
            } else if changed, let old = cameras.firstIndex(where: { $0.front != front }), let new = cameras.firstIndex(where: { $0.front == front }) {
                let out = session.outputs.first { $0 is AVCaptureVideoDataOutput }
                session.beginConfiguration()
                session.removeInput(cameras[old].input)
                if session.canAddInput(cameras[new].input) { session.addInput(cameras[new].input) } else { over.store(true, ordering: .relaxed) }
                (cameras[old].wire, cameras[new].wire) = (nil, out?.connection(with: .video))
                turn()
                session.commitConfiguration()
            }
        }
    }

    private func see(_ picture: CVPixelBuffer, front: Bool, at now: CMTime) {
        guard let film, !failed, !ended else { return }
        guard front == self.front else { return other = picture }
        let began = began ?? now
        self.began = began
        let at = CMTimeConvertScale(now - began, timescale: CMTimeScale(Reel.Side.picture.scale), method: .default).value
        guard at > last else { return }
        last = at
        do {
            try autoreleasepool {
                let main = CIImage(cvPixelBuffer: picture).round
                let small = second ? other.map { CIImage(cvPixelBuffer: $0).round } : nil
                if small != nil { both = true }
                show(Still(picture: try film.add(paired ? .stacked(main, small) : main, at: at)))
            }
            time.store(max(at * 1000 / Reel.Side.picture.scale, 1), ordering: .relaxed)
        } catch {
            fail()
        }
    }

    private func hear(_ sample: CMSampleBuffer) {
        // Before the first picture there is nothing to put the sound to.
        guard let began, let film, !failed, !ended, let format = sample.formatDescription else { return }
        let (theirs, count, rate) = (AVAudioFormat(cmAudioFormatDescription: format), sample.numSamples, Reel.Side.sound.scale)
        if mill?.theirs != theirs { mill = Mill(from: theirs, rate: Double(rate)) }
        guard let room = AVAudioPCMBuffer(pcmFormat: theirs, frameCapacity: AVAudioFrameCount(count)) else { return }
        room.frameLength = AVAudioFrameCount(count)
        guard (try? sample.copyPCMData(fromRange: 0..<count, into: room.mutableAudioBufferList)) != nil, let sound = mill?.grind(room) else { return }
        let late = CMTimeConvertScale(sample.presentationTimeStamp - began, timescale: CMTimeScale(rate), method: .default).value
        listen(to: sound, late: late, film)
    }

    /// The first piece may have begun before the first picture.
    private func listen(to sound: Data, late: Int64, _ film: Strip) {
        let sound = heard ? sound : Data(sound.dropFirst(Int(max(-late, 0)) * 2))
        guard !sound.isEmpty else { return }
        heard = true
        do { try film.add(sound: sound, late: max(late, 0)) } catch { fail() }
    }

    private func fail() {
        failed = true
        halt()
    }

    /// Not by the person: what there is waits for a look.
    func halt() { over.store(true, ordering: .relaxed) }

    /// `nil` — there is no film. What was filmed before something went wrong stays.
    func end() async -> Filmed? {
        await withCheckedContinuation { done in
            desk.async { [self] in
                let cut = over.exchange(true, ordering: .relaxed)
                watching.forEach(NotificationCenter.default.removeObserver)
                if let session {
                    session.stopRunning()
                    Player.quiet()
                }
                (watching, cameras, session) = ([], [], nil)
                queue.async { [self] in
                    other = nil
                    guard began != nil, let film else { return done.resume(returning: nil) }
                    self.film = nil
                    do { try film.finish() } catch { failed = true }
                    done.resume(returning: (try? film.close(both: both)).map { Filmed(ms: $0, both: both, whole: !failed && !cut) })
                }
            }
        }
    }

    #if DEBUG
    /// The machines of the tests have no cameras: two discs go round on coloured grounds, and a low tone sounds.
    private func pretend(_ reel: Reel, two: Bool) -> (front: Bool, flips: Bool, paired: Bool)? {
        paired = two
        guard start(reel) else { return nil }
        queue.async { self.show30(0) }
        return (front, true, two)
    }

    private func show30(_ i: Int) {
        guard !ended else { return }
        for front in [!front, front] where front == self.front || second {
            var room: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()] as CFDictionary, &room)
            let (turn, disc) = (Double(i) / 20 * (front ? 1 : -1), CIFilter(name: "CIRadialGradient"))
            disc?.setValue(CIVector(x: 320 + 130 * cos(turn), y: 240 + 130 * sin(turn)), forKey: "inputCenter")
            disc?.setValue(60, forKey: "inputRadius0")
            disc?.setValue(62, forKey: "inputRadius1")
            disc?.setValue(front ? CIColor(red: 1, green: 0.69, blue: 0.54) : CIColor(red: 0.95, green: 0.8, blue: 0.36), forKey: "inputColor0")
            disc?.setValue(front ? CIColor(red: 0.05, green: 0.35, blue: 0.32) : CIColor(red: 0.2, green: 0.24, blue: 0.5), forKey: "inputColor1")
            guard let room, let drawn = disc?.outputImage else { continue }
            painter.render(drawn, to: room)
            see(room, front: front, at: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        let sound = (0..<1470).map { Int16(6000 * sin(Double(i * 1470 + $0) / 44_100 * 1400)) }
        if let film { listen(to: sound.withUnsafeBytes { Data($0) }, late: 0, film) }
        queue.asyncAfter(deadline: .now() + 1.0 / 30) { self.show30(i + 1) }
    }
    #endif
}

extension Rig: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from wire: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput { return hear(sample) }
        if let picture = sample.imageBuffer { see(picture, front: wire.inputPorts.first?.sourceDevicePosition == .front, at: sample.presentationTimeStamp) }
    }
}

extension Core {
    /// Whether the microphone may be used, and the camera for a circle. The first time the system asks for it, and the person comes back after that.
    func mayRecord(circle: Bool) -> Bool {
        if AVAudioApplication.shared.recordPermission == .granted, !circle || Filmer.allowed { return true }
        Task {
            let missing = if await !AVAudioApplication.requestRecordPermission() { "no_mic" } else if circle, await !Filmer.ask() { "no_camera" } else { "" }
            // The dialog of the system still covers us for a moment.
            if !missing.isEmpty { await sayOnReturn(said(missing), since: logins, aloud: false) }
        }
        return false
    }
}

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Synchronization
import UIKit
import VideoToolbox

/// The chips that compress and decompress have refused.
nonisolated struct Jam: Error { var status: OSStatus = -1 }

/// Draws pictures. One for all: each of them keeps programs for the graphics.
nonisolated let painter = CIContext(options: [.cacheIntermediates: false])

nonisolated private let colors = CGColorSpace(name: CGColorSpace.itur_709)!

/// A film that is being made: what it is given is compressed and goes into the file at once.
/// One thread at a time uses it. Only the encoder answers on a thread of its own, and what it brings waits under a lock.
nonisolated final class Strip: @unchecked Sendable {
    private struct Pressed {
        let data: Data
        let at: Int64
        let key: Bool
        let config: Data?
    }

    /// Of the sound, which is the same in all films.
    static let sound = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Reel.Side.sound.scale), channels: 1, interleaved: true)!

    let width: Int
    let height: Int
    private let reel: Reel
    private let press: VTCompressionSession
    private let voice: AVAudioConverter
    private let ready = Mutex<(all: [Pressed], status: OSStatus)>(([], noErr))
    /// The sound that the converter is about to take.
    private var next: AVAudioPCMBuffer?
    /// When the sound begins, and how many packets of it there are.
    private var heard: (from: Int64, count: Int64)?
    /// So many samples of it have come.
    private var taken: Int64 = 0

    /// `live` — it is being filmed right now, and nothing may wait.
    init(_ reel: Reel, width: Int, height: Int, rate: Int, live: Bool = false) throws {
        (self.reel, self.width, self.height) = (reel, width, height)
        var made: VTCompressionSession?
        let room: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](), kCVPixelBufferMetalCompatibilityKey: true,
        ]
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: room as CFDictionary,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard let made else { throw Jam(status: status) }
        press = made
        let how: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: live,
            // Every phone plays it.
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_Main_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_AverageBitRate: rate,
            // In bytes: no second may have half as much again.
            kVTCompressionPropertyKey_DataRateLimits: [rate * 3 / 16, 1],
            kVTCompressionPropertyKey_ExpectedFrameRate: 30,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: live ? 1 : 2,
            kVTCompressionPropertyKey_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        // What an encoder does not know it leaves out, and the film is still one.
        VTSessionSetProperties(made, propertyDictionary: how as CFDictionary)
        var aac = AudioStreamBasicDescription()
        (aac.mSampleRate, aac.mFormatID, aac.mFramesPerPacket, aac.mChannelsPerFrame) = (Self.sound.sampleRate, kAudioFormatMPEG4AAC, UInt32(Reel.packet), 1)
        guard let format = AVAudioFormat(streamDescription: &aac), let voice = AVAudioConverter(from: Self.sound, to: format) else {
            VTCompressionSessionInvalidate(made)
            throw Jam()
        }
        voice.bitRate = Quality.sound
        self.voice = voice
        // Before the first sample comes what the decoder needs to get going.
        reel.skip = voice.primeInfo.leadingFrames > 0 ? Int64(voice.primeInfo.leadingFrames) : 2112
    }

    deinit { VTCompressionSessionInvalidate(press) }

    /// Draws a picture as the next one and compresses it. `at` is counted in ticks of the picture.
    @discardableResult
    func add(_ picture: CIImage, at: Int64) throws -> CVPixelBuffer {
        var room: CVPixelBuffer?
        if let pool = VTCompressionSessionGetPixelBufferPool(press) { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &room) }
        // Without the pool the encoder has been taken away from us.
        guard let room else { throw Jam(status: kVTInvalidSessionErr) }
        painter.render(picture, to: room, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: colors)
        let status = VTCompressionSessionEncodeFrame(
            press, imageBuffer: room, presentationTimeStamp: CMTime(value: at, timescale: CMTimeScale(Reel.Side.picture.scale)), duration: .invalid, frameProperties: nil, infoFlagsOut: nil
        ) { [weak self] status, _, sample in self?.take(status, sample) }
        guard status == noErr else { throw Jam(status: status) }
        try drain()
        return room
    }

    private func take(_ status: OSStatus, _ sample: CMSampleBuffer?) {
        guard status == noErr else { return ready.withLock { $0.status = status } }
        // It may leave a picture out.
        guard let sample, let data = try? sample.dataBuffer?.dataBytes() else { return }
        let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let atoms = sample.formatDescription.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) } as? [String: Any]
        let new = Pressed(data: data, at: sample.presentationTimeStamp.value, key: notes?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true, config: atoms?["avcC"] as? Data)
        ready.withLock { $0.all.append(new) }
    }

    private func drain() throws {
        let now = ready.withLock { ready in
            let now = ready
            ready.all = []
            return now
        }
        for one in now.all {
            if let config = one.config { reel.shape(width: width, height: height, config: config) }
            try reel.add(one.data, at: one.at, key: one.key, to: .picture)
        }
        guard now.status == noErr else { throw Jam(status: now.status) }
    }

    /// Sound in our format. `late` — so many samples after the first picture it began. A hole in it is filled: headphones were taken
    /// out, or the camera was turned over, and what comes after it must not run ahead of the lips.
    func add(sound: Data, late: Int64) throws {
        if let from = heard?.from {
            while late - from - taken > 882 { try take(Data(count: Int(min(late - from - taken, 44_100)) * 2), late) }
        }
        try take(sound, late)
    }

    private func take(_ sound: Data, _ late: Int64) throws {
        let count = sound.count / 2
        guard count > 0, let room = AVAudioPCMBuffer(pcmFormat: Self.sound, frameCapacity: AVAudioFrameCount(count)), let into = room.int16ChannelData else { return }
        room.frameLength = AVAudioFrameCount(count)
        sound.copyBytes(to: UnsafeMutableRawBufferPointer(start: into[0], count: count * 2))
        if heard == nil { heard = (late, 0) }
        taken += Int64(count)
        try grind(room)
    }

    private func grind(_ new: AVAudioPCMBuffer?) throws {
        next = new
        let last = new == nil
        while true {
            let out = AVAudioCompressedBuffer(format: voice.outputFormat, packetCapacity: 16, maximumPacketSize: voice.maximumOutputPacketSize)
            let how = voice.convert(to: out, error: nil) { _, status in
                let now = self.next
                self.next = nil
                status.pointee = now != nil ? .haveData : last ? .endOfStream : .noDataNow
                return now
            }
            guard how != .error else { throw Jam() }
            if let places = out.packetDescriptions {
                for i in 0..<Int(out.packetCount) {
                    let place = places[i]
                    try put(Data(bytes: out.data + Int(place.mStartOffset), count: Int(place.mDataByteSize)))
                }
            }
            if how != .haveData || out.packetCount == 0 { return }
        }
    }

    private func put(_ sound: Data) throws {
        let (from, count) = heard ?? (0, 0)
        try reel.add(sound, at: from + count * Reel.packet, to: .sound)
        heard = (from, count + 1)
    }

    /// Sound that is compressed already, and how much at its beginning is not to be heard, or below zero how late it begins.
    func copy(sound: [Data], skip: Int64) throws {
        reel.skip = max(skip, 0)
        for (i, packet) in sound.enumerated() { try reel.add(packet, at: max(-skip, 0) + Int64(i) * Reel.packet, to: .sound) }
    }

    /// The sound and the pictures that are still on their way.
    func finish() throws {
        if heard != nil { try grind(nil) }
        let status = VTCompressionSessionCompleteFrames(press, untilPresentationTimeStamp: .invalid)
        guard status == noErr else { throw Jam(status: status) }
        try drain()
    }

    /// Ends the file. How long the film has become.
    func close(both: Bool = false, until end: Int64 = 0) throws -> Int64 {
        reel.both = both
        guard let ms = try reel.close(until: end) else { throw Unread() }
        return ms
    }
}

// MARK: Both cameras in one picture

nonisolated extension CIImage {
    /// The square in the middle, as wide as a circle.
    var round: CIImage {
        let side = min(extent.width, extent.height)
        return part(CGRect(x: extent.midX - side / 2, y: extent.midY - side / 2, width: side, height: side), side: Double(Round.side))
    }

    /// A part of it in the corner of the picture, this wide.
    fileprivate func part(_ place: CGRect, side: Double) -> CIImage {
        cropped(to: place).transformed(by: CGAffineTransform(translationX: -place.minX, y: -place.minY)).transformed(by: CGAffineTransform(scaleX: side / place.width, y: side / place.height))
            // Only whole points: a half of one at the edge would be a dark line.
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side).integral)
    }

    private static func disc(_ x: Double, _ y: Double, _ radius: Double) -> CIImage {
        let disc = CIFilter.radialGradient()
        (disc.center, disc.radius0, disc.radius1) = (CGPoint(x: x, y: y), Float(radius - 0.7), Float(radius + 0.7))
        (disc.color0, disc.color1) = (.white, .clear)
        return (disc.outputImage ?? .empty()).cropped(to: CGRect(x: x - radius - 2, y: y - radius - 2, width: 2 * radius + 4, height: 2 * radius + 4))
    }

    /// A tall frame of a circle: the second camera comes into its round window with a white edge. The heights are counted from below.
    func folded(_ spot: Inset, second: Bool) -> CIImage {
        let side = Double(Round.side)
        let main = part(CGRect(x: 0, y: side + Double(Round.band), width: side, height: side), side: side)
        guard second else { return main }
        let (x, y, radius) = (spot.x * side, (1 - spot.y) * side, spot.half * side)
        let small = part(CGRect(x: 0, y: Double(Round.band), width: side, height: side), side: 2 * radius).transformed(by: CGAffineTransform(translationX: x - radius, y: y - radius))
        let cut = CIFilter.blendWithAlphaMask()
        (cut.inputImage, cut.maskImage, cut.backgroundImage) = (small, Self.disc(x, y, radius * (1 - 1 / 32)), Self.disc(x, y, radius))
        return (cut.outputImage ?? small).composited(over: main).cropped(to: main.extent)
    }

    /// A tall frame out of both cameras.
    static func stacked(_ main: CIImage, _ second: CIImage?) -> CIImage {
        let (side, band) = (Double(Round.side), Double(Round.band))
        let strip = CIImage(color: second == nil ? .black : .white).cropped(to: CGRect(x: 0, y: 0, width: side, height: band))
        let below = second.map { $0.transformed(by: CGAffineTransform(translationX: 0, y: band)) } ?? CIImage(color: .black).cropped(to: CGRect(x: 0, y: band, width: side, height: side))
        return main.transformed(by: CGAffineTransform(translationX: 0, y: side + band)).composited(over: below).composited(over: strip)
    }
}

nonisolated extension CVPixelBuffer {
    /// Whether the second camera is on in this tall frame: the strip at the bottom says so.
    var second: Bool {
        guard CVPixelBufferLockBaseAddress(self, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(self, .readOnly) }
        // The brightness is the whole of a grey point, or the first of its parts.
        let flat = CVPixelBufferIsPlanar(self)
        guard let start = flat ? CVPixelBufferGetBaseAddressOfPlane(self, 0) : CVPixelBufferGetBaseAddress(self) else { return false }
        let wide = flat ? CVPixelBufferGetBytesPerRowOfPlane(self, 0) : CVPixelBufferGetBytesPerRow(self)
        let at = (CVPixelBufferGetHeight(self) - Round.band / 2) * wide + CVPixelBufferGetWidth(self) / 2 * (flat ? 1 : 4)
        return start.load(fromByteOffset: at, as: UInt8.self) >= 128
    }
}

// MARK: A film out of another one

/// Turns the packets of our own films into pictures again.
nonisolated private final class Opener {
    private let format: CMFormatDescription
    private let session: VTDecompressionSession

    init(_ film: Footage) throws {
        var format: CMFormatDescription?
        let atoms = [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: ["avcC": film.config]]
        var status = CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: kCMVideoCodecType_H264, width: Int32(film.width), height: Int32(film.height), extensions: atoms as CFDictionary, formatDescriptionOut: &format)
        guard let format else { throw Jam(status: status) }
        var made: VTDecompressionSession?
        let room: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](), kCVPixelBufferMetalCompatibilityKey: true,
        ]
        status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: room as CFDictionary, outputCallback: nil, decompressionSessionOut: &made)
        guard let made else { throw Jam(status: status) }
        (self.format, session) = (format, made)
    }

    deinit { VTDecompressionSessionInvalidate(session) }

    private final class Found: @unchecked Sendable { var (image, status): (CVPixelBuffer?, OSStatus) = (nil, noErr) }

    func open(_ packet: Data) throws -> CVPixelBuffer {
        let block = try CMBlockBuffer(length: packet.count, flags: .assureMemoryNow)
        try packet.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let sample = try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1, sampleTimings: [], sampleSizes: [packet.count])
        let found = Found()
        // Without the flag for it nothing is put off: the answer comes before this call ends.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in (found.image, found.status) = (image, status) }
        guard let image = found.image else { throw Jam(status: status == noErr ? found.status : status) }
        return image
    }
}

nonisolated private final class Answer<T>: @unchecked Sendable { var got: Result<T, any Error>? }

/// Waits on a thread of ours for what the system does only by and by. Never on the main thread.
nonisolated private func hold<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let (gate, answer) = (DispatchSemaphore(value: 0), Answer<T>())
    Task.detached(priority: .userInitiated) {
        do { answer.got = .success(try await work()) } catch { answer.got = .failure(error) }
        gate.signal()
    }
    gate.wait()
    guard let got = answer.got else { throw Unread() }
    return try got.get()
}

/// Reads a chosen film of any kind, its pictures and its sound each in their order. One thread at a time uses it.
nonisolated private final class Spool: @unchecked Sendable {
    private typealias Way = AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>

    private let reader: AVAssetReader
    private let pictures: Way
    private let sounds: Way?

    init(_ film: AVAsset, _ span: CMTimeRange, _ picture: AVAssetTrack, _ sound: AVAssetTrack?) throws {
        let reader = try AVAssetReader(asset: film)
        reader.timeRange = span
        // Ten bits: many phones film more light than we can show, and it is brought down when it is drawn.
        pictures = reader.outputProvider(for: AVAssetReaderTrackOutput(track: picture, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]))
        let heard = sound.map {
            AVAssetReaderTrackOutput(track: $0, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Strip.sound.sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
        }
        // A sound that nobody here understands is left out.
        sounds = heard.flatMap { reader.canAdd($0) ? reader.outputProvider(for: $0) : nil }
        self.reader = reader
        try reader.start()
    }

    deinit { reader.cancelReading() }

    func picture() throws -> (image: CVReadOnlyPixelBuffer, at: CMTime)? {
        try hold { [self] in
            while let next = try await pictures.next() { if case .pixelBuffer(let image) = next.content { return (image, next.presentationTimeStamp) } }
            return nil
        }
    }

    func sound() throws -> (data: Data, at: CMTime)? {
        try hold { [self] in
            while let next = try await sounds?.next() { if case .dataBuffer(let block) = next.content { return (Data(block), next.presentationTimeStamp) } }
            return nil
        }
    }
}

nonisolated enum Press {
    /// Makes a film anew into a file of the database. `step` hears how far it is and says whether to go on; `nil` — it was given up.
    static func make(_ s: Session, _ order: Order, _ blob: Int64, _ step: (Double) -> Bool) throws -> (width: Int, height: Int, ms: Int64)? {
        for _ in 0..<5 {
            do {
                switch order.from {
                case .ours(let from, let film): return try fold(s, from, film, order, blob, step)
                case .file(let file): return try shrink(s, file, order, blob, step)
                }
            } catch let trouble where trouble is Jam || (trouble as? AVError)?.code == .operationInterrupted {
                // The system takes the chips away from a program that leaves the screen. Back on it, we begin once more.
                while try !hold({ await UIApplication.shared.applicationState == .active }) {
                    guard step(0) else { return nil }
                    Thread.sleep(forTimeInterval: 0.3)
                }
                try s.cutFile(blob: blob, size: 0)
            } catch let trouble where trouble is Trouble {
                throw trouble
            } catch {
                throw Unread()
            }
        }
        throw Unread()
    }

    private static func reel(_ s: Session, _ blob: Int64) -> Reel { Reel { try s.writeFile(blob: blob, at: $0, data: $1) } }

    /// A part of a circle of ours, both of its cameras in one picture. The sound stays as it is.
    private static func fold(_ s: Session, _ from: Int64, _ old: Footage, _ order: Order, _ blob: Int64, _ step: (Double) -> Bool) throws -> (width: Int, height: Int, ms: Int64)? {
        let ticks = Reel.Side.picture.scale / 1000
        let span = order.part ?? 0...old.ms
        let (first, last) = (span.lowerBound * ticks, span.upperBound * ticks)
        let (film, opener) = (try Strip(reel(s, blob), width: old.width, height: old.width, rate: order.rate), try Opener(old))
        // Half a megabyte a minute.
        let sound = old.sound(span)
        try film.copy(sound: sound.packets.map { try s.readFile(blob: from, at: $0.place, len: Int32($0.size)) }, skip: sound.skip)
        let start = old.pictures.lastIndex { $0.key && $0.start <= first } ?? 0
        for i in start..<old.pictures.count where old.pictures[i].start < max(last, first + 1) {
            let now = old.pictures[i]
            guard step(Double(max(now.start - first, 0)) / Double(max(last - first, 1))) else { return nil }
            let image = try opener.open(s.readFile(blob: from, at: now.place, len: Int32(now.size)))
            // What is shown when the part begins may have come a little before it.
            if i + 1 < old.pictures.count, old.pictures[i + 1].start <= first { continue }
            let picture = CIImage(cvPixelBuffer: image)
            let at = max(now.start - first, 0)
            try autoreleasepool { _ = try film.add(old.height > old.width ? picture.folded(order.inset, second: image.second) : picture, at: at) }
        }
        try film.finish()
        return (old.width, old.width, try film.close(until: last - first))
    }

    /// With the first sound that can be understood here and is there at all, or without any: that is known only once it is read.
    private static func open(_ film: AVAsset, _ span: CMTimeRange, _ picture: AVAssetTrack, _ sounds: [AVAssetTrack]) throws -> (Spool, (data: Data, at: CMTime)?) {
        for sound in sounds {
            do {
                let spool = try Spool(film, span, picture, sound)
                if let first = try spool.sound() { return (spool, first) }
            } catch let trouble where (trouble as? AVError)?.code != .operationInterrupted {}
        }
        return (try Spool(film, span, picture, nil), nil)
    }

    /// A chosen film, or a part of it, made smaller. Where and when it was made stays behind.
    private static func shrink(_ s: Session, _ file: URL, _ order: Order, _ blob: Int64, _ step: (Double) -> Bool) throws -> (width: Int, height: Int, ms: Int64)? {
        let whole = AVURLAsset.closed(file)
        let (picture, sounds, size, way, length) = try hold {
            guard let picture = try await whole.shown() else { throw Unread() }
            let (size, way) = try await picture.load(.naturalSize, .preferredTransform)
            var (on, spare): ([AVAssetTrack], [AVAssetTrack]) = ([], [])
            for track in try await whole.loadTracks(withMediaType: .audio) where try await track.load(.isEnabled) {
                on.append(track)
                // The same sound in another form. Any other track that is switched off would be something the person has not heard.
                spare += try await track.loadAssociatedTracks(ofType: .audioFallback)
            }
            return (picture, on + spare, size, way, try await whole.load(.duration))
        }
        let start = CMTime(value: order.part?.lowerBound ?? 0, timescale: 1000)
        let end = order.part.map { CMTimeMinimum(CMTime(value: $0.upperBound, timescale: 1000), length) } ?? length
        let turned = CGRect(origin: .zero, size: size).applying(way).size
        // Never stretched, and no wider than what every phone can show.
        let scale = min(1, Double(order.short) / min(turned.width, turned.height), 1920 / max(turned.width, turned.height))
        let (width, height) = (max(Int((turned.width * scale / 2).rounded()) * 2, 16), max(Int((turned.height * scale / 2).rounded()) * 2, 16))
        let film = try Strip(reel(s, blob), width: width, height: height, rate: order.rate)
        let (spool, first) = try open(whole, CMTimeRange(start: start, end: end), picture, sounds)
        func ticks(_ at: CMTime, _ side: Reel.Side) -> Int64 { CMTimeConvertScale(at - start, timescale: CMTimeScale(side.scale), method: .default).value }

        func goesOn(_ at: Int64) -> Bool { step(Double(at) / Double(max(ticks(end, .picture), 1))) }

        let turn = CGImagePropertyOrientation(way)
        var (before, heard) = (Int64?.none, first)
        while let (image, time) = try spool.picture() {
            let at = max(ticks(time, .picture), 0)
            // Thirty a second are enough.
            if let before, at - before < Reel.Side.picture.scale / 33 { continue }
            guard goesOn(at) else { return nil }
            try autoreleasepool {
                let raw = image.withUnsafeBuffer { CIImage(cvPixelBuffer: $0, options: [.toneMapHDRtoSDR: true]) }.oriented(turn)
                let place = CGAffineTransform(translationX: -raw.extent.minX, y: -raw.extent.minY).concatenating(CGAffineTransform(scaleX: Double(width) / raw.extent.width, y: Double(height) / raw.extent.height))
                // The edge goes on outwards, or half a point of it would mix with nothing.
                _ = try film.add(raw.clampedToExtent().transformed(by: place), at: before == nil ? 0 : at)
            }
            before = before == nil ? 0 : at
            while let (data, time) = heard, ticks(time, .sound) * Reel.Side.picture.scale <= at * Reel.Side.sound.scale {
                guard goesOn(at) else { return nil }
                try film.add(sound: data, late: max(ticks(time, .sound), 0))
                heard = try spool.sound()
            }
        }
        while let (data, time) = heard {
            guard goesOn(max(ticks(time, .picture), 0)) else { return nil }
            try film.add(sound: data, late: max(ticks(time, .sound), 0))
            heard = try spool.sound()
        }
        try film.finish()
        return (width, height, try film.close(until: ticks(end, .picture)))
    }
}

nonisolated private extension CGImagePropertyOrientation {
    /// How a film is to be turned. Its x axis points to the right, down, to the left or up.
    init(_ way: CGAffineTransform) {
        let mirrored = way.a * way.d - way.b * way.c < 0
        if abs(way.a) >= abs(way.b) {
            self = way.a >= 0 ? (mirrored ? .downMirrored : .up) : (mirrored ? .upMirrored : .down)
        } else {
            self = way.b > 0 ? (mirrored ? .leftMirrored : .right) : (mirrored ? .rightMirrored : .left)
        }
    }
}

private extension AVAsset {
    /// The picture that a player shows. A film may hold another one that is switched off, and nobody has seen it.
    nonisolated func shown() async throws -> AVAssetTrack? {
        for track in try await loadTracks(withMediaType: .video) where try await track.load(.isEnabled) { return track }
        return nil
    }
}

extension CMTime {
    /// In a damaged film any number may stand here. None lasts longer than four months.
    nonisolated var ms: Int64 { isNumeric ? Int64(min(max(seconds * 1000, 0), 1e10)) : 0 }
}

extension Clip {
    /// What is known about a chosen film. `nil` — there is nothing to see in it.
    init?(_ file: URL) async {
        let film = AVURLAsset.closed(file)
        guard let picture = try? await film.shown(), let (size, way, rate) = try? await picture.load(.naturalSize, .preferredTransform, .estimatedDataRate),
            let length = try? await film.load(.duration), length.isNumeric
        else { return nil }
        let turned = CGRect(origin: .zero, size: size).applying(way).size
        let sides = 1...CGFloat(Int16.max)
        guard sides.contains(turned.width), sides.contains(turned.height) else { return nil }
        self.init(file: file, width: Int(turned.width), height: Int(turned.height), ms: length.ms, rate: rate.isFinite ? Int(min(max(rate, 0), 1e9)) : 0)
    }
}

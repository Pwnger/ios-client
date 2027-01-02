import ImageIO
import Photos
import SwiftUI

/// The place of a photo is taken at once: otherwise the chat would jump under the hand.
private struct Framed: ViewModifier {
    let width: Int32
    let height: Int32

    func body(content: Self.Content) -> some View {
        let ratio = min(max(Double(max(width, 1)) / Double(max(height, 1)), 0.4), 2.5)
        let wide = min(300, 360 * ratio)
        content.frame(width: wide, height: wide / ratio).background(Ink.ground.opacity(0.5)).clipShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

/// A photo or a film in a chat. Blurred, if the person wants that, it is opened by a tap: nobody makes it out over a shoulder.
struct Picturing: View {
    let letter: Letter
    let blob: Int64
    let width: Int32
    let height: Int32
    let ready: Bool
    let chat: Int64
    let veiled: Bool
    /// How long it is, if it is a film.
    var ms: Int64?
    let open: () -> Void
    @Environment(Core.self) private var core
    @Environment(\.flights) private var flights
    @State private var image: CGImage?
    @State private var damaged = false

    var body: some View {
        ZStack {
            if let image {
                // Its size is given by the place and not by the picture, which may be wider.
                Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: veiled ? 28 : 0) }.clipped()
                    .transition(.opacity)
            }
            if !ready || letter.percent != nil {
                Passage(letter: letter, chat: chat).overPicture(image != nil)
            } else if damaged {
                Text(said("damaged")).font(.subheadline).padding(16)
            } else if image == nil {
                ProgressView()
            } else if veiled {
                Image(systemName: "eye.slash").font(.title3).padding(12).overPicture(true)
            } else if ms != nil {
                PlaySign()
            }
        }
        .modifier(Framed(width: width, height: height))
        .overlay(alignment: .topLeading) { if let ms { Text(length(ms)).font(.caption2.monospacedDigit()).padding(.horizontal, 8).padding(.vertical, 3).overPicture(true).padding(8) } }
        .flies(blob, flights)
        .animation(.glide, value: image == nil)
        .animation(.glide, value: veiled)
        .onTapGesture { if image != nil { open() } }
        .task(id: ready) {
            guard ready, image == nil else { return }
            image = ms == nil ? await core.picture(blob, side: 1024) : await core.still(blob)
            if !Task.isCancelled { damaged = image == nil }
        }
    }
}

extension EnvironmentValues {
    /// Where pages grow out of.
    @Entry var flights: Namespace.ID?
}

extension View {
    /// A page opened from here grows out of this place.
    @ViewBuilder func flies(_ id: Int64, _ space: Namespace.ID?) -> some View {
        if let space { matchedTransitionSource(id: id, in: space) } else { self }
    }

    /// White signs on a dark spot can be read on any picture.
    @ViewBuilder func overPicture(_ on: Bool) -> some View {
        if on { foregroundStyle(.white).background(.black.opacity(0.5), in: .capsule) } else { self }
    }
}

/// What a press does to an attachment that is on its way.
struct Halt {
    let name: String
    let sign: String
    let act: @Sendable (Session) throws -> Void

    /// `nil` — it is over.
    init?(_ m: Letter, _ chat: Int64) {
        guard m.fate != .failed, m.fate != .cancelled, !m.outgoing || m.percent != nil else { return nil }
        let seq = m.seq
        if m.outgoing {
            (name, sign) = ("cancel_sending", "xmark")
            act = { try $0.cancelSending(chat: chat, seq: seq) }
        } else {
            let held = m.held
            (name, sign) = held ? ("download", "arrow.down") : ("pause", "pause.fill")
            act = { try $0.hold(chat: chat, seq: seq, held: !held) }
        }
    }
}

/// An attachment on its way: how much has passed, and a button that stops it or lets it go on.
struct Passage: View {
    let letter: Letter
    let chat: Int64
    @Environment(Core.self) private var core
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let percent = Int(letter.percent ?? 0)
        if let halt = Halt(letter, chat) {
            HStack(spacing: 8) {
                Button { core.tell(halt.act) } label: {
                    Image(systemName: halt.sign).font(.headline).contentTransition(.symbolEffect(.replace)).frame(width: 48, height: 48).contentShape(.circle)
                }
                .accessibilityLabel(said(halt.name))
                .buttonStyle(.plain)
                .overlay {
                    // While it waits for the person nothing moves.
                    TimelineView(.animation(paused: still || letter.held)) { time in
                        Ripple(done: Double(percent) / 100, phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * .pi)
                            .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .animation(.glide, value: percent)
                    }
                    .allowsHitTesting(false)
                }
                if !letter.held || percent > 0 {
                    Text(said("percent", percent)).font(.subheadline.monospacedDigit()).contentTransition(.numericText(value: Double(percent))).animation(.glide, value: percent).padding(.trailing, 14)
                }
            }
            .padding(4)
        } else if letter.fate == .failed || letter.fate == .cancelled {
            Text(said(letter.fate == .failed ? "not_loaded" : "given_up")).font(.subheadline).padding(12)
        }
    }
}

/// An attachment for one viewing. Nothing of it can be seen in the chat, only what it is.
struct Sealed: View {
    let letter: Letter
    let chat: Int64

    /// It has come and has not been looked at.
    static func open(_ m: Letter) -> Bool {
        if case .file = m.content { return false }
        return m.once && !m.outgoing && !m.spent && m.content.here == true
    }

    static func state(_ m: Letter) -> String {
        if open(m) { return "once_open" }
        return m.fate == .failed || m.fate == .cancelled || m.outgoing || m.content.here == false ? "once" : "once_gone"
    }

    var body: some View {
        let (open, state) = (Self.open(letter), Self.state(letter))
        HStack(spacing: 12) {
            Image(systemName: "1.circle").font(.title2).symbolVariant(open ? .fill : .none).foregroundStyle(open ? Ink.primary : Ink.faint)
            VStack(alignment: .leading, spacing: 1) {
                Text(letter.content.gist).font(.subheadline.weight(.semibold))
                Text(said(state)).font(.caption).opacity(0.75)
            }
            if state == "once", letter.percent != nil || !letter.outgoing { Passage(letter: letter, chat: chat) }
        }
        .frame(minWidth: 170, alignment: .leading)
        .contentShape(.rect)
    }
}

/// Something dark over the whole screen with a picture on it. The signs over it are of glass.
struct Dark<Inner: View>: View {
    @ViewBuilder let inner: Inner

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            inner
        }
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
}

/// A photo across the whole screen.
struct PhotoPage: View {
    let chat: Int64
    let seq: Int64
    let blob: Int64
    @Environment(Core.self) private var core
    @State private var image: CGImage?

    var body: some View {
        Dark {
            if let image { Zoomed(image: image).ignoresSafeArea() } else { ProgressView() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button(said("to_phone"), systemImage: "square.and.arrow.down") { Task { await core.save(photo: blob) } } }
        }
        .task {
            image = await core.picture(blob)
            if image == nil, !Task.isCancelled { core.leave(.photo(chat, seq: seq, blob: blob)) }
        }
        .task { await core.watch(chat) { [chat, seq] in try $0.isHere(chat: chat, seq: seq) } then: { here in if !here { core.leave(.photo(chat, seq: seq, blob: blob)) } } }
    }
}

/// The photo that a contact has set, across the whole screen.
struct PortraitPage: View {
    let photo: Portrait
    @Environment(Core.self) private var core
    @State private var image: CGImage?

    var body: some View {
        Dark {
            if let image { Zoomed(image: image).ignoresSafeArea() } else { ProgressView() }
        }
        .safeAreaBar(edge: .bottom) { Since(photo: photo).foregroundStyle(.white).padding(16) }
        .task {
            image = await core.picture(photo.blob)
            // Another one has been set meanwhile, or none.
            if image == nil, !Task.isCancelled { core.pages.removeAll { if case .portrait = $0 { true } else { false } } }
        }
    }
}

/// When a photo was set.
struct Since: View {
    let photo: Portrait

    var body: some View {
        Text(said("photo_since", Date(timeIntervalSince1970: Double(photo.sinceMs) / 1000).formatted(date: .long, time: .omitted))).font(.caption)
    }
}

/// The only time a one-time letter is seen or heard. It is already gone from the disk, and with this page it goes from memory.
struct OncePage: View {
    let chat: Int64
    let seq: Int64
    let what: Single
    @Environment(Core.self) private var core

    private var page: Page { .once(chat, seq: seq, what) }

    var body: some View {
        Dark {
            switch what {
            case .photo: Glimpse(page: page)
            case .sound: Listening(page: page)
            case .film, .circle: Premiere(page: page, circle: what == .circle)
            case .spot: Spotted(page: page)
            }
        }
        .safeAreaBar(edge: .bottom) {
            Text(said(what == .sound ? "once_ending" : "once_closing")).font(.subheadline).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 12).glassEffect(.regular, in: .capsule).padding(16)
        }
        // Its time may run out while it is open.
        .task { await core.watch(chat) { [chat, seq] in try $0.isHere(chat: chat, seq: seq) } then: { here in if !here { core.leave(page) } } }
        .awake()
    }
}

private struct Glimpse: View {
    let page: Page
    @Environment(Core.self) private var core
    @State private var image: CGImage?

    var body: some View {
        ZStack { if let image { Zoomed(image: image).ignoresSafeArea() } else { ProgressView() } }
            .task {
                if let blob = await core.view(page) { image = await core.picture(blob) }
                if image == nil { core.leave(page) }
            }
    }
}

/// As wide as the screen; a pinch or two taps zoom it.
private struct Zoomed: UIViewRepresentable {
    let image: CGImage

    func makeUIView(context: Context) -> Scroller {
        let view = Scroller()
        view.picture.image = UIImage(cgImage: image)
        view.picture.isAccessibilityElement = true
        view.picture.accessibilityLabel = said("photo")
        return view
    }

    func updateUIView(_ view: Scroller, context: Context) {}

    final class Scroller: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()

        init() {
            super.init(frame: .zero)
            delegate = self
            (minimumZoomScale, maximumZoomScale) = (1, 6)
            (showsVerticalScrollIndicator, showsHorizontalScrollIndicator) = (false, false)
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            let twice = UITapGestureRecognizer(target: self, action: #selector(leap))
            twice.numberOfTapsRequired = 2
            addGestureRecognizer(twice)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code only") }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The phone was turned: the picture fits anew. While it is zoomed its frame belongs to the zoom.
            if zoomScale == 1, picture.frame.size != bounds.size {
                picture.frame = bounds
                contentSize = bounds.size
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func leap(_ tap: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
            let (at, side) = (tap.location(in: picture), CGSize(width: bounds.width / 3, height: bounds.height / 3))
            zoom(to: CGRect(x: at.x - side.width / 2, y: at.y - side.height / 2, width: side.width, height: side.height), animated: true)
        }
    }
}

extension Core {
    /// The photo goes to the gallery of the phone, where it is encrypted no more.
    func save(photo blob: Int64) async {
        let login = logins
        guard let file = await ask({ try $0.file(blob: blob) }) else { return }
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return await sayOnReturn(said("no_gallery"), since: login, aloud: false) }
        guard login == logins else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in PHAssetCreationRequest.forAsset().addResource(with: .photo, data: file, options: nil) }
            await sayOnReturn(said("saved_open"), since: login, aloud: false)
        } catch {
            await sayOnReturn(said("file_failed"), since: login, aloud: false)
        }
    }
}

/// A photo made anew, without what is written inside it.
nonisolated func plain(_ file: URL) -> Data? {
    guard let image = opened(file) else { return nil }
    let room = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let how = UIGraphicsImageRendererFormat()
    // Transparent places would turn black in a JPEG.
    (how.scale, how.opaque) = (1, true)
    return UIGraphicsImageRenderer(size: room.size, format: how).jpegData(withCompressionQuality: 0.95) { page in
        UIColor.white.setFill()
        page.fill(room)
        UIImage(cgImage: image).draw(in: room)
    }
}

/// A photo out of a file, turned the way the camera was held and without anything else that lies in there. `side` is its longer side
/// at most: something has to be left after a crop.
nonisolated func opened(_ raw: Data, side: Int = 3072) -> CGImage? { opened(CGImageSourceCreateWithData(raw as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), side) }

/// The same without reading the whole file first.
nonisolated func opened(_ file: URL, side: Int = 3072) -> CGImage? { opened(CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), side) }

nonisolated private func opened(_ source: CGImageSource?, _ side: Int) -> CGImage? {
    let how: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    return source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, how as CFDictionary) }
}

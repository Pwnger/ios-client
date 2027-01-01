import AVFoundation
import PhotosUI
import SwiftUI

/// A chosen photo on its way to a chat.
struct Chosen: Identifiable {
    let id = UUID()
    let image: CGImage
}

/// A chosen photo before it is sent: turn it, cut it, draw on it, let it be seen only once.
struct EditPage: View {
    private enum Tool { case look, crop, draw }

    let image: CGImage
    /// In a channel everything stays for all its readers.
    let mayVanish: Bool
    /// `false` — it has not gone, and the person decides what to do with it.
    let send: (Data, Bool) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(Core.self) private var core
    @State private var sketch: Sketch
    @State private var tool = Tool.look
    @State private var color = Color.red
    @State private var width = 0.25
    @State private var once = false
    @State private var busy = false
    @State private var asked = false

    init(image: CGImage, mayVanish: Bool, send: @escaping (Data, Bool) async -> Bool) {
        (self.image, self.mayVanish, self.send) = (image, mayVanish, send)
        _sketch = State(initialValue: Sketch(CGSize(width: image.width, height: image.height)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                board.padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { if sketch.touched { asked = true } else { dismiss() } } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !sketch.lines.isEmpty { Button(said("undo"), systemImage: "arrow.uturn.backward") { sketch.lines.removeLast() } }
                    Button(said("turn"), systemImage: "rotate.right") { sketch.turn() }
                    choice("crop", "crop", .crop)
                    choice("draw", "pencil.tip", .draw)
                }
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .bottom) { below.padding(16) }
        }
        .environment(\.colorScheme, .dark)
        .disabled(busy)
        .interactiveDismissDisabled()
        .sure(said("leave_edit"), said("leave_edit_about"), said("close"), $asked) { dismiss() }
    }

    private func choice(_ name: String, _ sign: String, _ new: Tool) -> some View {
        Button(said(name), systemImage: sign) { withAnimation(.glide) { tool = tool == new ? .look : new } }
            .tint(tool == new ? Ink.warm : nil)
            .accessibilityAddTraits(tool == new ? .isSelected : [])
    }

    /// The photo with everything drawn on it. While it is being cut, all of it is seen.
    private var board: some View {
        let part = tool == .crop ? Sketch.whole : sketch.crop
        return Painted(image: image, sketch: sketch, part: part)
            .aspectRatio(sketch.size.width * part.width / (sketch.size.height * part.height), contentMode: .fit)
            // Every turn is seen: it comes round from where it stood.
            .keyframeAnimator(initialValue: 0.0, trigger: sketch.turns) { $0.rotationEffect(.degrees($1)) } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(still ? 0 : -90)
                    SpringKeyframe(0, duration: 0.5, spring: .smooth)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(said("photo"))
            .overlay {
                if tool == .draw { GeometryReader { room in Color.clear.contentShape(.rect).gesture(drawing(room.size)) } }
                if tool == .crop { Frame(sketch: sketch) }
            }
    }

    private func drawing(_ room: CGSize) -> some Gesture {
        // A touch alone leaves a dot.
        DragGesture(minimumDistance: 0)
            .onChanged { move in
                let crop = sketch.crop
                func place(_ at: CGPoint) -> CGPoint { CGPoint(x: crop.minX + at.x / room.width * crop.width, y: crop.minY + at.y / room.height * crop.height) }
                if move.translation == .zero || sketch.lines.isEmpty {
                    sketch.lines.append(.init(color: UIColor(color).rgb, width: 0.004 + width * 0.06, points: [place(move.startLocation)]))
                } else {
                    sketch.lines[sketch.lines.count - 1].points.append(place(move.location))
                }
            }
    }

    private var below: some View {
        VStack(spacing: 14) {
            if tool == .draw {
                HStack(spacing: 16) {
                    ColorPicker(said("pen_color"), selection: $color, supportsOpacity: false).labelsHidden()
                    Slider(value: $width) { Text(said("pen_width")) }
                    Circle().fill(color).frame(width: 6 + width * 34, height: 6 + width * 34).frame(width: 40, height: 40).accessibilityHidden(true)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack {
                if mayVanish {
                    Button(said("once"), systemImage: "1.circle") {
                        once.toggle()
                        if once { AccessibilityNotification.Announcement(said("once_about")).post() }
                    }
                    .labelStyle(.iconOnly)
                    .symbolVariant(once ? .fill : .none)
                    .symbolEffect(.bounce, value: once)
                    .font(.title2)
                    .foregroundStyle(once ? Ink.warm : Color.primary)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityAddTraits(once ? .isSelected : [])
                }
                if once { Text(said("once_about")).font(.caption).foregroundStyle(.secondary).transition(.opacity) }
                Spacer(minLength: 12)
                Button(said("send"), systemImage: busy ? "ellipsis" : "arrow.up", action: go)
                    .labelStyle(.iconOnly)
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Ink.onPrimary)
                    .frame(width: 56, height: 56)
                    .glassEffect(.regular.tint(Ink.primary).interactive(), in: .circle)
                    .accessibilityIdentifier("send-photo")
            }
            .animation(.glide, value: once)
        }
    }

    private func go() {
        guard !busy else { return }
        busy = true
        Task {
            // The button has to show that it was pressed: the drawing takes the main thread for a while.
            await Task.yield()
            let size = sketch.sent
            let maker = ImageRenderer(content: Painted(image: image, sketch: sketch, part: sketch.crop).frame(width: size.width, height: size.height))
            // Transparent places would turn black in a JPEG.
            (maker.scale, maker.isOpaque) = (1, true)
            let file = maker.cgImage.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.95) }
            if file == nil { core.say(said("damaged")) }
            if let file, await send(file, once) { dismiss() }
            busy = false
        }
    }
}

/// This part of the photo over the whole place, with the lines drawn on it. What is sent is made by the same view.
private struct Painted: View {
    let image: CGImage
    let sketch: Sketch
    let part: CGRect

    var body: some View {
        GeometryReader { room in
            let (width, height) = (room.size.width / part.width, room.size.height / part.height)
            let corner = CGPoint(x: -part.minX * width, y: -part.minY * height)
            Color.white
                .overlay(alignment: .topLeading) {
                    Image(decorative: image, scale: 1, orientation: [.up, .right, .down, .left][sketch.turns]).resizable().interpolation(.high)
                        .frame(width: width, height: height)
                        .offset(x: corner.x, y: corner.y)
                }
                // As big as what is seen: of a small cut the whole would be more than the graphics can hold.
                .overlay {
                    Canvas { canvas, _ in
                        canvas.translateBy(x: corner.x, y: corner.y)
                        for line in sketch.lines { draw(line, on: canvas, width, height) }
                    }
                }
                .clipped()
        }
    }

    private func draw(_ line: Sketch.Line, on canvas: GraphicsContext, _ width: Double, _ height: Double) {
        let all = line.points.map { CGPoint(x: $0.x * width, y: $0.y * height) }
        let (pen, color) = (line.width * min(width, height), Color(uiColor: UIColor(rgb: line.color)))
        guard let first = all.first, let last = all.last else { return }
        if all.count == 1 { return canvas.fill(Path(ellipseIn: CGRect(x: first.x - pen / 2, y: first.y - pen / 2, width: pen, height: pen)), with: .color(color)) }
        let path = Path { path in
            path.move(to: first)
            // Curves through the middles: a finger gives few points when it moves fast.
            for (one, next) in zip(all, all.dropFirst()) { path.addQuadCurve(to: CGPoint(x: (one.x + next.x) / 2, y: (one.y + next.y) / 2), control: one) }
            path.addLine(to: last)
        }
        canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: pen, lineCap: .round, lineJoin: .round))
    }
}

/// The edges of the cut: a corner is pulled, the whole frame is moved by its middle.
private struct Frame: View {
    let sketch: Sketch
    /// Where the finger was last, and the corner it holds.
    @State private var held: (at: CGPoint, corner: (left: Bool, top: Bool)?)?

    var body: some View {
        GeometryReader { room in
            let (size, crop) = (room.size, sketch.crop)
            let hole = CGRect(x: crop.minX * size.width, y: crop.minY * size.height, width: crop.width * size.width, height: crop.height * size.height)
            Canvas { canvas, size in
                var dark = Path(CGRect(origin: .zero, size: size))
                dark.addRect(hole)
                canvas.fill(dark, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
                canvas.stroke(Path(hole), with: .color(.white), lineWidth: 1.5)
                for i in 1...2 {
                    let (x, y) = (hole.minX + hole.width * Double(i) / 3, hole.minY + hole.height * Double(i) / 3)
                    let thirds = Path { path in
                        path.addLines([CGPoint(x: x, y: hole.minY), CGPoint(x: x, y: hole.maxY)])
                        path.addLines([CGPoint(x: hole.minX, y: y), CGPoint(x: hole.maxX, y: y)])
                    }
                    canvas.stroke(thirds, with: .color(.white.opacity(0.4)), lineWidth: 1)
                }
                for x in [hole.minX, hole.maxX] {
                    for y in [hole.minY, hole.maxY] { canvas.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(.white)) }
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { move in
                        let last = held ?? (move.startLocation, corner(move.startLocation, hole))
                        let by = CGSize(width: (move.location.x - last.at.x) / size.width, height: (move.location.y - last.at.y) / size.height)
                        if let corner = last.corner { sketch.pull(left: corner.left, top: corner.top, by: by) } else { sketch.shift(by: by) }
                        held = (move.location, last.corner)
                    }
                    .onEnded { _ in held = nil }
            )
        }
        .accessibilityElement()
        .accessibilityLabel(said("crop_frame"))
        .accessibilityActions {
            Button(said("cut_left")) { sketch.pull(left: true, top: true, by: CGSize(width: 0.05, height: 0)) }
            Button(said("cut_right")) { sketch.pull(left: false, top: false, by: CGSize(width: -0.05, height: 0)) }
            Button(said("cut_top")) { sketch.pull(left: true, top: true, by: CGSize(width: 0, height: 0.05)) }
            Button(said("cut_bottom")) { sketch.pull(left: false, top: false, by: CGSize(width: 0, height: -0.05)) }
            Button(said("uncrop")) { sketch.uncrop() }
        }
    }

    /// The nearest corner, if it is under the finger.
    private func corner(_ at: CGPoint, _ hole: CGRect) -> (left: Bool, top: Bool)? {
        let (left, top) = (abs(at.x - hole.minX) <= abs(at.x - hole.maxX), abs(at.y - hole.minY) <= abs(at.y - hole.maxY))
        return hypot(at.x - (left ? hole.minX : hole.maxX), at.y - (top ? hole.minY : hole.maxY)) < 48 ? (left, top) : nil
    }
}

extension UIColor {
    var rgb: UInt32 {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        // A screen of today shows more colours than a JPEG of ours holds.
        func part(_ value: CGFloat) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return part(red) << 16 | part(green) << 8 | part(blue)
    }
}

/// The camera of the system. It keeps nothing in the gallery.
struct Camera: UIViewControllerRepresentable {
    static var here: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Hand { Hand(done: done) }

    @MainActor
    final class Hand: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let done: (Data?) -> Void

        init(done: @escaping (Data?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

/// The clip in the entry: where a photo or a file comes from.
struct Attach: View {
    let talk: Talk
    /// With text typed there is no clip: a miss on it would lead away from the message. What has been chosen still comes.
    let shown: Bool
    /// Takes the finished photo, and whether it is for one viewing.
    let send: (Data, Bool) async -> Bool
    let give: (Gift) -> Void
    let list: () -> Void
    /// Takes a picture that is to become a sticker.
    let stick: (Data) async -> Bool
    @Environment(Core.self) private var core
    @State private var choosing = false
    @State private var filing = false
    @State private var looking = false
    @State private var picked: PhotosPickerItem?
    @State private var chosen: Chosen?
    /// What is picked becomes a sticker and not a photo.
    @State private var sticking = false
    @State private var wrapped: Wrapped?
    @State private var busy = false

    var body: some View {
        HStack(spacing: 0) {
            if shown {
                Menu {
                    Button(said("gallery"), systemImage: "photo.on.rectangle") { (sticking, choosing) = (false, true) }
                    if Camera.here { Button(said("camera"), systemImage: "camera", action: look) }
                    Button(said("file"), systemImage: "doc") { filing = true }
                    Button(said("own_sticker"), systemImage: "face.smiling") { (sticking, choosing) = (true, true) }
                    if talk.vanishes { Button(said("checklist"), systemImage: "checklist", action: list) }
                } label: {
                    Image(systemName: busy ? "ellipsis" : "paperclip").contentTransition(.symbolEffect(.replace)).font(.title3).foregroundStyle(Ink.faint).frame(width: 44, height: 48).contentShape(.rect)
                }
                .disabled(busy)
                .accessibilityLabel(said("attach"))
                .accessibilityIdentifier("attach")
                .padding(.trailing, 4)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .modifier(Offer(chat: talk.id, open: $filing, send: give))
        // Together with the page: a cloud that answers late brings nothing into another chat.
        .task(id: picked) {
            guard let now = picked else { return }
            busy = true
            let raw = try? await now.loadTransferable(type: Data.self)
            if !Task.isCancelled { if sticking { await wrap(raw) } else { await take(raw) } }
            (busy, picked) = (false, nil)
        }
        .fullScreenCover(isPresented: $looking) {
            Camera { raw in
                looking = false
                if let raw { Task { await take(raw) } }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $wrapped) { Wrapping(picture: $0, send: stick) }
        .fullScreenCover(item: $chosen) { EditPage(image: $0.image, mayVanish: talk.vanishes, send: send) }
    }

    /// The first time the system asks whether we may.
    private func look() {
        Task { if await AVCaptureDevice.requestAccess(for: .video) { looking = true } else { core.say(said("no_camera")) } }
    }

    private func wrap(_ raw: Data?) async {
        guard let raw, let (new, seen) = await Task.detached(operation: { sticky(raw).map { ($0, Opened(image: opened($0, side: 1024))) } }).value, let image = seen.image else { return core.say(said("damaged")) }
        wrapped = Wrapped(raw: new, image: image)
    }

    private func take(_ raw: Data?) async {
        guard let raw, let image = await Task.detached(operation: { Opened(image: opened(raw)) }).value.image else { return core.say(said("damaged")) }
        chosen = Chosen(image: image)
    }
}

/// A finished picture does not change, and any thread may have it.
private struct Opened: @unchecked Sendable { let image: CGImage? }

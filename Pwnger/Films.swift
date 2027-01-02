import CoreTransferable
import Photos
import PhotosUI
import SwiftUI

// MARK: In a chat

/// How much of a circle has passed: a ring around it.
private struct Lap: View {
    let on: Bool
    let part: () -> Double

    var body: some View {
        TimelineView(.animation(paused: !on)) { _ in
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 4)
                Circle().trim(to: min(max(part(), 0), 1)).stroke(Ink.signal, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .padding(2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A circle plays right in the chat, one at a time, and grows while it does.
struct Circling: View {
    let letter: Letter
    let blob: Int64
    let ms: Int64
    let ready: Bool
    let chat: Int64
    let veiled: Bool
    let open: () -> Void
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema
    @State private var image: CGImage?

    var body: some View {
        let here = ready && cinema.shows(blob)
        let side = here ? 270.0 : 210
        ZStack {
            Ink.theirs
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: side, height: side).blur(radius: veiled ? 28 : 0).transition(.opacity) }
            if here { Projection(cinema: cinema, fill: true) }
            if !ready || letter.percent != nil {
                Passage(letter: letter, chat: chat).overPicture(image != nil)
            } else if cinema.now == Cinema.place(blob), cinema.broken {
                Text(said("cannot_play")).font(.subheadline).multilineTextAlignment(.center).padding(12).overPicture(true)
            } else if !here || !cinema.playing {
                PlaySign()
            }
        }
        .frame(width: side, height: side)
        .clipShape(.circle)
        .padding(6)
        .overlay { if here { Lap(on: cinema.playing) { cinema.part }.transition(.opacity) } }
        .contentShape(.circle)
        .onTapGesture { if ready { open() } }
        .animation(.leap, value: here)
        .animation(.glide, value: image == nil)
        .task(id: ready) { if ready, image == nil { image = await core.still(blob) } }
    }
}

/// It can be played.
struct PlaySign: View {
    var body: some View {
        Image(systemName: "play.fill").font(.title2).foregroundStyle(.white).frame(width: 56, height: 56).background(.black.opacity(0.45), in: .circle).transition(.scale.combined(with: .opacity)).accessibilityHidden(true)
    }
}

// MARK: Over the chat while a circle is made

/// What covers the letters of this chat: a circle being filmed, or one that waits for a decision. One that is being sent does not.
struct Staged: View {
    let chat: Int64
    @Environment(Core.self) private var core

    var body: some View {
        let take = core.studio.take.flatMap { $0.chat == chat ? $0 : nil }
        let review = take == nil ? core.studio.reviews[chat].flatMap { $0.circle && !$0.damaged && !$0.busy ? $0 : nil } : nil
        ZStack {
            if let take, let filmer = take.film as? Filmer {
                Shooting(take: take, filmer: filmer).transition(.opacity)
            } else if let review, let film = review.film {
                Screening(review: review, film: film).id(review.blob).transition(.opacity)
            }
        }
        .animation(.glide, value: take == nil)
        .animation(.glide, value: review?.film == nil)
    }
}

/// Something dark with a big circle in the middle. Touches do not get through it.
private struct Stage<Inner: View, Below: View>: View {
    @ViewBuilder let inner: Inner
    @ViewBuilder let below: Below

    var body: some View {
        VStack(spacing: 20) {
            ZStack { inner }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 380)
            below
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.opacity(0.72).ignoresSafeArea() }
        .contentShape(.rect)
        .environment(\.colorScheme, .dark)
    }
}

/// What the cameras see while a circle is being filmed. One's own face is seen as in a mirror.
private struct Shooting: View {
    let take: Take
    let filmer: Filmer

    var body: some View {
        Stage {
            Paned(pane: filmer.main).scaleEffect(x: filmer.front ? -1 : 1).clipShape(.circle).padding(8)
            Lap(on: false) { Double(take.ms) / Double(Round.longest) }
            if filmer.both {
                Window(spot: Inset()) { _ in Paned(pane: filmer.second).scaleEffect(x: filmer.front ? 1 : -1).clipShape(.circle).overlay { Circle().stroke(.white, lineWidth: 2) } }.transition(.scale.combined(with: .opacity))
            }
        } below: {
            GlassEffectContainer(spacing: 16) {
                HStack(spacing: 24) {
                    if filmer.flips { button("flip_camera", "arrow.triangle.2.circlepath.camera", filmer.flip) }
                    if filmer.paired { button(filmer.both ? "one_camera" : "both_cameras", filmer.both ? "person.fill" : "person.2.fill") { withAnimation(.leap) { filmer.pair() } } }
                }
            }
            .frame(minHeight: 56)
        }
        .animation(.leap, value: filmer.flips)
        .accessibilityElement(children: .contain)
    }

    private func button(_ name: String, _ sign: String, _ act: @escaping () -> Void) -> some View {
        Button(said(name), systemImage: sign, action: act).labelStyle(.iconOnly).contentTransition(.symbolEffect(.replace)).font(.title3).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            .transition(.scale.combined(with: .opacity))
    }
}

/// The place of the second camera on a circle that has an edge of 8 points around it.
private struct Window<Inner: View>: View {
    let spot: Inset
    @ViewBuilder let inner: (_ side: Double) -> Inner

    var body: some View {
        GeometryReader { room in
            let side = room.size.width - 16
            inner(side).frame(width: spot.half * 2 * side, height: spot.half * 2 * side).position(x: 8 + spot.x * side, y: 8 + spot.y * side)
        }
        .alike()
    }
}

/// A finished circle before it goes: it is looked through, and the window of the second camera is put where it should be.
private struct Screening: View {
    let review: Review
    let film: Footage
    @Environment(Cinema.self) private var cinema
    /// How far the finger had got, and how wide it had been opened.
    @State private var last = CGSize.zero
    @State private var wide = 1.0

    private var tall: Bool { film.height > film.width }

    var body: some View {
        Stage {
            SwiftUI.Group { if tall { Paned(pane: cinema.panes.main) } else { Projection(cinema: cinema, fill: true) } }.clipShape(.circle).padding(8)
            Lap(on: cinema.playing) { Double(cinema.ms) / Double(max(review.ms, 1)) }
            if film.both { window }
        } below: {
            if film.both { Text(said("move_window")).font(.subheadline).multilineTextAlignment(.center) }
        }
        .onAppear {
            cinema.open(review.blob, play: false, tall: tall)
            if review.from > 0 || review.to < 1 { cinema.cut(review.span) }
        }
        .onDisappear { cinema.close(Cinema.place(review.blob)) }
        .onChange(of: review.span) { cinema.cut(review.span) }
    }

    private var window: some View {
        GeometryReader { room in
            let side = max(room.size.width - 16, 1)
            ZStack {
                Color.clear.contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { drag in
                                review.inset.move((drag.translation.width - last.width) / side, (drag.translation.height - last.height) / side)
                                last = drag.translation
                            }
                            .onEnded { _ in last = .zero }
                            .simultaneously(with: MagnifyGesture().onChanged { pinch in
                                review.inset.move(0, 0, zoom: pinch.magnification / wide)
                                wide = pinch.magnification
                            }.onEnded { _ in wide = 1 })
                    )
                    .accessibilityElement()
                    .accessibilityLabel(said("move_window"))
                    .accessibilityActions {
                        Button(said("window_bigger")) { review.inset.move(0, 0, zoom: 1.25) }
                        Button(said("window_smaller")) { review.inset.move(0, 0, zoom: 0.8) }
                        // A quarter of a turn around the middle.
                        Button(said("window_corner")) { [at = review.inset] in review.inset.move(1 - at.y - at.x, at.x - at.y) }
                    }
                Window(spot: review.inset) { side in
                    Paned(pane: cinema.panes.second).clipShape(.circle).opacity(cinema.second ? 1 : 0)
                        .overlay { Circle().stroke(.white, style: StrokeStyle(lineWidth: 2, dash: cinema.second ? [] : [8, 6])) }
                        .allowsHitTesting(false)
                        .overlay(alignment: .bottomTrailing) { handle(side) }
                }
            }
        }
        .alike()
    }

    /// Pulled out of the window it makes it bigger.
    private func handle(_ side: Double) -> some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.bold)).foregroundStyle(Ink.onPrimary).frame(width: 30, height: 30).background(Ink.primary, in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        review.inset.move(0, 0, zoom: 1 + (drag.translation.width - last.width + drag.translation.height - last.height) / (4 * review.inset.half * side))
                        last = drag.translation
                    }
                    .onEnded { _ in last = .zero }
            )
            .accessibilityHidden(true)
    }
}

// MARK: Across the whole screen

/// A film on the whole page, or why there is none.
struct Screened: View {
    var circle = false
    @Environment(Cinema.self) private var cinema

    var body: some View {
        ZStack {
            if circle { Projection(cinema: cinema, fill: true).aspectRatio(1, contentMode: .fit).clipShape(.circle).frame(maxWidth: 480).padding(24) } else { Projection(cinema: cinema).ignoresSafeArea() }
            if cinema.broken {
                Text(said("cannot_play")).multilineTextAlignment(.center).padding(20).overPicture(true)
            } else if !cinema.drawn {
                ProgressView()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(said("video"))
    }
}

/// Plays, stops and shows the place. The place can be pulled.
struct Controls: View {
    @Environment(Cinema.self) private var cinema
    /// Where the finger holds it.
    @State private var held: Double?

    var body: some View {
        HStack(spacing: 12) {
            Button(said(cinema.playing ? "pause" : "play"), systemImage: cinema.playing ? "pause.fill" : "play.fill") { cinema.toggle() }
                .labelStyle(.iconOnly).contentTransition(.symbolEffect(.replace)).font(.title3).frame(width: 44, height: 44).buttonStyle(.plain)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !cinema.playing)) { _ in
                let part = held ?? cinema.part
                HStack(spacing: 12) {
                    Slider(value: Binding { part } set: { now in
                        held = now
                        cinema.seek(part: now)
                    }) {
                        Text(said("place"))
                    } onEditingChanged: { holds in
                        guard !holds else { return }
                        // Until the film has got there its own place would be the one before.
                        Task {
                            try? await Task.sleep(for: .milliseconds(300))
                            held = nil
                        }
                    }
                    .alike()
                    Text(length(Int64(part * Double(cinema.length)))).font(.subheadline.monospacedDigit())
                }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 20)
        .padding(.vertical, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(maxWidth: 560)
    }
}

/// A film of a letter across the whole screen.
struct WatchPage: View {
    let chat: Int64
    let seq: Int64
    let blob: Int64
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema

    private var page: Page { .watch(chat, seq: seq, blob: blob) }

    var body: some View {
        Dark { Screened() }
            .safeAreaBar(edge: .bottom) { Controls().padding(16) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(said("to_phone"), systemImage: "square.and.arrow.down") { Task { await core.save(film: blob) } } }
            }
            .onAppear { cinema.open(blob) }
            .onDisappear { cinema.close(Cinema.place(blob)) }
            .task { await core.watch(chat) { [chat, seq] in try $0.isHere(chat: chat, seq: seq) } then: { here in if !here { core.leave(page) } } }
    }
}

/// A film or a circle for one viewing. It can be seen again until the page is closed.
struct Premiere: View {
    let page: Page
    let circle: Bool
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema
    @State private var blob: Int64?

    var body: some View {
        Screened(circle: circle)
            .safeAreaInset(edge: .bottom) { Controls().padding(.horizontal, 16) }
            .task {
                guard blob == nil else { return }
                blob = await core.view(page)
                if let blob { cinema.open(blob, play: !core.closed) } else { core.leave(page) }
            }
            .onDisappear { if let blob { cinema.close(Cinema.place(blob)) } }
    }
}

extension Core {
    /// The film goes to the gallery of the phone, where it is encrypted no more.
    func save(film blob: Int64) async {
        let login = logins
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return await sayOnReturn(said("no_gallery"), since: login, aloud: false) }
        guard login == logins, let file = await lend(blob, as: "\(UUID().uuidString).mp4", anywhere: true) else { return }
        defer { Self.takeBack(file) }
        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: nil) }
            await sayOnReturn(said("saved_open"), since: login, aloud: false)
        } catch {
            await sayOnReturn(said("file_failed"), since: login, aloud: false)
        }
    }
}

// MARK: Before a chosen film goes

/// A film out of the gallery. The system lends it only for a moment, so it is copied.
private struct Movie: Transferable {
    let file: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { lent in Movie(file: try Core.keep(lent.file)) }
    }
}

/// A chosen film before it is sent or becomes a story: how strongly to compress it, and whether it is seen only once.
struct ClipPage: View {
    let clip: Clip
    let chat: Int64
    let mayVanish: Bool
    let send: (Quality, Bool) -> Void
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema
    @Environment(\.dismiss) private var dismiss
    @State private var quality = Quality.medium
    @State private var once = false
    @State private var advised = Int64.max
    /// How many more stories there is room for.
    @State private var free: Int?
    @State private var gone = false

    private var tale: Bool { chat == ours() }
    private var choices: [Quality] { Quality.choices(clip) }
    private var size: Int64 { Quality.size(tale ? clip.storyRate : quality.rate(clip), clip.ms) }

    /// What speaks against it, and whether it cannot go at all.
    private var trouble: (text: String, over: Bool)? {
        if tale { return free.flatMap { clip.slices.count > $0 ? (said("story_many", max($0, 0)), true) : nil } }
        if size > largest() { return (said("too_big"), true) }
        return size > advised ? (said("heavy_about", weight(size), weight(advised)), false) : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Screened().aspectRatio(Double(clip.width) / Double(clip.height), contentMode: .fit).frame(maxHeight: 380).clipShape(.rect(cornerRadius: 24, style: .continuous))
                    Controls()
                    if tale { parts } else { strength }
                    if let trouble { Warning(trouble.text).transition(.move(edge: .bottom).combined(with: .opacity)) }
                }
                .padding(20)
                .animation(.glide, value: trouble?.text)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Ink.ground)
            .navigationTitle(said(tale ? "new_story" : "send_video"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
            .safeAreaBar(edge: .bottom) { below.padding(16) }
        }
        .onAppear {
            if !choices.contains(quality) { quality = choices[choices.count - 1] }
            cinema.open(clip.file, play: false)
        }
        .onDisappear {
            cinema.close(clip.file)
            // Given up: no open copy of it stays.
            if !gone { try? FileManager.default.removeItem(at: clip.file) }
        }
        .task {
            if tale {
                await core.watch(Core.tales) { try $0.ownStories().count } then: { free = Int(mostStories()) - $0 }
            } else if let now = await core.ask({ [chat] in try $0.advised(chat: chat) }) {
                advised = now
            }
        }
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 4) {
            if clip.slices.count > 1 { Text(said("story_parts", clip.slices.count)) }
            Text(said("story_size", weight(size)))
        }
        .font(.subheadline)
        .foregroundStyle(Ink.faint)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func points(_ quality: Quality) -> Int { min(quality.rawValue, clip.width, clip.height) }

    private var strength: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(said("quality")).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.primary)
            Text("\(points(quality))p · ≈ \(weight(size))").font(.headline.monospacedDigit()).contentTransition(.numericText(value: Double(size)))
            if choices.count > 1 {
                Slider(value: Binding { Double(choices.firstIndex(of: quality) ?? 0) } set: { quality = choices[Int($0.rounded())] }, in: 0...Double(choices.count - 1), step: 1) {
                    Text(said("quality"))
                }
                .accessibilityValue("\(points(quality))p, \(weight(size))")
                .sensoryFeedback(.selection, trigger: quality)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Ink.card, in: .rect(cornerRadius: 22, style: .continuous))
        .animation(.glide, value: quality)
    }

    private var below: some View {
        HStack(spacing: 12) {
            if mayVanish {
                OnceMark(on: once, about: "once_about") { once = $0 }
                .frame(width: 52, height: 52)
                .glassEffect(.regular.interactive(), in: .circle)
            }
            Main(said(tale ? "publish" : "send"), enabled: trouble?.over != true && (!tale || free != nil)) {
                guard !gone else { return }
                gone = true
                send(quality, once)
                dismiss()
            }
            .accessibilityIdentifier("send-film")
        }
    }
}

// MARK: Where all of them come from

/// Brings a photo or a film from the gallery or the camera to the page where it is finished before it goes.
struct Choosing: ViewModifier {
    enum What { case photo, camera, film, sticker }

    let chat: Int64
    let mayVanish: Bool
    /// What the person wants to choose. It is taken from here at once.
    @Binding var what: What?
    @Binding var busy: Bool
    /// What has been chosen lies over the page.
    var over = Binding.constant(false)
    /// Takes the finished photo, and whether it is for one viewing. `false` — it has not gone.
    let send: (Data, Bool) async -> Bool
    let film: (Clip, Quality, Bool) -> Void
    /// Takes a picture that is to become a sticker.
    var stick: (Data) async -> Bool = { _ in false }
    @Environment(Core.self) private var core
    @State private var kind = What.photo
    @State private var choosing = false
    @State private var looking = false
    @State private var picked: PhotosPickerItem?
    /// What the camera has taken.
    @State private var shot: Data?
    @State private var chosen: Chosen?
    @State private var wrapped: Wrapped?
    @State private var clip: Clip?

    func body(content: Self.Content) -> some View {
        content
            .onChange(of: what) {
                guard let now = what else { return }
                (kind, what) = (now, nil)
                if now == .camera { look() } else { choosing = true }
            }
            // A film comes as it is: to make it anew is our work.
            .photosPicker(isPresented: $choosing, selection: $picked, matching: kind == .film ? .videos : .images, preferredItemEncoding: kind == .film ? .current : .automatic)
            // Together with the page: a cloud that answers late brings nothing into another chat.
            .task(id: picked) {
                guard let now = picked else { return }
                busy = true
                if kind == .film { await show(now) } else {
                    let raw = try? await now.loadTransferable(type: Data.self)
                    if !Task.isCancelled { if kind == .sticker { await wrap(raw) } else { await take { raw.flatMap { opened($0) } } } }
                }
                (busy, picked) = (false, nil)
            }
            // Only once, and as soon as nothing else lies over the chat: while one page is flying in, the system shows no other.
            .task(id: awaited) {
                guard awaited.id != nil, awaited.free, case .chat(chat, _)? = core.pages.last else { return }
                // Anything that begins meanwhile breaks it off.
                guard (try? await Task.sleep(for: .milliseconds(600))) != nil, awaited.free, let now = core.handed.first(where: { $0.chat == chat }) else { return }
                switch now.what {
                case .film(let film): (clip, core.handed) = (film, core.handed.filter { $0.id != now.id })
                case .photo(let file):
                    let image = await Task.detached { Opened(image: opened(file)) }.value.image
                    // It keeps its place until it is open: something else may have begun meanwhile.
                    guard !Task.isCancelled, awaited.free, core.handed.contains(where: { $0.id == now.id }) else { return }
                    core.handed.removeAll { $0.id == now.id }
                    Core.takeBack(file)
                    if let image { chosen = Chosen(image: image) } else { core.say(said("damaged")) }
                case .file, .set: break
                }
            }
            // While one page is leaving, the system shows no other.
            .fullScreenCover(isPresented: $looking, onDismiss: {
                guard let raw = shot else { return }
                (shot, busy) = (nil, true)
                Task {
                    await take { opened(raw) }
                    busy = false
                }
            }) {
                Camera { raw in (shot, looking) = (raw, false) }.ignoresSafeArea()
            }
            .sheet(item: $wrapped) { Wrapping(picture: $0, send: stick) }
            .fullScreenCover(item: $chosen) { EditPage(image: $0.image, mayVanish: mayVanish, send: send) }
            .sheet(item: $clip) { clip in ClipPage(clip: clip, chat: chat, mayVanish: mayVanish) { film(clip, $0, $1) } }
            .onChange(of: choosing || looking || chosen != nil || wrapped != nil || clip != nil) { _, now in over.wrappedValue = now }
    }

    /// What a photo or a film from another program waits for.
    private struct Awaited: Equatable {
        let id: UUID?
        let page: Page?
        let free: Bool
    }

    private var awaited: Awaited {
        // A circle that waits here or is being filmed is in the same player: first the person decides about it.
        let circle = !core.studio.knows(chat) || core.studio.take != nil || core.studio.reviews[chat]?.circle == true
        let mine = busy || choosing || looking || picked != nil || chosen != nil || wrapped != nil || clip != nil || over.wrappedValue
        return Awaited(id: core.handed.first { $0.chat == chat }?.id, page: core.pages.last, free: !circle && !mine && !core.closed && core.above == 0 && core.lacks == nil)
    }

    /// The first time the system asks whether we may.
    private func look() {
        Task { if await AVCaptureDevice.requestAccess(for: .video) { looking = true } else { await core.sayOnReturn(said("no_camera"), since: core.logins, aloud: false) } }
    }

    private func show(_ item: PhotosPickerItem) async {
        let file = try? await item.loadTransferable(type: Movie.self)?.file
        let new = if let file { await Clip(file) } else { Clip?.none }
        if let new, !Task.isCancelled { return clip = new }
        if let file { try? FileManager.default.removeItem(at: file) }
        if !Task.isCancelled { core.say(said("cannot_play")) }
    }

    private func wrap(_ raw: Data?) async {
        guard let raw, let (new, seen) = await Task.detached(operation: { sticky(raw).map { ($0, Opened(image: opened($0, side: 1024))) } }).value, let image = seen.image else { return core.say(said("damaged")) }
        wrapped = Wrapped(raw: new, image: image)
    }

    private func take(_ open: @escaping @Sendable () -> CGImage?) async {
        let image = await Task.detached { Opened(image: open()) }.value.image
        guard !Task.isCancelled else { return }
        if let image { chosen = Chosen(image: image) } else { core.say(said("damaged")) }
    }
}

/// A finished picture does not change, and any thread may have it.
private struct Opened: @unchecked Sendable { let image: CGImage? }

import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The longer side in a chat and in the panel.
private let wide = 176.0
private let small = 72.0

/// So many begin to move by themselves at once. Every point is counted by the processor.
@MainActor private enum Lanes { static var busy = 0; static let most = 2 }

/// A sticker, frame by frame. The frames are drawn on demand: all of them would take tens of megabytes.
struct Sticking: View {
    let size: CGSize
    /// So many times it plays by itself.
    let rounds: Int
    /// Grows when it is asked to play once more: then it does not wait for its turn.
    var asked = 0
    var foggy = false
    let open: @MainActor () async -> Moving?
    @Environment(Core.self) private var core
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var image: CGImage?

    var body: some View {
        ZStack { if let image { Image(decorative: image, scale: scale).resizable().scaledToFit().blur(radius: foggy ? 22 : 0).transition(.opacity) } }
            .frame(width: size.width, height: size.height)
            .task(id: asked) { await play() }
    }

    private func play() async {
        // No sharper than this, whatever the screen is.
        let side = Int32(min(max(size.width, size.height) * scale, 320))
        // Not kept: each holds a picture of its full size, and there may be hundreds of them.
        guard let reel = await open(), !Task.isCancelled else { return }
        if image == nil { image = await rest(reel, side) }
        guard !still, rounds > 0 || asked > 0, asked > 0 || Lanes.busy < Lanes.most else { return }
        Lanes.busy += 1
        defer { Lanes.busy -= 1 }
        for _ in 0..<(asked > 0 ? 1 : rounds) {
            while !Task.isCancelled, !core.closed {
                let begun = ContinuousClock.now
                guard let shot = await Task.detached(operation: { reel.next(side: side).map { (Drawn($0.picture), $0.ms) } }).value else { break }
                image = shot.0.image ?? image
                try? await Task.sleep(until: begun + .milliseconds(shot.1))
            }
        }
        // It rests as it is known.
        if !Task.isCancelled { image = await rest(reel, side) ?? image }
    }

    private func rest(_ reel: Moving, _ side: Int32) async -> CGImage? { await Task.detached { reel.still(side: side).map { Drawn($0.picture) } }.value?.image }
}

/// A finished picture does not change, and any thread may have it.
nonisolated private struct Drawn: @unchecked Sendable {
    let image: CGImage?

    /// Bytes of red, green, blue and alpha that is multiplied in already.
    init(_ p: Picture) {
        image = CGDataProvider(data: p.rgba as CFData).flatMap {
            CGImage(
                width: Int(p.width), height: Int(p.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(p.width) * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}

/// No larger than others and no larger than it is.
private func room(_ width: Int32, _ height: Int32) -> CGSize {
    let (w, h) = (Double(max(width, 1)), Double(max(height, 1)))
    let most = max(w, h, wide)
    return CGSize(width: wide * w / most, height: wide * h / most)
}

/// Any picture becomes a sticker, also one that moves. What the core does not read is drawn anew; so is a photo, whose turn it would not see.
nonisolated func sticky(_ raw: Data) -> Data? {
    let source = CGImageSourceCreateWithData(raw as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    let kind = source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
    if kind == .gif || kind == .webP || kind == .png { return raw }
    return opened(raw, side: 2048).flatMap { UIImage(cgImage: $0).pngData() }
}

/// What the others will see, before it is sent.
struct Wrapping: View {
    let picture: Wrapped
    let send: (Data) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Image(decorative: picture.image, scale: 1).resizable().scaledToFit().frame(maxWidth: wide * 1.5, maxHeight: wide * 1.5)
                .keyframeAnimator(initialValue: 0.6) { $0.scaleEffect($1) } keyframes: { _ in SpringKeyframe(1, duration: 0.6, spring: .bouncy) }
                .accessibilityLabel(said("sticker"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(said("own_sticker"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(said("send"), systemImage: "arrow.up", role: .confirm) {
                            busy = true
                            Task {
                                if await send(picture.raw) { dismiss() }
                                busy = false
                            }
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("send-sticker")
                    }
                }
        }
        .presentationDetents([.medium])
    }
}

/// A picture that is about to become a sticker.
struct Wrapped: Identifiable {
    let id = UUID()
    let raw: Data
    let image: CGImage
}

/// A sticker in a chat. One of the program is only looked at.
struct Stuck: View {
    let letter: Letter
    let chat: Int64
    /// A picture from somebody may show anything. What one sends oneself is known.
    let veiled: Bool
    let open: () -> Void
    @Environment(Core.self) private var core
    @State private var asked = 0

    var body: some View {
        switch letter.content {
        case .sticker(let set, let number, let emoji):
            // A newer version of the program has more of them.
            if stickerName(set: set, number: number) == nil { Text(emoji).font(.system(size: 64)) } else {
                Sticking(size: CGSize(width: wide, height: wide), rounds: 3) { await Task.detached { ourSticker(set: set, number: number) }.value }
            }
        case .ownSticker(_, let width, let height, let ms, let ready):
            let size = room(width, height)
            ZStack {
                if ready {
                    Sticking(size: size, rounds: ms > 0 && !veiled ? 3 : 0, asked: asked, foggy: veiled) { await core.ask { [chat, seq = letter.seq] in try $0.openSticker(chat: chat, seq: seq) } }
                }
                if !ready || letter.percent != nil { Passage(letter: letter, chat: chat) }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
            .onTapGesture(perform: open)
            .onChange(of: veiled) { if ms > 0, !veiled { asked += 1 } }
        default: EmptyView()
        }
    }
}

extension StickerAbout {
    /// Its word in the set, and the emoji that bring it up. A single one has neither.
    var spoken: String { name.isEmpty ? said("sticker") : "\(name) \(emoji.joined())" }
}

/// One to choose: a tap sends it.
private struct Pick: View {
    let fit: StickerFit
    let rounds: Int
    let tap: () -> Void
    @Environment(Core.self) private var core

    var body: some View {
        Button(action: tap) {
            Sticking(size: CGSize(width: small, height: small), rounds: rounds) { await core.ask { [place = fit.place] in try $0.stickerAt(place: place) } }.padding(4).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fit.about.spoken)
    }
}

/// What goes with the only emoji in the field.
struct Matching: View {
    let text: String
    /// A sticker, and the text it goes with.
    let send: (StickerPlace, String) -> Void
    @Environment(Core.self) private var core
    @State private var fits: [StickerFit] = []
    @State private var found = ""

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 4) { ForEach(fits, id: \.place) { fit in Pick(fit: fit, rounds: 1) { send(fit.place, found) }.transition(.scale.combined(with: .opacity)) } }.padding(.horizontal, 8)
        }
        // They still belong to what stood there before.
        .disabled(found != text)
        .scrollIndicators(.hidden)
        .frame(height: fits.isEmpty ? 0 : small + 16)
        .glassEffect(fits.isEmpty ? .identity : .regular, in: .rect(cornerRadius: 24, style: .continuous))
        .animation(.leap, value: fits)
        .task(id: text) {
            // Long words are no name of a sticker.
            guard !text.isBlank, text.count <= 40 else { return fits = [] }
            let now = await core.ask { [text] in try $0.matchingStickers(text: text) } ?? []
            if !Task.isCancelled { (fits, found) = (now, text) }
        }
    }
}

extension StickerSet {
    var called: String { source == .mine ? said("my_stickers") : name }
}

/// All the stickers, set by set: ours and those the person has added.
struct Shelf: View {
    let send: (StickerPlace) -> Void
    @Environment(Core.self) private var core
    @Environment(\.openURL) private var go
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var sets: [StickerSet] = []
    @State private var opened: Shown?
    @State private var adding = false
    @State private var removing: StickerPlace?
    @State private var place = ScrollPosition(idType: Source.self)

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(sets, id: \.source) { set in
                    SwiftUI.Group {
                        if case .kept(let id) = set.source {
                            Button { opened = Shown(place: .kept(id)) } label: {
                                HStack {
                                    Text(set.called)
                                    Image(systemName: "info.circle")
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(said("pack_open"))
                        } else {
                            Text(set.called)
                        }
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.faint).padding(.top, 12).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                    .id(set.source)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: small + 8), spacing: 2)], spacing: 2) {
                        ForEach(set.stickers, id: \.place) { fit in
                            if set.source == .mine {
                                Pick(fit: fit, rounds: 0) { send(fit.place) }.contextMenu { Button(said("remove"), systemImage: "trash", role: .destructive) { removing = fit.place } }
                            } else {
                                Pick(fit: fit, rounds: 0) { send(fit.place) }
                            }
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 12)
        }
        .scrollPosition($place, anchor: .top)
        .safeAreaBar(edge: .bottom) { below }
        .task(id: core.sets) { if let now = await core.ask({ try $0.stickerSets() }) { withAnimation(.glide) { sets = now } } }
        .lies(above: opened != nil || adding || removing != nil)
        .sheet(item: $opened) { PackPage(place: $0.place) }
        .fileImporter(isPresented: $adding, allowedContentTypes: [.data]) { if let file = try? $0.get() { opened = Shown(place: .file(file)) } }
        .sure(said("sticker_remove_sure"), said("pack_remove_about"), said("remove"), Binding { removing != nil } set: { if !$0 { removing = nil } }) {
            guard let at = removing else { return }
            Task {
                _ = await core.ask { try $0.removeSticker(number: at.number) }
                core.sets += 1
            }
        }
    }

    private var below: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(sets, id: \.source) { set in
                        if let first = set.stickers.first?.place {
                            Button { withAnimation(still ? nil : .glide) { place.scrollTo(id: set.source, anchor: .top) } } label: {
                                Sticking(size: CGSize(width: 34, height: 34), rounds: 0) { await core.ask { try $0.stickerAt(place: first) } }.id(first).padding(5)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(set.called)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
            .frame(height: 48)
            Button(said("add_pack"), systemImage: "plus") { adding = true }.frame(width: 44, height: 44)
            Button(said("make_pack"), systemImage: "paintbrush.pointed") { if let site = URL(string: stickerMaker()) { go(site) } }.frame(width: 44, height: 44)
        }
        .labelStyle(.iconOnly)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 12)
    }
}

/// Where a set of stickers is.
enum PackPlace: Hashable {
    case kept(Int64)
    case letter(Int64, seq: Int64)
    case file(URL)
}

/// A set that is being looked at.
struct Shown: Identifiable {
    let id = UUID()
    let place: PackPlace
}

/// A set in a letter: how it is called, how many stickers there are and the first of them.
struct Parcel: View {
    let letter: Letter
    let name: String
    let count: Int32
    let ready: Bool
    let chat: Int64
    @Environment(Core.self) private var core

    var body: some View {
        HStack(spacing: 12) {
            if !ready || letter.percent != nil {
                Passage(letter: letter, chat: chat)
            } else if letter.outgoing {
                Sticking(size: CGSize(width: 56, height: 56), rounds: 1) { await core.ask { [chat, seq = letter.seq] in try $0.setIn(chat: chat, seq: seq).open(number: 0) } ?? nil }
            } else {
                // Somebody's picture may show anything: whatever the settings say, it waits until the set is opened.
                Image(systemName: "face.smiling").font(.title2).foregroundStyle(Ink.onWarmSoft).frame(width: 56, height: 56).background(Ink.warmSoft, in: .rect(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(said("sticker_count", Int(count))).font(.caption).opacity(0.7)
            }
        }
        .frame(minWidth: 200, alignment: .leading)
    }
}

/// A whole set, to be looked through, added, passed on or saved.
struct PackPage: View {
    let place: PackPlace
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var pack: StickerPack?
    @State private var wrong = ""
    /// The number under which it is kept here, or a negative one.
    @State private var kept: Int64?
    @State private var busy = false
    @State private var leaving = false
    @State private var passing = false
    @State private var lent: URL?
    /// The copy that is being made for the system.
    @State private var lending: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                if !wrong.isEmpty { Warning(wrong).bare() } else if let pack { inside(pack) } else { ProgressView().bare() }
            }
            .page(pack?.name() ?? said("pack"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
            .animation(.glide, value: kept)
            .modifier(Saving(file: $lent))
        }
        .task { await load() }
        .task {
            // With its letter goes what was in it. What has been kept is a copy of its own.
            guard case .letter(let chat, let seq) = place else { return }
            await core.watch(chat) { try $0.isHere(chat: chat, seq: seq) } then: { here in if !here { dismiss() } }
        }
        .onDisappear { lending?.cancel() }
        .task(id: Key(full: pack?.full(), sets: core.sets)) {
            guard let full = pack?.full(), let sets = await core.ask({ try $0.stickerSets() }) else { return }
            kept = sets.lazy.filter { $0.full == full }.compactMap { if case .kept(let id) = $0.source { id } else { nil } }.first ?? -1
        }
    }

    private struct Key: Equatable {
        let full: String?
        let sets: Int
    }

    @ViewBuilder private func inside(_ pack: StickerPack) -> some View {
        let all = pack.stickers()
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 12) {
                ForEach(all.indices, id: \.self) { i in Sample(about: all[i]) { await Task.detached { pack.open(number: Int32(i)) }.value } }
            }
            .padding(.vertical, 8)
        } header: {
            Text(said("sticker_count", all.count))
        }
        if kept == -1 {
            Main(said("pack_add"), busy: busy) {
                busy = true
                Task {
                    if await core.ask({ try $0.addSet(pack: pack) }) != nil { core.say(said("pack_added")) }
                    core.sets += 1
                    busy = false
                }
            }
            .bare()
        }
        Section {
            Button(said("pack_send"), systemImage: "paperplane") { passing = true }
            Button(said("to_phone"), systemImage: "square.and.arrow.down") {
                // A second one would leave the copy of the first behind.
                guard lending == nil else { return }
                lending = Task {
                    defer { lending = nil }
                    guard let new = await core.lend(pack) else { return }
                    if Task.isCancelled { Core.takeBack(new) } else { lent = Core.first(lent, new) }
                }
            }
            if let kept, kept >= 0 {
                Button(said("pack_remove"), systemImage: "trash", role: .destructive) { leaving = true }.tint(Ink.error)
                    .sure(said("pack_remove_sure"), said("pack_remove_about"), said("pack_remove"), $leaving) {
                        Task {
                            _ = await core.ask { try $0.removeSet(id: kept) }
                            core.sets += 1
                            if case .kept = place { dismiss() }
                        }
                    }
            }
        }
        .sheet(isPresented: $passing) {
            Chooser { chat in
                Task {
                    guard await core.ask({ try $0.sendSet(chat: chat, to: nil, pack: pack) }) != nil else { return }
                    dismiss()
                    core.visit(chat)
                }
            }
        }
        Section {
            Text(pack.full()).font(.footnote.monospaced()).textSelection(.enabled)
        } header: {
            Text(said("pack_full"))
        } footer: {
            Text(said("pack_full_about"))
        }
    }

    private func load() async {
        let (found, trouble): (StickerPack?, String) = switch place {
        case .kept(let id): (await core.ask { try $0.keptSet(id: id) }, "")
        case .letter(let chat, let seq): (await core.ask { try $0.setIn(chat: chat, seq: seq) }, "")
        case .file(let file): await Task.detached { Self.read(file) }.value
        }
        // Said already, and there is nothing to show.
        guard let found else {
            if trouble.isEmpty { dismiss() } else { wrong = trouble }
            return
        }
        // A set is not shown in part: with one sticker damaged there is nothing to add or to give away.
        let bad = await Task.detached { () -> String in
            do { try found.check() } catch Trouble.Said(let message) { return message } catch { return "!" }
            return ""
        }.value
        if bad.isEmpty { pack = found } else { wrong = bad == "!" ? said("damaged") : bad }
    }

    nonisolated static func read(_ file: URL) -> (StickerPack?, String) {
        var raw: Data?
        try? Gift(file).read { now in
            let from = try FileHandle(forReadingFrom: now)
            defer { try? from.close() }
            // One byte too many is enough to refuse it.
            raw = try from.read(upToCount: Int(heaviestPack()) + 1)
        }
        guard let raw else { return (nil, said("file_failed")) }
        do { return (try openPack(name: file.lastPathComponent, file: raw), "") } catch Trouble.Said(let message) { return (nil, message) } catch { return (nil, said("damaged")) }
    }
}

/// One of a set that is looked through: a tap plays it once more.
private struct Sample: View {
    let about: StickerAbout
    let open: @MainActor () async -> Moving?
    @State private var asked = 0

    var body: some View {
        Button { asked += 1 } label: {
            VStack(spacing: 2) {
                Sticking(size: CGSize(width: 88, height: 88), rounds: 1, asked: asked, open: open)
                Text(about.name).font(.caption.weight(.medium)).lineLimit(1)
                Text(about.emoji.joined()).font(.subheadline).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(about.spoken)
    }
}

/// Where to send something.
struct Chooser: View {
    let choose: (Int64) -> Void
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List((core.talks ?? []).filter(\.ready)) { talk in
                Button {
                    dismiss()
                    choose(talk.id)
                } label: {
                    HStack(spacing: 12) {
                        Face(talk: talk, size: 40)
                        Text(talk.title).foregroundStyle(Color.primary)
                    }
                }
            }
            .page(said("pack_send"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

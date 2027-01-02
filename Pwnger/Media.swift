import SwiftUI

/// All of it but the disappearing letters that were not seen in the chat yet: their time starts only there.
nonisolated private func kept(_ s: Session, _ chat: Int64) throws -> [Letter] { try s.gallery(chat: chat).filter { !$0.unseen } }

/// The way to them from the page of a chat, with how many there are.
struct Shelves: View {
    let chat: Int64
    @Environment(Core.self) private var core
    @State private var all: [Letter] = []

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Kept.allCases, id: \.self) { kind in
                let count = all.count { kind.holds($0.content) }
                Button { core.go(.media(chat, kind)) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: kind.sign).font(.title3).foregroundStyle(count > 0 ? Ink.primary : Ink.faint)
                        Text(kind.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                        Text("\(count)").font(.caption2).foregroundStyle(Ink.faint).contentTransition(.numericText())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Ink.card, in: .rect(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .accessibilityLabel("\(kind.title): \(count)")
            }
        }
        .animation(.glide, value: all.count)
        .task { await core.watch(chat) { [chat] in try kept($0, chat) } then: { all = $0 } }
    }
}

struct MediaPage: View {
    let chat: Int64
    @State var kind: Kept
    @Environment(Core.self) private var core
    @Environment(Player.self) private var player
    @State private var all: [Letter]?
    @State private var lent: URL?

    var body: some View {
        let here = (all ?? []).filter { kind.holds($0.content) }
        ScrollView {
            SwiftUI.Group {
                if kind == .photos || kind == .videos {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 4)], spacing: 4) { ForEach(here) { Tile(letter: $0, chat: chat) } }
                } else {
                    LazyVStack(spacing: 6) { ForEach(here) { line($0) } }
                }
            }
            .padding(12)
            .id(kind)
            .transition(.opacity)
        }
        .overlay { if all != nil, here.isEmpty { ContentUnavailableView(said("nothing_here"), systemImage: kind.sign) } }
        .safeAreaBar(edge: .top) {
            Picker(said("sent_here"), selection: $kind.animation(.glide)) { ForEach(Kept.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .page(said("sent_here"))
        .modifier(Saving(file: $lent))
        .task {
            await core.watch(chat) { [chat] in try kept($0, chat) } then: { now in
                withAnimation(.glide) { all = now }
                // The sound of a letter that is gone must not go on.
                if let heard = player.letter, !now.contains(where: { $0.seq == heard }) { player.stop() }
            }
        }
        .onDisappear { player.stop() }
        .onChange(of: core.closed) { if core.closed { player.stop() } }
    }

    private func line(_ m: Letter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch m.content {
            case .voice(let blob, let ms, let ready):
                Voicing(letter: m, blob: blob, ms: ms, ready: ready, chat: chat, open: {
                    if player.playing == blob { player.stop() } else { player.play(blob, letter: m.seq) { await core.ask { try $0.voice(blob: blob) } } }
                }) {}
            case .file(let blob, let name, let size, let ready):
                Filed(letter: m, name: name, size: size, ready: ready, chat: chat).contentShape(.rect).onTapGesture {
                    guard ready else { return }
                    Task {
                        let new = await core.lend(blob, as: name)
                        lent = Core.first(lent, new)
                    }
                }
                .accessibilityElement(children: ready ? .combine : .contain)
                .accessibilityAddTraits(ready ? .isButton : [])
            default: EmptyView()
            }
            Text([m.outgoing ? said("you") : m.from, moment(m.timeMs)].compactMap(\.self).joined(separator: " · ")).font(.caption2).foregroundStyle(Ink.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Ink.card, in: .rect(cornerRadius: 20, style: .continuous))
    }
}

private func moment(_ ms: Int64) -> String { Date(timeIntervalSince1970: Double(ms) / 1000).formatted(date: .abbreviated, time: .shortened) }

/// A photo or a film. What has not come yet leads to its letter, and so does a circle: that one plays in its chat.
private struct Tile: View {
    let letter: Letter
    let chat: Int64
    @Environment(Core.self) private var core
    @Environment(\.flights) private var flights
    @State private var image: CGImage?

    private var photo: Int64? { if case .photo(let blob, _, _, true) = letter.content { blob } else { nil } }

    private var film: Int64? { if case (let blob, true)? = letter.content.file, letter.content.film != nil { blob } else { nil } }

    private var ms: Int64? {
        switch letter.content {
        case .video(_, _, _, let ms, _, _), .circle(_, let ms, _, _): ms
        default: nil
        }
    }

    var body: some View {
        Button {
            if let photo { core.go(.photo(chat, seq: letter.seq, blob: photo)) } else if let film, !letter.content.isCircle { core.go(.watch(chat, seq: letter.seq, blob: film)) } else { core.pages = [.chat(chat, at: letter.seq)] }
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image { Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: core.settings.blur ? 12 : 0).transition(.opacity) } else { Image(systemName: photo != nil ? "photo" : film != nil ? "film" : "arrow.down").foregroundStyle(Ink.faint) }
                }
                .overlay(alignment: .bottomLeading) { if let ms { Text(length(ms)).font(.caption2).padding(.horizontal, 7).padding(.vertical, 2).overPicture(true).padding(6) } }
                .background(Ink.theirs)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .flies(letter.content.file?.blob ?? letter.seq, flights)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(letter.content.gist), \(moment(letter.timeMs))")
        .animation(.glide, value: image == nil)
        .task(id: letter.content.file?.ready) {
            guard image == nil else { return }
            if let photo { image = await core.picture(photo, side: 256) } else if let film { image = await core.still(film) }
        }
    }
}

/// The search in a chat: from new letters to old ones.
struct Seek: View {
    let chat: Int64
    /// Goes to this letter.
    let aim: (Int64) -> Void
    let close: () -> Void
    @Environment(Core.self) private var core
    @State private var words = ""
    @State private var found: [Int64]?
    @State private var chosen: Int64?
    @FocusState private var here: Bool
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let all = found ?? []
        let place = all.firstIndex { $0 == chosen } ?? 0
        let count = Text(all.isEmpty ? said("not_found") : "\(place + 1)/\(all.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Ink.faint).contentTransition(.numericText())
        // Large letters leave no room for it beside the field, and the words are long in some languages.
        let below = all.isEmpty || type.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint).accessibilityHidden(true)
                TextField(said("search"), text: $words).focused($here).autocorrectionDisabled().submitLabel(.search)
                if !all.isEmpty {
                    if !below { count.fixedSize() }
                    Button(said("older"), systemImage: "chevron.up") { choose(all[place + 1]) }.disabled(chosen == nil || place + 1 >= all.count)
                    Button(said("newer"), systemImage: "chevron.down") { choose(all[place - 1]) }.disabled(chosen == nil || place == 0)
                }
                Button(said("close"), systemImage: "xmark", action: close)
            }
            .frame(minHeight: 48)
            if found != nil, below { count.padding(.bottom, 12) }
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 16)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        .animation(.glide, value: found)
        .onAppear { here = true }
        // Other words, and the way to what they find begins anew.
        .onChange(of: words) { chosen = nil }
        .task(id: words) {
            guard (try? await Task.sleep(for: .milliseconds(250))) != nil else { return }
            guard !words.isBlank else { return found = nil }
            // Letters come and disappear while the search is open.
            await core.watch(chat) { [words, chat] in try $0.search(words: words, chat: chat).map(\.letter.seq) } then: { now in
                if let first = now.first, chosen.map({ !now.contains($0) }) ?? true { choose(first) }
                found = now
                await core.rest { if case .chat(chat, _) = core.pages.last { true } else { false } }
            }
        }
    }

    private func choose(_ seq: Int64) {
        chosen = seq
        aim(seq)
    }
}

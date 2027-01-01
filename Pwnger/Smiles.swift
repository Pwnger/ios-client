import SwiftUI

/// All the emoji on a page of their own.
struct Board: View {
    /// The ones that are ours already.
    let marked: Set<String>
    let choose: (String) -> Void
    @Environment(\.dismiss) private var close
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            Signs(marked: marked, typed: typed) {
                close()
                choose($0)
            }
            .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: said("search"))
            .autocorrectionDisabled()
            .navigationTitle(said("more_reactions"))
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { close() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// All the emoji, by kinds and by name.
private struct Signs: View {
    var marked: Set<String> = []
    /// The name that is sought.
    let typed: String
    let pick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var kinds: [Smiles] = []
    @State private var found: [String]?
    @State private var place = ScrollPosition(idType: String.self)

    private var known: [String: Smile] { Dictionary(kinds.flatMap(\.all).map { ($0.text, $0) }) { one, _ in one } }

    var body: some View {
        let known = known
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if let found {
                    if found.isEmpty { Text(said("not_found")).foregroundStyle(Ink.faint).frame(maxWidth: .infinity).padding(40) }
                    grid(found.map { known[$0] ?? Smile(text: $0, name: $0, others: []) })
                } else {
                    kind(said("often_used"), usualReactions().map { known[$0] ?? Smile(text: $0, name: $0, others: []) })
                    ForEach(kinds, id: \.name) { kind($0.name, $0.all) }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 12)
        }
        .scrollPosition($place, anchor: .top)
        .safeAreaBar(edge: .bottom) {
            if found == nil {
                HStack(spacing: 0) {
                    ForEach(kinds, id: \.name) { kind in
                        Button { withAnimation(still ? nil : .glide) { place.scrollTo(id: kind.name, anchor: .top) } } label: {
                            Text(kind.sign).font(.title3).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(kind.name)
                    }
                }
                .padding(.horizontal, 10)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
            }
        }
        .task { [language = said("language_tag")] in kinds = await Task.detached { allSmiles(language: language) }.value }
        .task(id: typed) {
            guard !typed.isBlank else { return found = nil }
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            let now = await Task.detached { [typed] in findSmiles(words: typed) }.value
            if !Task.isCancelled { withAnimation(.glide) { found = now } }
        }
    }

    @ViewBuilder private func kind(_ name: String, _ all: [Smile]) -> some View {
        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.faint).padding(.top, 12).accessibilityAddTraits(.isHeader).id(name)
        grid(all)
    }

    private func grid(_ all: [Smile]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 2)], spacing: 2) {
            ForEach(all, id: \.text) { smile in
                sign(smile.text, smile.name).contextMenu {
                    // The same with other colours of the skin.
                    ForEach(smile.others, id: \.self) { other in Button(other) { pick(other) } }
                }
            }
        }
    }

    private func sign(_ text: String, _ name: String) -> some View {
        Button { pick(text) } label: {
            Text(text).font(.title).minimumScaleFactor(0.3).frame(width: 44, height: 44).background(marked.contains(text) ? Ink.warmSoft : .clear, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

enum Panel: Hashable { case smiles, stickers }

/// The panel in place of the keyboard: the emoji with a search, and the stickers.
struct Tray: View {
    @Binding var now: Panel
    let tall: Double
    let insert: (String) -> Void
    let erase: () -> Void
    let stick: (StickerPlace) -> Void
    @State private var typed = ""
    @FocusState private var seeking: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if now == .smiles {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.faint).accessibilityHidden(true)
                        TextField(said("search"), text: $typed).focused($seeking).autocorrectionDisabled().submitLabel(.search)
                        if !typed.isEmpty { Button(said("clear"), systemImage: "xmark.circle.fill") { typed = "" }.labelStyle(.iconOnly).foregroundStyle(Ink.faint) }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Ink.ground.opacity(0.6), in: .capsule)
                    Button(said("erase_sign"), systemImage: "delete.backward", action: erase).labelStyle(.iconOnly).foregroundStyle(Ink.faint).frame(width: 40, height: 40)
                }
            }
            .padding(.horizontal, 12)
            ZStack {
                if now == .smiles { Signs(typed: typed, pick: insert).transition(.opacity) } else { Shelf(send: stick).transition(.opacity) }
            }
            .frame(maxHeight: .infinity)
            if !seeking {
                Picker(said("smiles"), selection: $now.animation(.glide)) {
                    Text(said("smiles")).tag(Panel.smiles)
                    Text(said("stickers")).tag(Panel.stickers)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
            }
        }
        .padding(.vertical, 10)
        // Over the keyboard, while somebody types a name, there is less room.
        .frame(height: seeking ? 220 : tall)
        .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
        .animation(.glide, value: seeking)
    }
}

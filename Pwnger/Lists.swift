import SwiftUI

/// So many faces stand by a point, and a plus if there are more people.
private let faces = 2

extension Ticked {
    var called: String { mine ? said("you") : name.isEmpty ? said("former_member") : name }
}

/// A photo of whoever has ticked, or the first letter of the name.
private struct Who: View {
    let of: Ticked
    let size: Double
    @Environment(Core.self) private var core
    @State private var own: Image?

    var body: some View {
        ZStack {
            if let talk = core.talks?.first(where: { $0.id == of.contact && !of.mine }) {
                Face(talk: talk, size: size, dot: false)
            } else if let own {
                own.resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle)
            } else {
                Circle().fill(Ink.warmSoft)
                if of.mine { Image(systemName: "person.fill").font(.system(size: size * 0.5)) } else { Text(of.called.prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .bold)) }
            }
        }
        .foregroundStyle(Ink.onWarmSoft)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task {
            guard of.mine, let blob = await core.ask({ try $0.card().photo?.blob }) ?? nil else { return }
            own = await core.picture(blob, side: 256).map { Image(decorative: $0, scale: 1) }
        }
    }
}

/// A list in a letter: everybody in the chat ticks it.
struct Points<Foot: View>: View {
    let letter: Letter
    let list: Listed
    let chat: Int64
    /// We may tick it.
    let may: Bool
    @ViewBuilder let foot: Foot
    @Environment(Core.self) private var core
    @State private var asked: Point?

    private struct Point: Identifiable { let id: Int }

    var body: some View {
        let done = list.points.indices.count { !letter.ticked($0).isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(list.title.isEmpty ? said("checklist") : list.title).font(.headline)
                Spacer(minLength: 0)
                Text(said("count_of", done, list.points.count)).font(.caption.monospacedDigit()).opacity(0.7).contentTransition(.numericText())
            }
            ProgressView(value: Double(done), total: Double(max(list.points.count, 1))).tint(Ink.primary)
            ForEach(list.points.indices, id: \.self) { i in
                let people = letter.ticked(i)
                HStack(spacing: 8) {
                    Button { core.tick(chat, letter, i) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            // Ticked only by others it is pale: a tap adds our own.
                            Image(systemName: people.isEmpty ? "circle" : "checkmark.circle.fill")
                                .contentTransition(.symbolEffect(.replace))
                                .foregroundStyle(people.contains(where: \.mine) ? Ink.primary : Ink.faint)
                                .imageScale(.large)
                            Text(list.points[i]).strikethrough(!people.isEmpty).opacity(people.isEmpty ? 1 : 0.7).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 36)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!may)
                    if !people.isEmpty { Crowd(people: people) { asked = Point(id: i) }.transition(.scale.combined(with: .opacity)) }
                }
            }
            HStack {
                Spacer()
                foot
            }
        }
        .frame(minWidth: 220)
        .animation(.leap, value: letter.ticks)
        .lies(above: asked != nil)
        .sheet(item: $asked) { People(point: list.points[$0.id], people: letter.ticked($0.id)) }
    }
}

/// One lies a little over another; a tap shows everybody.
private struct Crowd: View {
    let people: [Ticked]
    let ask: () -> Void

    var body: some View {
        Button(action: ask) {
            HStack(spacing: -8) {
                ForEach(people.prefix(faces), id: \.self) { Who(of: $0, size: 22).padding(1.5).background(Ink.ground, in: .circle).transition(.scale) }
                if people.count > faces { Image(systemName: "plus").font(.caption2.weight(.bold)).frame(width: 25, height: 25).background(Ink.warmSoft, in: .circle).foregroundStyle(Ink.onWarmSoft) }
            }
            .frame(minHeight: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Everybody who has ticked this point.
private struct People: View {
    let point: String
    let people: [Ticked]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(point) {
                    ForEach(people, id: \.self) { one in
                        HStack(spacing: 12) {
                            Who(of: one, size: 36)
                            Text(one.called)
                        }
                    }
                }
            }
            .navigationTitle(said("who_ticked"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // The last one may take the tick away meanwhile.
        .onChange(of: people.isEmpty) { if people.isEmpty { dismiss() } }
    }
}

/// Writes a list. What is written waits for the next time if it is not sent.
struct ListPage: View {
    let chat: Int64
    /// `false` — it has not gone and is still here.
    let send: (Listed) async -> Bool
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var paper: Sheaf?
    @State private var busy = false
    @FocusState private var at: Int?

    var body: some View {
        NavigationStack {
            Form {
                if let paper {
                    Section {
                        line(said("list_title"), paper.title, -1) { self.paper?.title = $0 }.font(.headline)
                    }
                    Section {
                        ForEach(paper.lines) { one in
                            HStack {
                                Image(systemName: "circle").foregroundStyle(Ink.faint).accessibilityHidden(true)
                                line(said("point"), one.words, one.id) { self.paper?.write(one.id, $0) }
                                if !one.words.isEmpty {
                                    Button(said("remove_point"), systemImage: "xmark") { withAnimation(.glide) { self.paper?.remove(one.id) } }
                                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Ink.faint)
                                }
                            }
                        }
                    } footer: {
                        Text(said("count_of", paper.list.points.count, paper.most)).contentTransition(.numericText()).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .animation(.glide, value: paper?.lines.count)
            .disabled(busy)
            .navigationTitle(said("new_checklist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(said("send"), systemImage: "arrow.up", role: .confirm, action: go).disabled(busy || paper?.list.points.isEmpty != false).accessibilityIdentifier("send-list")
                }
            }
        }
        .task {
            while paper == nil, !Task.isCancelled {
                // Not read: writing now would land on top of it.
                if let old = await core.listDraft(chat) { paper = Sheaf(old, most: Int(mostPoints())) } else { try? await Task.sleep(for: .seconds(1)) }
            }
            at = paper?.lines.last?.id
        }
        .onChange(of: paper?.list) { old, now in if old != nil, let now, !busy { core.keepList(chat, now) } }
    }

    private func line(_ label: String, _ text: String, _ id: Int, _ change: @escaping (String) -> Void) -> some View {
        // The core would cut it as well; here the end has to be seen.
        TextField(label, text: Binding { text } set: { change(String(String.UnicodeScalarView($0.unicodeScalars.prefix(Int(longestPoint()))))) })
            .focused($at, equals: id)
            .submitLabel(.next)
            .onSubmit { at = paper?.after(id) }
    }

    private func go() {
        guard let list = paper?.list, !busy else { return }
        busy = true
        Task {
            if await send(list) { dismiss() }
            busy = false
        }
    }
}

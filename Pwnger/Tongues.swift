import SwiftUI

/// The code under which the general package is asked for.
private let general = "en"

/// What both pages ask about: the language to translate into, and the way a download is to come.
@MainActor @Observable
private final class Asks {
    var picking = false
    /// A question has to wait until the list is gone.
    var picked: Wish?
    var wish: Wish?

    /// `code` is a language of others or the general package. What is on its way may be asked for another way.
    func take(_ code: String, _ name: String, _ now: Tongues, _ offers: [TongueOffer]) {
        // Nothing can be downloaded before it is known for what.
        guard let own = offers.first(where: { $0.code == now.own })?.own else { return picking = true }
        // What is here already does not come a second time.
        func left(_ one: TongueHere) -> Int64 { max(one.size - one.got, 0) }
        let here = now.all.first(where: \.own)
        let along = code != general && here == nil
        let read = code == general ? 0 : now.all.first { !$0.own && $0.code == code }.map(left) ?? offers.first { $0.code == code }?.read ?? 0
        wish = Wish(name: name, size: read + (along || code == general ? here.map(left) ?? own : 0), along: along) { try $0.takeTongue(code: code, direct: $1) }
    }
}

/// A download. `along`: the general package comes with it.
private struct Wish {
    let name: String
    let size: Int64
    let along: Bool
    let take: @Sendable (Session, Bool) throws -> Void
}

/// The name in the language of the phone.
func called(_ code: String) -> String {
    Locale.current.localizedString(forIdentifier: code).map { $0.prefix(1).localizedUppercase + $0.dropFirst() } ?? code
}

/// The language letters are turned into on this phone, and what has been downloaded for it.
struct TonguesPage: View {
    @Environment(Core.self) private var core
    @State private var now: Tongues?
    @State private var offers: [TongueOffer] = []
    @State private var asks = Asks()
    @State private var removing: TongueHere?

    var body: some View {
        Form {
            Section { Text(said("translation_about")).foregroundStyle(Ink.faint).bare() }
            if let now {
                if let trouble = now.trouble { Section { Warning(trouble).bare() } }
                Section {
                    Button { asks.picking = true } label: {
                        LabeledContent { Text(now.own.map(called) ?? said("tongue_choose")) } label: { Label(said("translate_into"), systemImage: "globe").foregroundStyle(Color.primary) }
                    }
                    .accessibilityIdentifier("tongue-into")
                } footer: {
                    if now.own == nil { Text(said("tongue_no_way")) }
                }
                Section {
                    if now.all.isEmpty { Text(said("tongues_none")).foregroundStyle(Ink.faint) }
                    ForEach(now.all, id: \.place) { one in row(one, now) }
                } header: {
                    HStack {
                        Text(said("tongues_here"))
                        Spacer()
                        Button(said("tongues_get"), systemImage: "arrow.down.circle") { core.go(.languages(nil)) }
                            .labelStyle(.iconOnly).font(.title2).tint(Ink.primary).frame(width: 44, height: 44).contentShape(.rect)
                            .symbolEffect(.pulse.byLayer, options: .repeat(.continuous), isActive: now.all.isEmpty)
                            .symbolEffect(.breathe, options: .repeat(.continuous), isActive: now.all.isEmpty)
                            .accessibilityIdentifier("tongues-get")
                    }
                } footer: {
                    Text(said("tongues_about"))
                }
                if now.all.contains(where: { !$0.ready && !$0.direct }), core.status?.link != .ready { Section { Text(said("tongue_waits")).font(.subheadline).foregroundStyle(Ink.faint).bare() } }
            }
        }
        .page(said("translation"))
        .animation(.glide, value: now)
        .task { await core.watch(Core.tongues) { try $0.tongues() } then: { now = $0 } }
        .task { offers = await core.ask { $0.tongueOffers() } ?? [] }
        .modifier(Questions(asks: asks, now: now, offers: offers))
        .sure(removing.map { said("tongue_remove", name($0)) } ?? "", said(removing?.own == true ? "general_remove_about" : "tongue_remove_about"), said("delete"), Binding { removing != nil } set: { if !$0 { removing = nil } }) {
            guard let gone = removing else { return }
            core.tell { try $0.removeTongue(code: gone.own ? general : gone.code) }
        }
    }

    private func name(_ one: TongueHere) -> String { one.own ? said("general_package") : one.name }

    private func row(_ one: TongueHere, _ now: Tongues) -> some View {
        let much = one.ready ? weight(one.size) : said("size_of", weight(one.got), weight(one.size))
        return HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(name(one)).foregroundStyle(Color.primary)
                    Text(one.own ? said("general_about", called(one.code), much) : much)
                        .font(.caption.monospacedDigit()).foregroundStyle(Ink.faint).contentTransition(.numericText(value: Double(one.got)))
                }
            } icon: {
                Image(systemName: one.own ? "globe" : "translate").foregroundStyle(Ink.primary)
            }
            Spacer()
            if !one.ready { Way(had: one, name: name(one)) { asks.take(one.own ? general : one.code, name(one), now, offers) }.transition(.scale.combined(with: .opacity)) }
            Button(said("tongue_remove", name(one)), systemImage: "trash") { removing = one }.labelStyle(.iconOnly).buttonStyle(.borderless).tint(Ink.faint).frame(width: 44, height: 44)
        }
    }
}

private extension TongueHere {
    /// The general package may be of a language that is also here as one of others.
    var place: String { own ? general : code }
}

/// All languages there are, each with its button. The `sought` one stands first: somebody has written in it.
struct LanguagesPage: View {
    let sought: String?
    @Environment(Core.self) private var core
    @State private var now: Tongues?
    @State private var offers: [TongueOffer] = []
    @State private var asks = Asks()
    @State private var typed = ""

    var body: some View {
        List {
            if let now {
                // At first the package, then the language it was all about.
                let package = now.all.first(where: \.own), next = sought.map { package == nil ? general : $0 }
                if let trouble = now.trouble { Section { Warning(trouble).bare() } }
                if fits(said("general_package")) {
                    let about = now.own.map { said("general_explained", called($0)) } ?? said("general_first")
                    row(general, said("general_package"), about, package, next, now)
                }
                ForEach(found(now), id: \.offer.code) { offer, name in
                    let title = name.localizedCaseInsensitiveCompare(offer.name) == .orderedSame ? name : "\(offer.name) · \(name)"
                    row(offer.code, title, weight(offer.read ?? 0), now.all.first { !$0.own && $0.code == offer.code }, next, now)
                }
            }
        }
        .animation(.glide, value: typed)
        .animation(.glide, value: now)
        .overlay { if let now, !fits(said("general_package")), found(now).isEmpty { ContentUnavailableView(said("not_found"), systemImage: "magnifyingglass") } }
        .page(said("tongues_get"))
        .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: said("tongue_find"))
        .task { await core.watch(Core.tongues) { try $0.tongues() } then: { now = $0 } }
        .task { offers = await core.ask { $0.tongueOffers() } ?? [] }
        .modifier(Questions(asks: asks, now: now, offers: offers))
    }

    private func row(_ code: String, _ title: String, _ about: String, _ had: TongueHere?, _ next: String?, _ now: Tongues) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).fontWeight(code == next ? .semibold : .regular)
                Text(about).font(.caption.monospacedDigit()).foregroundStyle(Ink.faint)
            }
            Spacer()
            Way(had: had, name: title) { asks.take(code, title, now, offers) }.accessibilityIdentifier("take-\(code)")
        }
        .listRowBackground(code == next ? Ink.primary.opacity(0.14) : nil)
    }

    private func fits(_ name: String) -> Bool {
        let words = typed.trimmingCharacters(in: .whitespaces)
        return words.isEmpty || name.localizedStandardContains(words)
    }

    /// Nobody needs a translation from their own language, and English comes with the general package.
    private func found(_ now: Tongues) -> [(offer: TongueOffer, name: String)] {
        offers.filter { $0.read ?? 0 > 0 && $0.code != now.own }
            .map { (offer: $0, name: called($0.code)) }
            .filter { fits($0.offer.name) || fits($0.name) }
            .sorted { a, b in (a.offer.code == sought) != (b.offer.code == sought) ? a.offer.code == sought : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
}

/// How far a language has come: a button that asks for it, a ring while it comes, and a sign that it is here.
private struct Way: View {
    let had: TongueHere?
    let name: String
    let ask: () -> Void

    var body: some View {
        ZStack {
            if let had, had.ready {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Ink.primary).accessibilityLabel(said("tongue_ready")).transition(.scale.combined(with: .opacity))
            } else if let had {
                // The way that was chosen may turn out to be closed.
                Button(action: ask) {
                    ZStack {
                        Circle().stroke(Ink.faint.opacity(0.25), lineWidth: 3)
                        Circle().trim(from: 0, to: Double(had.got) / Double(max(had.size, 1))).stroke(Ink.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: "globe").font(.footnote).foregroundStyle(Ink.primary)
                    }
                    .frame(width: 28, height: 28)
                    .animation(.glide, value: had.got)
                }
                .accessibilityLabel("\(name): \(said("tongue_way"))")
                .accessibilityValue(Text(Double(had.got) / Double(max(had.size, 1)), format: .percent.precision(.fractionLength(0))))
                .transition(.scale.combined(with: .opacity))
            } else {
                Button(said("tongue_get", name), systemImage: "arrow.down.circle", action: ask).labelStyle(.iconOnly).font(.title2).tint(Ink.primary).transition(.scale.combined(with: .opacity))
            }
        }
        .buttonStyle(.borderless)
        .frame(width: 44, height: 44)
        .animation(.glide, value: had?.ready)
    }
}

private struct Questions: ViewModifier {
    @Bindable var asks: Asks
    let now: Tongues?
    let offers: [TongueOffer]
    @Environment(Core.self) private var core

    func body(content: Self.Content) -> some View {
        content
            .sheet(isPresented: $asks.picking, onDismiss: { (asks.wish, asks.picked) = (asks.picked, nil) }) { TonguePick(offers: offers.filter { $0.own != nil }, own: now?.own, pick: turn) }
            .alert(asks.wish?.name ?? "", isPresented: Binding { asks.wish != nil } set: { if !$0 { asks.wish = nil } }, presenting: asks.wish) { wish in
                Button(said("tongue_tor")) { core.tell { try wish.take($0, false) } }.keyboardShortcut(.defaultAction)
                Button(said("tongue_direct")) { core.tell { try wish.take($0, true) } }
                Button(said("cancel"), role: .cancel) {}
            } message: { wish in
                // Nothing is downloaded before the person has been told how much it is, from where it comes, and has chosen the way.
                Text((wish.along ? said("general_along") + "\n\n" : "") + said("tongue_take", weight(wish.size)))
            }
    }

    /// Whoever had the general package wants the new one too, and is asked how it is to come.
    private func turn(_ offer: TongueOffer, _ name: String) {
        let code = offer.code
        if code != now?.own, now?.all.contains(where: \.own) == true {
            asks.picked = Wish(name: name, size: offer.own ?? 0, along: false) { try $0.setTongue(code: code, direct: $1) }
        } else {
            core.tell { try $0.setTongue(code: code, direct: nil) }
        }
    }
}

/// The language to translate into, under both of its names. Those the person most likely understands stand first.
private struct TonguePick: View {
    let offers: [TongueOffer]
    let own: String?
    let pick: (TongueOffer, String) -> Void
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    /// The list does not jump once it is known what to begin with.
    @State private var near: [String]?

    var body: some View {
        NavigationStack {
            List(found, id: \.offer.code) { offer, name in
                Button {
                    pick(offer, name)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(offer.name).foregroundStyle(Color.primary)
                            if name.localizedCaseInsensitiveCompare(offer.name) != .orderedSame { Text(name).font(.caption).foregroundStyle(Ink.faint) }
                        }
                        Spacer()
                        if offer.code == own { Image(systemName: "checkmark").foregroundStyle(Ink.primary) }
                    }
                }
                .accessibilityIdentifier("tongue-\(offer.code)")
            }
            .animation(.glide, value: typed)
            .overlay { if near != nil, found.isEmpty { ContentUnavailableView(said("not_found"), systemImage: "magnifyingglass") } }
            .page(said("translate_into"))
            .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: said("tongue_find"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
            .task { near = await core.ask { $0.nearTongues() } ?? [] }
        }
    }

    private var found: [(offer: TongueOffer, name: String)] {
        guard let near else { return [] }
        let words = typed.trimmingCharacters(in: .whitespaces)
        func place(_ offer: TongueOffer) -> Int { near.firstIndex(of: offer.code) ?? near.count }
        return offers.map { (offer: $0, name: called($0.code)) }
            .filter { words.isEmpty || $0.offer.name.localizedStandardContains(words) || $0.name.localizedStandardContains(words) }
            .sorted { a, b in place(a.offer) != place(b.offer) ? place(a.offer) < place(b.offer) : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
}

/// Whether new letters of this chat are translated by themselves, and from which language.
struct Translated: View {
    let chat: Int64
    @Environment(Core.self) private var core
    /// In a list, as nothing is an answer too: it is switched off.
    @State private var now: [TongueHeard]?

    var body: some View {
        Section {
            Toggle(isOn: Binding { now?.isEmpty == false } set: { [chat] on in Task { await core.translate(chat, on) } }) {
                Label {
                    VStack(alignment: .leading) {
                        Text(said("translate_new"))
                        Text(about).font(.caption).foregroundStyle(Ink.faint)
                    }
                } icon: {
                    Image(systemName: "translate")
                }
            }
            .disabled(now == nil)
            if let missing = now?.first?.missing { Button(said("tongues_get"), systemImage: "arrow.down.circle") { core.go(.languages(missing)) } }
        }
        .animation(.glide, value: now)
        .task { await core.watch(chat, or: Core.tongues) { [chat] in try [$0.chatTongue(chat: chat)].compactMap(\.self) } then: { now = $0 } }
    }

    private var about: String {
        let heard = now?.first
        if let missing = heard?.missing { return missing == general ? said("general_missing") : said("tongue_missing", called(missing)) }
        return heard?.language.map(called) ?? said("tongue_found")
    }
}

/// Letters are in a language that is not here, or nothing is here at all: the person may go and get it.
struct Lacking: ViewModifier {
    @Environment(Core.self) private var core

    func body(content: Self.Content) -> some View {
        content.alert(core.lacks.map { $0 == general ? said("general_ask") : said("tongue_ask", called($0)) } ?? "", isPresented: Binding { core.lacks != nil } set: { if !$0 { core.lacks = nil } }, presenting: core.lacks) { code in
            Button(said("to_languages")) { core.go(.languages(code)) }.keyboardShortcut(.defaultAction)
            Button(said("cancel"), role: .cancel) {}
        } message: { code in
            Text(code == general ? said("general_needed") : said("tongue_needed", called(code)))
        }
    }
}

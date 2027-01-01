import SwiftUI

/// The language letters are turned into on this phone, those they are turned from, and the files both need.
struct TonguesPage: View {
    @Environment(Core.self) private var core
    @State private var now: Tongues?
    @State private var offers: [TongueOffer] = []
    @State private var picking: Wish?
    /// A question has to wait until the list is gone.
    @State private var picked: Taking?
    @State private var asked: Taking?
    @State private var removing: TongueHere?

    var body: some View {
        Form {
            Section { Text(said("translation_about")).foregroundStyle(Ink.faint).bare() }
            if let now {
                if let trouble = now.trouble { Section { Warning(trouble).bare() } }
                Section {
                    let own = now.all.filter(\.own)
                    ForEach(own, id: \.code) { one in TongueFiles(tongue: one, change: { picking = .own }) { removing = one } }
                    // None is chosen yet, or it is English, which needs no files.
                    if own.isEmpty {
                        Button { picking = .own } label: {
                            Label(offers.first { $0.code == now.own }?.name ?? said("tongue_choose"), systemImage: "globe").foregroundStyle(Color.primary)
                        }
                        .accessibilityIdentifier("tongue_own")
                    }
                } header: {
                    Text(said("tongue_own"))
                } footer: {
                    Text(said("tongue_own_about"))
                }
                if now.own != nil {
                    Section {
                        ForEach(now.all.filter { !$0.own }, id: \.code) { one in TongueFiles(tongue: one) { removing = one } }
                        Button(said("tongue_add"), systemImage: "plus") { picking = .other }
                    } header: {
                        Text(said("tongue_others"))
                    } footer: {
                        Text(said("tongue_others_about"))
                    }
                }
                if now.all.contains(where: { !$0.ready && !$0.direct }), core.status?.link != .ready { Section { Text(said("tongue_waits")).font(.subheadline).foregroundStyle(Ink.faint).bare() } }
            }
        }
        .page(said("translation"))
        .animation(.glide, value: now)
        .task { await core.watch(Core.tongues) { try $0.tongues() } then: { now = $0 } }
        .task { offers = await core.ask { $0.tongueOffers() } ?? [] }
        .sheet(item: $picking, onDismiss: { (asked, picked) = (picked, nil) }) { wish in
            TonguePick(wish: wish, offers: fit(wish)) { picked = Taking(offer: $0, wish: wish) }
        }
        .alert(asked?.offer.name ?? "", isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, presenting: asked) { it in
            // English needs nothing, so there is no way to choose.
            Button(said(it.size > 0 ? "tongue_tor" : "done")) { take(it, direct: false) }.keyboardShortcut(.defaultAction)
            if it.size > 0 { Button(said("tongue_direct")) { take(it, direct: true) } }
            Button(said("cancel"), role: .cancel) {}
        } message: { it in
            // Nothing is downloaded before the person has been told how much it is, from where it comes, and has chosen the way.
            Text(it.size > 0 ? said("tongue_take", weight(it.size)) : said("tongue_take_nothing"))
        }
        .sure(said("tongue_remove", removing?.name ?? ""), said("tongue_remove_about"), said("delete"), Binding { removing != nil } set: { if !$0 { removing = nil } }) {
            guard let gone = removing else { return }
            core.tell { if gone.own { try $0.setTongue(code: nil, direct: false) } else { try $0.removeTongue(code: gone.code) } }
        }
    }

    private func take(_ it: Taking, direct: Bool) {
        core.tell { if it.wish == .own { try $0.setTongue(code: it.offer.code, direct: direct) } else { try $0.addTongue(code: it.offer.code, direct: direct) } }
    }

    private func fit(_ wish: Wish) -> [TongueOffer] {
        let here = (now?.all ?? []).filter { !$0.own }.map(\.code)
        return offers.filter {
            guard $0.code != now?.own, wish.size($0) != nil else { return false }
            // To and from English everything is turned anyway.
            return wish == .own || $0.code != "en" && !here.contains($0.code)
        }
    }
}

/// Whose language is being chosen.
private enum Wish: Identifiable {
    case own, other

    var id: Self { self }
    func size(_ offer: TongueOffer) -> Int64? { self == .own ? offer.own : offer.read }
}

private struct Taking {
    let offer: TongueOffer
    let wish: Wish

    var size: Int64 { wish.size(offer) ?? 0 }
}

/// The files of a language: how much of them has come, and a button that deletes them.
private struct TongueFiles: View {
    let tongue: TongueHere
    var change: (() -> Void)?
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let change { Button(action: change) { name }.buttonStyle(.borderless) } else { name }
                Spacer()
                Button(said("tongue_remove", tongue.name), systemImage: "trash", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).tint(Ink.faint).frame(width: 44, height: 44)
            }
            if !tongue.ready {
                ProgressView(value: Double(tongue.got), total: Double(max(tongue.size, 1))).tint(Ink.primary).animation(.glide, value: tongue.got).accessibilityHidden(true)
            }
        }
    }

    private var name: some View {
        Label {
            VStack(alignment: .leading) {
                Text(tongue.name).foregroundStyle(Color.primary)
                Text(tongue.ready ? weight(tongue.size) : said("size_of", weight(tongue.got), weight(tongue.size)))
                    .font(.caption.monospacedDigit()).foregroundStyle(Ink.faint).contentTransition(.numericText(value: Double(tongue.got)))
            }
        } icon: {
            Image(systemName: tongue.ready ? "checkmark" : "arrow.down.circle").contentTransition(.symbolEffect(.replace)).foregroundStyle(Ink.primary)
        }
    }
}

/// A language of the list under both of its names. That of the phone stands first.
private struct TonguePick: View {
    let wish: Wish
    let offers: [TongueOffer]
    let pick: (TongueOffer) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            List(found, id: \.offer.code) { offer, name in
                Button {
                    pick(offer)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(offer.name).foregroundStyle(Color.primary)
                            if name.localizedCaseInsensitiveCompare(offer.name) != .orderedSame { Text(name).font(.caption).foregroundStyle(Ink.faint) }
                        }
                        Spacer()
                        if let size = wish.size(offer), size > 0 { Text(weight(size)).font(.caption.monospacedDigit()).foregroundStyle(Ink.faint) }
                    }
                }
                .accessibilityIdentifier("tongue-\(offer.code)")
            }
            .animation(.glide, value: typed)
            .overlay { if found.isEmpty { ContentUnavailableView(said("not_found"), systemImage: "magnifyingglass") } }
            .page(said(wish == .own ? "tongue_own" : "tongue_add"))
            .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always), prompt: said("tongue_find"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
        }
    }

    private var found: [(offer: TongueOffer, name: String)] {
        let (ours, words) = (Locale.current.language.languageCode?.identifier, typed.trimmingCharacters(in: .whitespaces))
        return offers.map { (offer: $0, name: Locale.current.localizedString(forIdentifier: $0.code).map { $0.prefix(1).localizedUppercase + $0.dropFirst() } ?? $0.name) }
            .filter { words.isEmpty || $0.offer.name.localizedStandardContains(words) || $0.name.localizedStandardContains(words) }
            .sorted { a, b in (a.offer.code == ours) != (b.offer.code == ours) ? a.offer.code == ours : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
}

/// The language of the letters in this chat, if they are to be translated by themselves.
struct Translated: View {
    let chat: Int64
    @Environment(Core.self) private var core
    @State private var all: [Tongue]?
    @State private var now = ""

    var body: some View {
        Section(said("translation")) {
            if all?.isEmpty == true {
                Button { core.go(.tongues) } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(said("tongue_set_up")).foregroundStyle(Color.primary)
                            Text(said("tongue_set_up_about")).font(.caption).foregroundStyle(Ink.faint)
                        }
                    } icon: {
                        Image(systemName: "translate")
                    }
                }
            } else {
                Picker(selection: Binding { now } set: { [chat] code in core.tell { try $0.setChatTongue(chat: chat, code: code.isEmpty ? nil : code) } }) {
                    Text(said("off")).tag("")
                    ForEach(all ?? [], id: \.code) { Text($0.name).tag($0.code) }
                } label: {
                    Label(said("translate_from"), systemImage: "translate")
                }
                .disabled(all == nil)
            }
        }
        .task { await core.watch(Core.tongues) { try $0.readable() } then: { all = $0 } }
        .task { await core.watch(chat) { [chat] in try $0.chatTongue(chat: chat) ?? "" } then: { now = $0 } }
    }
}

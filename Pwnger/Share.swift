import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A file of another program, by the way it goes: a photo or a film never goes as a file, with the place and the time that are written inside.
enum Given: Sendable {
    case photo(URL), film(Clip), file(URL)

    /// `nil` — it calls itself a photo or a film and cannot be read as one.
    init?(_ file: URL) async {
        let type = UTType(filenameExtension: file.pathExtension)
        let seen = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
        if seen?.conforms(to: .image) == true { self = .photo(file) } else if type?.conforms(to: .audio) != true, type?.conforms(to: .text) != true, let clip = await Clip(file) { self = .film(clip) } else {
            guard type?.conforms(to: .image) != true, type?.conforms(to: .movie) != true else { return nil }
            self = .file(file)
        }
    }

    /// How much goes as it is.
    fileprivate var weight: Int64 { if case .file(let file) = self { Gift(file).size ?? 0 } else { 0 } }
}

/// A photo or a film on its way to the page where it is looked at before it goes.
struct Handed: Identifiable {
    let id = UUID()
    let chat: Int64
    let what: Given
}

extension Core {
    /// Another program gives us a copy: the system has put it into a folder of ours, where it must not stay.
    func offer(_ file: URL) {
        // Nothing else of ours may be moved by an address that comes from outside.
        guard file.deletingLastPathComponent().lastPathComponent.hasSuffix("Inbox"), let own = try? Self.adopt(file) else { return say(said("file_failed")) }
        offered.append(own)
        if session != nil { go(.share) }
    }

    /// The person has turned away from it.
    func refuse() {
        offered.forEach(Self.takeBack)
        offered = []
    }
}

extension Studio {
    /// What another program has given goes without being looked at once more: there are several.
    func send(_ one: Given, _ chat: Int64) {
        switch one {
        case .film(let clip): send(clip, .medium, once: false, chat, to: nil)
        case .file(let file):
            let gift = Gift(file)
            send(Gift(name: gift.name, size: gift.size, read: { work in
                defer { Core.takeBack(file) }
                try gift.read(work)
            }), chat, to: nil)
        case .photo(let file):
            Task {
                _ = await core.ask { s in
                    defer { Core.takeBack(file) }
                    guard let photo = plain(file) else { throw Unread() }
                    try s.sendPhoto(chat: chat, to: nil, file: photo, once: false)
                }
            }
        }
    }
}

/// Another program has given us files: the person says who they are for.
struct SharePage: View {
    @Environment(Core.self) private var core
    @State private var chosen: Talk?
    /// Files that will be on their way for long, and how much is not.
    @State private var heavy: (talk: Talk, size: Int64, advised: Int64)?
    @State private var pack: Shown?
    @State private var busy = false

    private var ready: [Talk] { core.talks?.filter(\.ready) ?? [] }
    private var set: URL? { core.offered.first { $0.pathExtension == "pwngerStick" } }
    private var names: String { core.offered.count == 1 ? core.offered[0].lastPathComponent : said("files", core.offered.count) }

    var body: some View {
        Form {
            Section { Text(said("share_about")).foregroundStyle(Ink.faint).bare() }
            if let set { Section { Button(said("pack_open"), systemImage: "face.smiling") { pack = Shown(place: .file(set)) } } }
            Section {
                ForEach(ready) { talk in
                    Button { chosen = talk } label: {
                        HStack(spacing: 12) {
                            Face(talk: talk, size: 40)
                            Text(talk.title).foregroundStyle(Color.primary)
                        }
                    }
                }
                if ready.isEmpty { Text(said("share_nobody")).foregroundStyle(Ink.faint) }
            }
            .disabled(busy)
        }
        .page(said("share_with"))
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .animation(.glide, value: busy)
        .confirmationDialog(said("share_sure", chosen?.title ?? ""), isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, titleVisibility: .visible, presenting: chosen) { talk in
            Button(said("send")) { give(talk) }
            Button(said("cancel"), role: .cancel) {}
        } message: { _ in
            Text(names)
        }
        .alert(said("heavy"), isPresented: Binding { heavy != nil } set: { if !$0 { heavy = nil } }, presenting: heavy) { now in
            Button(said("send_anyway")) { give(now.talk, sure: true) }
            Button(said("cancel"), role: .cancel) {}
        } message: { now in
            Text(said("heavy_about", weight(now.size), weight(now.advised)))
        }
        .sheet(item: $pack) { PackPage(place: $0.place) }
        // Under another page it waits. Left for good, nothing of it stays open on the disk.
        .onDisappear { if !core.pages.contains(.share) { core.refuse() } }
    }

    /// All of it goes or nothing.
    private func give(_ talk: Talk, sure: Bool = false) {
        guard !busy else { return }
        busy = true
        let (files, before) = (core.offered, core.session)
        Task {
            defer { busy = false }
            var given: [Given] = []
            for file in files {
                guard let one = await Given(file) else { return core.say(said("file_failed")) }
                given.append(one)
            }
            if !sure {
                guard let advised = await core.ask({ try $0.advised(chat: talk.id) }) else { return }
                let size = given.map(\.weight).max() ?? 0
                if size > largest() { return core.say(said("too_big")) }
                if size > advised {
                    // The system shows one question only after the last one has left the screen.
                    try? await Task.sleep(for: .milliseconds(600))
                    return heavy = (talk, size, advised)
                }
            }
            // Locked or turned down meanwhile, another file has come, or the chat is hidden again.
            guard core.session === before, before != nil, core.offered == files, core.pages.last == .share, ready.contains(where: { $0.id == talk.id }) else { return }
            core.offered = []
            core.visit(talk.id)
            if given.count == 1 {
                if case .file = given[0] {} else { return core.handed = Handed(chat: talk.id, what: given[0]) }
            }
            for one in given { core.studio.send(one, talk.id) }
        }
    }
}

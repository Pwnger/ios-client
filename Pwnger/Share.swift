import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A file of another program, by the way it goes: a photo or a film never goes as a file, with the place and the time that are written inside.
enum Given: Sendable {
    case photo(URL), film(Clip), file(URL), set(URL, StickerPack)

    /// `nil` — it calls itself a photo, a film or a set and cannot be read as one.
    init?(_ file: URL) async {
        if file.isSet {
            guard let pack = await Task.detached(operation: { StickerPack.read(Gift(file)).0 }).value, await pack.wrong().isEmpty else { return nil }
            self = .set(file, pack)
            return
        }
        let type = UTType(filenameExtension: file.pathExtension), image = CGImageSourceCreateWithURL(file as CFURL, nil)
        let seen = image.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
        if let image, seen?.conforms(to: .image) == true {
            guard CGImageSourceCopyPropertiesAtIndex(image, 0, nil) != nil else { return nil }
            self = .photo(file)
        } else if type?.conforms(to: .audio) != true, type?.conforms(to: .text) != true, let clip = await Clip(file) { self = .film(clip) } else {
            guard type?.conforms(to: .image) != true, type?.conforms(to: .movie) != true, (try? FileHandle(forReadingFrom: file)) != nil else { return nil }
            self = .file(file)
        }
    }

    var file: URL {
        switch self {
        case .photo(let file), .file(let file), .set(let file, _): file
        case .film(let clip): clip.file
        }
    }

    /// About how many bytes go. A photo is always small, and a film on its own is weighed on its page.
    fileprivate func weight(alone: Bool) -> Int64? {
        switch self {
        case .photo: nil
        case .film(let clip): alone ? nil : Quality.size(Quality.medium.rate(clip), clip.ms)
        case .file(let file), .set(let file, _): Gift(file).size ?? 0
        }
    }
}

/// A photo or a film on its way to the page where it is looked at before it goes.
struct Handed: Identifiable {
    let id = UUID()
    let chat: Int64
    let what: Given
}

extension Studio {
    /// What another program has given goes without being looked at once more: there are several. In their order and one after
    /// another: whatever breaks it off, those that have gone are the first ones.
    func send(_ all: [Given], _ chat: Int64) {
        passing += 1
        Task { [session = core.session] in
            defer { passing -= 1 }
            for one in all {
                guard core.session === session else {
                    Core.takeBack(one.file)
                    continue
                }
                switch one {
                case .film(let clip): await carry(clip, .medium, once: false, chat, to: nil)
                case .photo(let file):
                    // Each is opened whole.
                    _ = await core.ask { s in
                        defer { Core.takeBack(file) }
                        guard let photo = plain(file) else { throw Unread() }
                        try s.sendPhoto(chat: chat, to: nil, file: photo, once: false)
                    }
                case .set(let file, let pack):
                    _ = await core.ask { s in
                        defer { Core.takeBack(file) }
                        try s.sendSet(chat: chat, to: nil, pack: pack)
                    }
                case .file(let file):
                    var gift = Gift(file)
                    gift.done = { Core.takeBack(file) }
                    await send(gift, chat, to: nil)?.value
                }
            }
        }
    }
}

/// Another program has given us files: the person says who they are for.
struct SharePage: View {
    @Environment(Core.self) private var core
    @State private var chosen: Plan?
    /// Files that will be on their way for long, and how much is not.
    @State private var heavy: (plan: Plan, size: Int64, advised: Int64)?
    @State private var pack: Shown?
    @State private var busy = false

    /// What the person agrees to: what comes after the question does not go along.
    private struct Plan {
        let talk: Talk
        let files: [URL]
    }

    private var ready: [Talk] { core.talks?.filter(\.ready) ?? [] }
    private var set: URL? { core.offered.first(where: \.isSet) }

    var body: some View {
        Form {
            Section { Text(said("share_about")).foregroundStyle(Ink.faint).bare() }
            if let set { Section { Button(said("pack_open"), systemImage: "face.smiling") { pack = Shown(place: .file(set)) } } }
            Section {
                ForEach(ready) { talk in
                    Button { chosen = Plan(talk: talk, files: core.offered) } label: {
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
        .onChange(of: core.offered) {
            (chosen, heavy) = (nil, nil)
            // The set that is looked at came with what has been taken back.
            if case .file(let file) = pack?.place, !core.offered.contains(file) { pack = nil }
        }
        .confirmationDialog(said("share_sure", chosen?.talk.title ?? ""), isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, titleVisibility: .visible, presenting: chosen) { plan in
            Button(said("send")) { give(plan) }
            Button(said("cancel"), role: .cancel) {}
        } message: { plan in
            Text(plan.files.count == 1 ? plan.files[0].lastPathComponent : said("files", plan.files.count))
        }
        .alert(said("heavy"), isPresented: Binding { heavy != nil } set: { if !$0 { heavy = nil } }, presenting: heavy) { now in
            Button(said("send_anyway")) { give(now.plan, sure: true) }
            Button(said("cancel"), role: .cancel) {}
        } message: { now in
            Text(said("heavy_about", weight(now.size), weight(now.advised)))
        }
        .sheet(item: $pack) { PackPage(place: $0.place) }
    }

    /// All of it goes or nothing.
    private func give(_ plan: Plan, sure: Bool = false) {
        guard !busy, core.offered == plan.files else { return }
        busy = true
        let (chat, files, before) = (plan.talk.id, plan.files, core.session)
        Task {
            defer { busy = false }
            // Locked or turned down meanwhile, or another file has come.
            @MainActor func still() -> Bool { core.session === before && before != nil && core.offered == files }
            var given: [Given] = []
            for file in files {
                let one = await Given(file)
                guard still() else { return }
                guard let one else { return core.say(said("file_failed")) }
                given.append(one)
            }
            let sizes = given.compactMap { $0.weight(alone: given.count == 1) }, size = sizes.max() ?? 0
            guard await core.ask({ s in try sizes.forEach { try s.fits(chat: chat, size: $0) } }) != nil, still() else { return }
            if !sure {
                guard let advised = await core.ask({ try $0.advised(chat: chat) }), still() else { return }
                if size > advised {
                    // The system shows one question only after the last one has left the screen.
                    try? await Task.sleep(for: .milliseconds(600))
                    if still() { heavy = (plan, size, advised) }
                    return
                }
            }
            // Or the chat is hidden again.
            guard still(), core.pages.last == .share, ready.contains(where: { $0.id == chat }) else { return }
            core.offered = []
            core.visit(chat)
            if given.count == 1 {
                switch given[0] {
                case .photo, .film: return core.handed.append(Handed(chat: chat, what: given[0]))
                case .file, .set: break
                }
            }
            core.studio.send(given, chat)
        }
    }
}

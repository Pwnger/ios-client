import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A file of another program, by the way it goes: a photo or a film never goes as a file, with the place and the time that are written inside.
enum Given: Sendable {
    case photo(URL), film(Clip), file(URL)

    /// `nil` — it calls itself a photo or a film and cannot be read as one.
    init?(_ file: URL) async {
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
        case .photo(let file), .file(let file): file
        case .film(let clip): clip.file
        }
    }

    /// About how many bytes go. A film on its own is weighed on its page.
    fileprivate func weight(alone: Bool) -> Int64 {
        switch self {
        case .photo: 0
        case .film(let clip): alone ? 0 : Quality.size(Quality.medium.rate(clip), clip.ms)
        case .file(let file): Gift(file).size ?? 0
        }
    }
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
        guard file.deletingLastPathComponent().lastPathComponent.hasSuffix("Inbox"), let own = try? Self.adopt(file) else {
            // Several come one by one, and all of them go or none.
            refuse()
            Task {
                // The screen may still be on its way to us.
                for _ in 0..<10 where covered { try? await Task.sleep(for: .milliseconds(300)) }
                say(said("file_failed"))
            }
            return
        }
        offered.append(own)
        // One such page is enough: an earlier one would still offer what has been turned down on this one.
        if session != nil, pages.last != .share { pages = pages.filter { $0 != .share && !$0.isOnce } + [.share] }
    }
}

extension Studio {
    /// What another program has given goes without being looked at once more: there are several.
    func send(_ all: [Given], _ chat: Int64) {
        var photos: [URL] = []
        for one in all {
            switch one {
            case .film(let clip): send(clip, .medium, once: false, chat, to: nil)
            case .photo(let file): photos.append(file)
            case .file(let file):
                var gift = Gift(file)
                gift.done = { Core.takeBack(file) }
                send(gift, chat, to: nil)
            }
        }
        // One after another: each is opened whole.
        Task { [photos] in
            for file in photos {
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
    private var set: URL? { core.offered.first { $0.pathExtension == "pwngerStick" } }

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
        .onChange(of: core.offered) { (chosen, heavy) = (nil, nil) }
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
            let size = given.map { $0.weight(alone: given.count == 1) }.max() ?? 0
            if size > largest() { return core.say(said("too_big")) }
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
                if case .file = given[0] {} else {
                    if let old = core.handed { Core.takeBack(old.what.file) }
                    return core.handed = Handed(chat: chat, what: given[0])
                }
            }
            core.studio.send(given, chat)
        }
    }
}

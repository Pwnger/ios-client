import SwiftUI
import UniformTypeIdentifiers

/// The size of a file in words.
func weight(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

/// A file in a chat. It is never opened from here: a tap saves it to the phone.
struct Filed: View {
    let letter: Letter
    let name: String
    let size: Int64
    let ready: Bool
    let chat: Int64

    var body: some View {
        HStack(spacing: 10) {
            if !ready || letter.percent != nil {
                Passage(letter: letter, chat: chat)
            } else {
                Image(systemName: "doc.fill").font(.title3).foregroundStyle(Ink.onPrimary).frame(width: 42, height: 42).background(Ink.primary, in: .rect(cornerRadius: 13, style: .continuous)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                Text(weight(size)).font(.caption).opacity(0.75)
            }
        }
        .frame(minWidth: 150, alignment: .leading)
    }
}

/// A file that is being prepared for this chat, with a way to give it up.
struct Preparing: View {
    let making: Making

    var body: some View {
        HStack(spacing: 12) {
            Circle().stroke(Ink.faint.opacity(0.3), lineWidth: 3)
                .overlay { Circle().trim(to: making.part).stroke(Ink.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }
                .frame(width: 24, height: 24)
                .animation(.glide, value: making.part)
                .accessibilityHidden(true)
            Text(said(making.anew ? "making" : "copying", Int(making.part * 100))).font(.subheadline).contentTransition(.numericText(value: making.part)).animation(.glide, value: making.part)
            Spacer(minLength: 0)
            if !making.sealed { Button(said("cancel"), systemImage: "xmark") { making.cancel() }.labelStyle(.iconOnly).foregroundStyle(Ink.faint).transition(.scale.combined(with: .opacity)) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Files chosen for a chat. About the heavy ones the person decides, one after another.
struct Offer: ViewModifier {
    let chat: Int64
    @Binding var open: Bool
    let send: (Gift) -> Void
    @Environment(Core.self) private var core
    @State private var heavy: [Gift] = []
    @State private var asking = false
    @State private var advised: Int64 = 0

    func body(content: Self.Content) -> some View {
        content
            .fileImporter(isPresented: $open, allowedContentTypes: [.data], allowsMultipleSelection: true) { chosen in
                guard let files = try? chosen.get() else { return core.say(said("file_failed")) }
                Task { await weigh(files.map(Gift.init)) }
            }
            .confirmationDialog(said("heavy"), isPresented: $asking, titleVisibility: .visible, presenting: heavy.first) { gift in
                Button(said("send_anyway")) { send(gift) }
                Button(said("cancel"), role: .cancel) {}
            } message: { gift in
                Text("\(gift.name)\n\n\(said("heavy_about", weight(gift.size ?? 0), weight(advised)))")
            }
            .lies(above: asking)
            .onChange(of: asking) {
                guard !asking, !heavy.isEmpty else { return }
                heavy.removeFirst()
                guard !heavy.isEmpty else { return }
                // The system asks the next question only when the last one has left the screen.
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    asking = !heavy.isEmpty
                }
            }
    }

    private func weigh(_ gifts: [Gift]) async {
        guard let most = await core.ask({ [chat] in try $0.advised(chat: chat) }) else { return }
        advised = most
        for gift in gifts {
            // shortcut: a program that does not tell the size gets no question, only the limit; ask after copying if that happens often.
            let size = gift.size ?? 0
            if size > largest() { core.say(said("too_big")) } else if size > most { heavy.append(gift) } else { send(gift) }
        }
        if !heavy.isEmpty { asking = true }
    }
}

extension Gift {
    /// What the person has chosen in the files of the phone.
    init(_ file: URL) {
        let guide = Guide()
        let ours = file.startAccessingSecurityScopedResource()
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        if ours { file.stopAccessingSecurityScopedResource() }
        self.init(name: file.lastPathComponent, size: size.map(Int64.init), read: { work in
            let ours = file.startAccessingSecurityScopedResource()
            defer { if ours { file.stopAccessingSecurityScopedResource() } }
            var (refused, failed): (NSError?, (any Error)?) = (nil, nil)
            guide.way.coordinate(readingItemAt: file, options: .withoutChanges, error: &refused) { now in
                do { try work(now) } catch { failed = error }
            }
            if let failed { throw failed }
            if refused != nil { throw Unread() }
        }, stop: { guide.way.cancel() })
    }
}

/// It may be told to stop from any thread.
private final class Guide: @unchecked Sendable { let way = NSFileCoordinator() }

/// Asks the system where a file is to be saved and moves our open copy there.
struct Saving: ViewModifier {
    @Binding var file: URL?
    /// What is said when it is there.
    var done = "saved_open"
    @Environment(Core.self) private var core
    /// The one the system has been given: the binding forgets it first.
    @State private var given: URL?
    @State private var login = 0

    func body(content: Self.Content) -> some View {
        content.fileMover(isPresented: Binding { file != nil } set: { if !$0 { file = nil } }, files: file.map { [$0] } ?? []) { end in
            if login == core.logins { core.say(said((try? end.get()) == nil ? "file_failed" : done)) }
            giveBack()
        } onCancellation: {
            giveBack()
        }
        .onChange(of: file) { if let file { (given, login) = (file, core.logins) } }
        // The page may go from under the question, and then nobody answers it.
        .onDisappear(perform: giveBack)
    }

    private func giveBack() {
        given.map(Core.takeBack)
        given = nil
    }
}

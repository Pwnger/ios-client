import AVFoundation
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI
import Vision
import VisionKit

/// The dark cells of a code, row by row.
struct Cells: Equatable {
    let side: Int
    let dark: [Bool]

    init?(_ text: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let code = filter.outputImage else { return nil }
        let (width, height) = (Int(code.extent.width), Int(code.extent.height))
        var bytes = [UInt8](repeating: 255, count: width * height)
        CIContext(options: [.workingColorSpace: NSNull()])
            .render(code, toBitmap: &bytes, rowBytes: width, bounds: code.extent, format: .R8, colorSpace: nil)
        // The system leaves a margin of its own around.
        let rows = (0..<height).filter { y in (0..<width).contains { bytes[y * width + $0] < 128 } }
        guard let top = rows.first, let bottom = rows.last else { return nil }
        let side = bottom - top + 1
        let margin = (width - side) / 2
        self.side = side
        dark = (0..<side * side).map { bytes[(top + $0 / side) * width + margin + $0 % side] < 128 }
    }
}

/// The code assembles in a wave from the middle. Black on white in any theme: otherwise cameras cannot read it.
struct Code: View {
    let text: String
    @State private var cells: Cells?
    @State private var wave = 0.0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Wave(cells: cells, wave: still ? 1 : wave)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 420)
            .background(.white, in: .rect(cornerRadius: 28, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(said("qr_code"))
            .accessibilityAddTraits(.isImage)
            .onChange(of: text, initial: true) { cells = Cells(text) }
            // One wave only: a code that changes on the go must stay readable for a camera all the time.
            .onAppear { withAnimation(.easeOut(duration: 0.9)) { wave = 1 } }
    }
}

@Animatable
private struct Wave: View {
    @AnimatableIgnored var cells: Cells?
    var wave: Double

    var body: some View {
        Canvas { canvas, size in
            guard let cells else { return }
            // The standard requires a quiet zone of four cells around.
            let step = size.width / Double(cells.side + 8)
            let middle = Double(cells.side) / 2
            var path = Path()
            for i in cells.dark.indices where cells.dark[i] {
                let (x, y) = (Double(i % cells.side), Double(i / cells.side))
                let part = min(max((wave * 1.7 - hypot(x - middle, y - middle) / Double(cells.side)) * 2, 0), 1)
                // A slight overlap: gaps between cells hinder the camera.
                let side = step * 1.02 * part
                let place = CGRect(x: (x + 4.5) * step - side / 2, y: (y + 4.5) * step - side / 2, width: side, height: side)
                path.addRoundedRect(in: place, cornerSize: CGSize(width: step * 0.22 * part, height: step * 0.22 * part))
            }
            canvas.fill(path, with: .color(.black))
        }
    }
}

/// The link, its code and the ways to pass it on. `shown` is the code if it holds more than the link itself.
struct Shared: View {
    let link: String
    var shown: String?
    @Environment(Core.self) private var core

    var body: some View {
        VStack(spacing: 16) {
            Code(text: shown ?? link)
            GlassEffectContainer {
                HStack(spacing: 12) {
                    Button(said("copy"), systemImage: "doc.on.doc") {
                        core.copied = link
                        core.copy(link)
                    }
                    ShareLink(item: link) { Label(said("share"), systemImage: "square.and.arrow.up") }
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }
}

struct InvitePage: View {
    @Environment(Core.self) private var core
    @State private var name = ""
    @State private var made: Invitation?
    @State private var code: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section { Text(said("invite_about")).foregroundStyle(Ink.faint).bare() }
            if let made {
                Section {
                    Shared(link: made.link, shown: code).bare()
                } footer: {
                    Text(said("live_about"))
                }
                .task { await live(made) }
            } else {
                Section { TextField(said("contact_name"), text: $name).textContentType(.none) } footer: { Text(said("name_later")) }
                Main(said("create_link"), busy: busy) { invite() }.bare()
            }
        }
        .page(said("invitation"))
        .animation(.glide, value: made)
    }

    private func invite() {
        busy = true
        Task {
            made = await core.ask { [name] in try $0.invite(name: name) }
            busy = false
        }
    }

    /// The mark in the code on the screen changes every half a minute.
    private func live(_ made: Invitation) async {
        while !Task.isCancelled {
            code = await core.ask { try $0.liveCode(contact: made.contact, link: made.link) }
            let step = 30.0
            try? await Task.sleep(for: .seconds(step - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: step) + 0.05))
        }
    }
}

/// An invitation or a channel link: from the clipboard, the camera or a picture.
struct OpenPage: View {
    @Environment(Core.self) private var core
    @State private var link = ""
    @State private var name = ""
    /// A code our camera took right from a screen: it verifies both at once.
    @State private var seen: String?
    @State private var busy = false
    /// How many times a link has come from elsewhere than a picture.
    @State private var typed = 0

    private var channel: Bool { isChannel(link: link) }
    private var known: Bool { link.hasPrefix("msgr:") || channel }

    var body: some View {
        Form {
            Section { Text(said("open_about")).foregroundStyle(Ink.faint).bare() }
            Section {
                Finder(typed: typed) { code, live in
                    guard code.hasPrefix("msgr:") || isChannel(link: code) else { return core.say(said("no_code_there")) }
                    (link, seen) = (code, live ? code : nil)
                }
                PasteButton(payloadType: String.self) { @Sendable texts in
                    let text = texts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Task { @MainActor in
                        if text != core.copied, text.hasPrefix("msgr:") || isChannel(link: text) { put(text) } else { core.say(said("nothing_to_paste")) }
                    }
                }
                .labelStyle(.titleAndIcon)
                .buttonBorderShape(.capsule)
            }
            Section {
                // No need to read a correct link: it folds into one line.
                TextField(said("link"), text: Binding { link } set: { if $0 != link { put($0) } }, axis: known ? .horizontal : .vertical)
                    .lineLimit(known ? 1...1 : 3...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("link")
                if !channel { TextField(said("contact_name"), text: $name) }
            } footer: {
                if known, !channel, name.trimmingCharacters(in: .whitespaces).isEmpty { Text(said("name_later")) }
            }
            Main(said("accept"), busy: busy, enabled: !link.isEmpty, action: accept).bare()
        }
        .page(said("open_link"))
        .animation(.glide, value: link)
        .onChange(of: core.arrived, initial: true) {
            guard let arrived = core.arrived else { return }
            core.arrived = nil
            put(arrived)
        }
    }

    private func put(_ text: String) {
        link = text
        typed += 1
    }

    private func accept() {
        let (sent, then, visit) = (link, core.concealed, core.visits)
        busy = true
        Task {
            let id: Int64?? = await core.ask { [name, channel, seen] s in
                let id = channel ? try s.follow(link: sent) : try s.join(link: sent, name: name, seen: sent == seen)
                // An old link may lead to a chat that is hidden now: there is nothing to show, and that is not told.
                let here = try s.contacts().contains { $0.id == id } || s.channels().contains { $0.id == id }
                return here ? id : nil
            }
            busy = false
            // Another link may have come first, in this page or in a new one.
            guard let id, link == sent, visit == core.visits else { return }
            if let id, core.concealed == then { core.visit(id) } else { core.pages = [] }
        }
    }
}

/// Where a code comes from: the camera or a picture.
struct Finder: View {
    /// Another one is what the person has put there by hand meanwhile.
    var typed: AnyHashable = 0
    /// A code that proves who it is comes only by the camera: whoever passed a picture on could have replaced it.
    var live = false
    /// The code, and whether our camera took it right from a screen.
    let found: (String, Bool) -> Void
    @State private var looking = false
    @State private var choosing = false
    @State private var chosen: PhotosPickerItem?
    @Environment(Core.self) private var core

    /// The first time the system asks whether we may.
    private func look() {
        chosen = nil
        Task { if await AVCaptureDevice.requestAccess(for: .video) { looking = true } else { await core.sayOnReturn(said("no_camera"), since: core.logins, aloud: false) } }
    }

    var body: some View {
        Menu {
            if DataScannerViewController.isSupported { Button(said("camera"), systemImage: "camera", action: look) }
            if !live { Button(said("gallery"), systemImage: "photo") { choosing = true } }
        } label: {
            Label(said(live ? "camera" : "camera_or_gallery"), systemImage: "qrcode.viewfinder")
        }
        // There would be nothing in the menu.
        .disabled(live && !DataScannerViewController.isSupported)
        .photosPicker(isPresented: $choosing, selection: $chosen, matching: .images)
        .onChange(of: typed) { chosen = nil }
        // Together with the page: a cloud that answers late must not undo what was decided after it.
        .task(id: chosen) {
            guard let now = chosen else { return }
            var request = DetectBarcodesRequest()
            request.symbologies = [.qr]
            let raw = try? await now.loadTransferable(type: Data.self)
            let codes = if let raw { try? await request.perform(on: raw) } else { nil as [BarcodeObservation]? }
            guard !Task.isCancelled else { return }
            chosen = nil
            found(codes?.lazy.compactMap(\.payloadString).first ?? "", false)
        }
        .fullScreenCover(isPresented: $looking) {
            NavigationStack {
                Looking { code in
                    looking = false
                    if let code { found(code, true) } else { core.say(said("no_camera")) }
                }
                .ignoresSafeArea()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { looking = false } } }
            }
        }
    }
}

/// The camera that looks for a code. Nothing of what it sees is kept. Without an answer: the camera has failed.
private struct Looking: UIViewControllerRepresentable {
    let found: (String?) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            // Not while the page is being drawn.
            Task { [eye = context.coordinator] in eye.end(nil) }
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Eye) { scanner.stopScanning() }

    func makeCoordinator() -> Eye { Eye(found: found) }

    @MainActor
    final class Eye: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String?) -> Void)?

        init(found: @escaping (String?) -> Void) { self.found = found }

        /// Once: the code stays in the frame.
        func end(_ code: String?) {
            found?(code)
            found = nil
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { end(nil) }

        func dataScanner(_ scanner: DataScannerViewController, didAdd new: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in new {
                // Other people's codes in the frame do not get in the way.
                guard let text = code.payloadStringValue, text.hasPrefix("msgr") || !bridges(text: text).isEmpty else { continue }
                end(text)
            }
        }
    }
}

struct NewGroupPage: View {
    @Environment(Core.self) private var core
    @State private var name = ""
    @State private var me = ""
    @State private var busy = false

    var body: some View {
        Form {
            Section { Text(said("group_about")).foregroundStyle(Ink.faint).bare() }
            Section {
                TextField(said("title"), text: $name)
                TextField(said("group_me"), text: $me)
            }
            Main(said("create"), busy: busy, enabled: !name.isBlank && !me.isBlank) {
                busy = true
                Task {
                    core.show(from: .newGroup, await core.ask { [name, me] in try $0.createGroup(name: name, me: me) })
                    busy = false
                }
            }
            .bare()
        }
        .page(said("new_group"))
        .task { if let own = await core.ask({ try $0.myName() }) ?? nil, me.isEmpty { me = own } }
    }
}

struct NewChannelPage: View {
    @Environment(Core.self) private var core
    @State private var name = ""
    @State private var direct = true
    @State private var busy = false

    var body: some View {
        Form {
            Section { Text(said("channel_about")).foregroundStyle(Ink.faint).bare() }
            if !direct { Warning(said("channel_service")).bare() }
            Section { TextField(said("title"), text: $name) }
            Main(said("create"), busy: busy, enabled: !name.isBlank) {
                busy = true
                Task {
                    core.show(from: .newChannel, await core.ask { [name] in try $0.createChannel(name: name) })
                    busy = false
                }
            }
            .bare()
        }
        .page(said("new_channel"))
        .task { direct = await core.ask { try $0.network().direct } ?? true }
    }
}

private extension Core {
    /// What was just created is opened with its details at once: people are invited there and the link is taken there. Not if
    /// the person has left the page it was created on.
    func show(from page: Page, _ id: Int64?) {
        guard let id, pages.last == page else { return }
        pages = [.chat(id), .about(id)]
    }
}

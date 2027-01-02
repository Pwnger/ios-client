import SwiftUI

/// The main button of a screen. While work is in progress, a live waiting mark replaces the label.
struct Main: View {
    let label: String
    var busy = false
    var enabled = true
    let action: () -> Void

    init(_ label: String, busy: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        (self.label, self.busy, self.enabled, self.action) = (label, busy, enabled, action)
    }

    var body: some View {
        Button { if !busy { action() } } label: {
            ZStack {
                Text(label).font(.headline).opacity(busy ? 0 : 1)
                if busy { Emblem(mood: .seeking).frame(width: 28).transition(.scale.combined(with: .opacity)) }
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .animation(.leap, value: busy)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .foregroundStyle(Ink.onPrimary)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

struct Quiet: View {
    let label: String
    let action: () -> Void

    init(_ label: String, action: @escaping () -> Void) { (self.label, self.action) = (label, action) }

    var body: some View {
        Button(label, action: action).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
    }
}

/// Password field: the system neither remembers it nor offers one of its own.
struct Secret: View {
    let label: String
    @Binding var text: String
    /// Which of the fields of its page it is: without an action of its own it leads to the next one.
    let at: FocusState<Int?>.Binding
    let place: Int
    let done: (() -> Void)?
    @Environment(Core.self) private var core
    @State private var shown = false

    init(_ label: String, _ text: Binding<String>, _ at: FocusState<Int?>.Binding, _ place: Int = 0, done: (() -> Void)? = nil) {
        (self.label, _text, self.at, self.place, self.done) = (label, text, at, place, done)
    }

    var body: some View {
        HStack {
            SwiftUI.Group {
                if shown { TextField(label, text: $text) } else { SecureField(label, text: $text) }
            }
            .focused(at, equals: place)
            // Shown, the field takes what the keyboard makes of quotes and dashes, and hidden it does not.
            .onChange(of: text) { _, now in if now != now.straight { text = now.straight } }
            // Whoever lifts the curtain finds nothing of what was typed before it.
            .onChange(of: core.hidden) { if core.hidden { text = "" } }
            .textContentType(.oneTimeCode)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(done == nil ? .next : .go)
            .onSubmit { if let done { done() } else { at.wrappedValue = place + 1 } }
            Button(said(shown ? "hide_password" : "show_password"), systemImage: shown ? "eye.slash" : "eye") {
                shown.toggle()
                at.wrappedValue = place
            }
            .labelStyle(.iconOnly)
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(Ink.faint)
        }
        .boxed()
    }
}

/// A line of so many characters at most, and how many of them are left.
struct Limited: View {
    let label: String
    @Binding var text: String
    let most: Int
    var wraps = false

    private var left: Int { most - text.unicodeScalars.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(label, text: $text, axis: wraps ? .vertical : .horizontal)
                .lineLimit(wraps ? 1...4 : 1...1)
                .boxed()
                .onChange(of: text) { _, now in
                    // The core cleans it once more; here it only has to be seen where the end is.
                    let clean = String(String.UnicodeScalarView(now.replacing("\n", with: " ").unicodeScalars.prefix(most)))
                    if clean != now { text = clean }
                }
            Text(said("characters_left", left))
                .font(.caption)
                .foregroundStyle(Ink.faint)
                .contentTransition(.numericText())
                .animation(.glide, value: left)
                .padding(.leading, 16)
        }
    }
}

extension View {
    /// A page of plain rows. Only what hangs over the content is made of glass.
    func page(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Ink.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
    }

    /// Something in a form that stands on the page itself and not on a row.
    func bare() -> some View {
        frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(.init(top: 8, leading: 0, bottom: 8, trailing: 0)).listRowSeparator(.hidden)
    }

    /// The ground of a field.
    func boxed() -> some View {
        padding(.horizontal, 16).padding(.vertical, 15).background(Ink.card, in: .rect(cornerRadius: 18, style: .continuous))
    }

    /// The screen stays on while something long goes on.
    func awake(_ on: Bool = true) -> some View {
        onChange(of: on, initial: true) { UIApplication.shared.isIdleTimerDisabled = on }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// A sheet from somewhere inside a chat: the letters under it are not being read.
    func lies(above on: Bool) -> some View { modifier(Above(on: on)) }

    /// A question before what cannot be undone.
    func sure(_ title: String, _ text: String, _ yes: String, _ asked: Binding<Bool>, then: @escaping () -> Void) -> some View {
        confirmationDialog(title, isPresented: asked, titleVisibility: .visible) {
            Button(yes, role: .destructive, action: then)
            Button(said("cancel"), role: .cancel) {}
        } message: {
            Text(text)
        }
    }
}

/// A complaint is a letter in the person's own mail app: this one sends nothing itself.
private struct Complaining: ViewModifier {
    @Binding var asked: Bool
    @Environment(Core.self) private var core

    func body(content: Self.Content) -> some View {
        let address = complaints()
        content.alert(said("report"), isPresented: $asked) {
            Button(said("report_write")) {
                guard let letter = URL(string: "mailto:\(address)?subject=Pwnger") else { return }
                // Not by `openURL`: in a chat that one asks about every link.
                UIApplication.shared.open(letter) { done in if !done { core.say(address) } }
            }
            Button(said("copy")) { UIPasteboard.general.string = address }
            Button(said("cancel"), role: .cancel) {}
        } message: {
            Text(said("report_about") + "\n\n" + address)
        }
    }
}

extension View {
    func complaining(_ asked: Binding<Bool>) -> some View { modifier(Complaining(asked: asked)) }
}

private struct Above: ViewModifier {
    let on: Bool
    @Environment(Core.self) private var core
    @State private var counted = false

    func body(content: Self.Content) -> some View {
        content.onChange(of: on, initial: true) { count(on) }.onDisappear { count(false) }
    }

    private func count(_ now: Bool) {
        if now != counted { core.above += now ? 1 : -1 }
        counted = now
    }
}

/// What is wrong with what was typed.
struct Wrong: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Ink.error)
            .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A warning that cannot be passed by.
struct Warning: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Ink.onWarmSoft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Ink.warmSoft, in: .rect(cornerRadius: 22, style: .continuous))
    }
}

/// Colours and shapes of contacts: a person is recognized by the patch before the name is read.
struct Face: View {
    let talk: Talk
    let size: Double
    /// Whether they are here now.
    var dot = true
    @Environment(Core.self) private var core
    @State private var photo: Image?
    @Environment(\.accessibilityReduceMotion) private var still

    private static let shapes: [Lobed] = [.cookie6, .cookie9, .clover, .cookie4, .sunny, .cookie12, .cookie7]
    private static let tones: [(UInt32, UInt32)] = [
        (0xBFEBDD, 0x05302B), (0xFFD3BD, 0x3B1200), (0xFFE08A, 0x261B00), (0xCFE0FF, 0x0B1F47), (0xF7CFE0, 0x3D0A22), (0xD9EBA8, 0x1D2900),
    ]

    var body: some View {
        let shape = Blob(Self.shapes[Int(talk.id) % Self.shapes.count])
        let (back, ink) = Self.tones[Int(talk.id) % Self.tones.count]
        let online = talk.contact?.online == true
        ZStack {
            // The contact appeared: their mark turns around once.
            shape.fill(Color(uiColor: UIColor(rgb: back))).rotationEffect(.degrees(online && !still ? 360 : 0)).animation(.spring(duration: 1, bounce: 0.4), value: online)
            if let photo {
                photo.resizable().scaledToFill().frame(width: size, height: size).clipShape(shape)
            } else {
                // Until the photo is read, the letter stands in for it.
                sign.foregroundStyle(Color(uiColor: UIColor(rgb: ink)))
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if online, dot {
                Circle().fill(Ink.online).stroke(Ink.ground, lineWidth: size / 26).frame(width: size / 4, height: size / 4).transition(.scale)
            }
        }
        .animation(.leap, value: online)
        .accessibilityHidden(true)
        .task(id: talk.contact?.photo?.blob) {
            guard let blob = talk.contact?.photo?.blob else { return photo = nil }
            let new = await core.picture(blob, side: 256)
            // Another one has been set meanwhile, or none.
            if !Task.isCancelled { photo = new.map { Image(decorative: $0, scale: 1) } }
        }
    }

    @ViewBuilder private var sign: some View {
        switch talk.kind {
        case .person: Text(talk.name.first.map { String($0).uppercased() } ?? "?").font(.loud(size * 0.36))
        case .crowd: Image(systemName: "person.3.fill").font(.system(size: size * 0.3))
        case .feed: Image(systemName: "megaphone.fill").font(.system(size: size * 0.36))
        }
    }
}

extension Core {
    /// A picture out of the database: whole, or with this side at most.
    func picture(_ blob: Int64, side: Int32? = nil) async -> CGImage? {
        let (name, before) = ("\(blob) \(side ?? 0)" as NSString, concealed)
        // `as?` would say yes to anything here.
        if let known = pictures.object(forKey: name) { return (known as! CGImage) }
        let image = await ask { s in
            var p = try side.map { try s.smallPhoto(blob: blob, side: $0) } ?? s.photo(blob: blob)
            // Its points are wiped together with it.
            let size = p.rgba.count
            let points = UnsafeMutableRawBufferPointer.allocate(byteCount: max(size, 1), alignment: 16)
            p.rgba.copyBytes(to: points)
            p.rgba.resetBytes(in: 0..<size)
            let data = CGDataProvider(dataInfo: nil, data: points.baseAddress!, size: size) { _, at, size in
                memset_s(UnsafeMutableRawPointer(mutating: at), size, 0, size)
                UnsafeMutableRawPointer(mutating: at).deallocate()
            }
            guard let data else {
                points.deallocate()
                return Plate(image: nil)
            }
            let image = CGImage(
                width: Int(p.width), height: Int(p.height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(p.width) * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            return Plate(image: image)
        }?.image
        // A whole one is big, or must not stay.
        if let image, side != nil, before == concealed { pictures.setObject(image, forKey: name, cost: image.bytesPerRow * image.height) }
        return image
    }
}

/// A finished picture does not change, and any thread may have it.
private struct Plate: @unchecked Sendable { let image: CGImage? }

extension View {
    /// Photos, films and recordings run the same way in every language, and a finger is measured from the left everywhere:
    /// nothing in here is mirrored for those who write from the right.
    func alike() -> some View { environment(\.layoutDirection, .leftToRight) }
}

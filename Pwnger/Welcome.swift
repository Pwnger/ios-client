import PhotosUI
import SwiftUI

/// The pages of the first start before the password.
struct Welcome: View {
    @Binding var me: Me
    let restore: () -> Void

    var body: some View {
        switch me.step {
        case 0: Hello(next: { me.step = 1 }, restore: restore)
        case 1: Truth { me.step = Me.profileStep }
        default: Introduce(me: $me) { me.step = Me.passwordStep }
        }
    }
}

/// One page: what it says in the middle, and the buttons always in sight.
private struct Leaf<Words: View, Buttons: View>: View {
    @ViewBuilder let words: Words
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ScrollView {
            words.frame(maxWidth: 480).padding(.horizontal, 24).padding(.vertical, 8).containerRelativeFrame(.horizontal)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) { buttons }.frame(maxWidth: 480).padding(.horizontal, 24).padding(.vertical, 12)
        }
    }
}

private struct Hello: View {
    let next: () -> Void
    let restore: () -> Void
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Leaf {
            VStack(spacing: 16) {
                Emblem()
                    .frame(width: 208)
                    .rotationEffect(.degrees(here || still ? 0 : -160))
                    .scaleEffect(here || still ? 1 : 0.01)
                    .overlay(alignment: .topTrailing) {
                        Text(said("beta"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Ink.onPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Ink.primary, in: .capsule)
                            .padding(.top, 12)
                            .arrives(4)
                    }
                Text("Pwnger").font(.loud(18, .headline)).foregroundStyle(Ink.primary).padding(.top, 4).arrives(2)
                Text(said("slogan")).font(.loud(28)).arrives(3).accessibilityAddTraits(.isHeader)
                Text(said("create_about")).foregroundStyle(Ink.faint).arrives(4)
            }
            .multilineTextAlignment(.center)
        } buttons: {
            Main(said("go_on"), action: next).arrives(5)
            Quiet(said("have_words"), action: restore).arrives(6)
        }
        .onAppear { withAnimation(.spring(duration: 1.1, bounce: 0.4)) { here = true } }
    }
}

/// What a person gets here, and what they will miss.
enum Fact: Int, CaseIterable, Identifiable {
    case ads, eyes, forms, centre, strong, slow, asleep, battery, traffic, few

    var id: Int { rawValue }
    var good: Bool { rawValue <= Self.strong.rawValue }

    var title: String {
        switch self {
        case .ads: said("no_ads")
        case .eyes: said("no_eyes")
        case .forms: said("no_forms")
        case .centre: said("no_centre")
        case .strong: said("strong")
        case .slow: said("slow")
        case .asleep: said("asleep")
        case .battery: said("battery_cost")
        case .traffic: said("data_cost")
        case .few: said("few")
        }
    }

    var about: String {
        switch self {
        case .ads: said("no_ads_about")
        case .eyes: said("no_eyes_about")
        case .forms: said("no_forms_about")
        case .centre: said("no_centre_about")
        case .strong: said("strong_about")
        case .slow: said("slow_about")
        case .asleep: said("asleep_about")
        case .battery: said("battery_cost_about")
        case .traffic: said("data_cost_about")
        case .few: said("few_about")
        }
    }

    var scene: Play {
        switch self {
        case .ads: noAds
        case .eyes: noEyes
        case .forms: noForms
        case .centre: noCentre
        case .strong: Pwnger.strong
        case .slow: Pwnger.slow
        case .asleep: Pwnger.asleep
        case .battery: hungry
        case .traffic: heavy
        case .few: Pwnger.few
        }
    }

    /// With every film the screen itself takes another shape.
    var screen: Lobed {
        let all: [Lobed] = [.cookie9, .cookie6, .cookie12, .clover, .cookie7, .cookie4, .cookie9, .cookie6, .sunny, .cookie12]
        return all[rawValue]
    }
}

private struct Truth: View {
    let next: () -> Void
    @State private var at = Fact.ads
    @State private var before = Fact.ads
    @State private var turned = 1.0
    @State private var since = Date.now
    /// Whoever has touched the page looks at it at their own pace.
    @State private var alone = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var aloud
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height

    private var heading: some View { Text(said("expect")).font(.loud(26)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader).arrives(0) }
    private var consent: some View { Text(said("agree")).font(.caption).foregroundStyle(Ink.faint).multilineTextAlignment(.center) }

    private var papers: some View { Papers { alone = false } }

    var body: some View {
        // With the largest letters, or on its side, only the button stands still: there is no room for anything else.
        let huge = type.isAccessibilitySize || height == .compact
        ScrollViewReader { list in
            VStack(spacing: 12) {
                if !huge {
                    heading
                    screen.containerRelativeFrame(.vertical) { tall, _ in min(max(tall * 0.24, 96), 188) }.arrives(1)
                }
                ScrollView {
                    VStack(spacing: 3) {
                        if huge { heading }
                        ForEach(Fact.allCases) { fact in
                            row(fact).id(fact).arrives(2 + fact.rawValue)
                        }
                        if huge {
                            consent.padding(.top, 12)
                            papers
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
                // What one agrees to is read above the list and not through it.
                .scrollEdgeEffectStyle(.hard, for: .bottom)
                .onScrollPhaseChange { _, now in if now == .interacting { alone = false } }
            }
            .frame(maxWidth: 528)
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: 4) {
                    if !huge {
                        consent
                        papers
                    }
                    Main(said("accept_and_go"), action: next)
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .onChange(of: at) { withAnimation(still ? nil : .glide) { list.scrollTo(at, anchor: .center) } }
        }
        .task(id: "\(at) \(still) \(aloud)") {
            since = .now
            guard !still, !aloud else { return }
            try? await Task.sleep(for: .seconds(Film.seconds + 1.4))
            if !Task.isCancelled, alone, let next = Fact(rawValue: at.rawValue + 1) { show(next) }
        }
    }

    private var screen: some View {
        ZStack {
            Blob(before.screen, at.screen, part: turned).fill(at.good ? Ink.primarySoft : Ink.warmSoft)
            GeometryReader { room in
                Film(scene: at.scene, since: since).padding(min(room.size.width, room.size.height) * 0.21)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func show(_ fact: Fact) {
        guard fact != at else { return }
        (before, turned) = (at, 0)
        withAnimation(still ? nil : .leap) { (at, turned) = (fact, 1) }
    }

    private func row(_ fact: Fact) -> some View {
        let now = fact == at
        return Button {
            alone = false
            show(fact)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: fact.good ? "checkmark" : "exclamationmark.triangle").foregroundStyle(fact.good ? Ink.primary : Ink.warm)
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.title).font(.subheadline.weight(.semibold))
                    if now || aloud { Text(fact.about).font(.subheadline).transition(.opacity) }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(now ? (fact.good ? Ink.onPrimarySoft : Ink.onWarmSoft) : Color.primary)
            .background(now ? (fact.good ? Ink.primarySoft : Ink.warmSoft) : Ink.card, in: .rect(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(now ? .isSelected : [])
    }
}

/// What a person agrees to. The texts lie in the program: to read them, no page on the net is asked for.
enum Paper: String, Identifiable, CaseIterable {
    case privacy, terms

    var id: String { rawValue }
    var title: String { self == .privacy ? said("privacy_policy") : said("terms") }

    var lines: [String] {
        guard let file = Bundle.main.url(forResource: rawValue, withExtension: "md"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }
}

struct Papers: View {
    var touched: () -> Void = {}
    @State private var open: Paper?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let room = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 16))
        room {
            ForEach(Paper.allCases) { paper in
                Button {
                    touched()
                    open = paper
                } label: {
                    Text(paper.title).underline().font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            }
        }
        // In a row of a form a tap would press both.
        .buttonStyle(.borderless)
        .sheet(item: $open) { Reading(paper: $0) }
    }
}

private struct Reading: View {
    let paper: Paper
    @Environment(\.dismiss) private var close

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(paper.lines.enumerated()), id: \.offset) { _, line in
                        let level = line.prefix { $0 == "#" }.count
                        let text = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
                        Text(level > 0 ? AttributedString(text) : (try? AttributedString(markdown: text)) ?? AttributedString(text))
                            .font(level == 1 ? .loud(22) : level == 2 ? .headline : .body)
                            .padding(.top, level > 0 ? 8 : 0)
                            .accessibilityAddTraits(level > 0 ? .isHeader : [])
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(24)
            }
            .background(Ink.ground)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { close() } } }
        }
    }
}

/// A name, a photo and a line about oneself. Each of them may be left out.
private struct Introduce: View {
    @Binding var me: Me
    let next: () -> Void
    @State private var chosen: PhotosPickerItem?
    @State private var busy = false

    var body: some View {
        Leaf {
            VStack(spacing: 12) {
                Text(said("about_you")).font(.loud(26)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader).arrives(0)
                Likeness(photo: me.photo, busy: $busy) { me.photo = $0 }.arrives(1)
                Limited(label: said("your_name"), text: $me.name, most: Int(longestName())).arrives(2)
                Limited(label: said("about_yourself"), text: $me.about, most: Int(longestAbout()), wraps: true).arrives(3)
                Text(said("me_about")).font(.footnote).foregroundStyle(Ink.faint).arrives(4)
            }
        } buttons: {
            Main(said("make_profile"), busy: busy, action: next)
        }
    }
}

/// Our own photo: a tap chooses another one.
struct Likeness: View {
    let photo: Data?
    @Binding var busy: Bool
    let change: (Data?) -> Void
    @State private var choosing = false
    @State private var chosen: PhotosPickerItem?
    @Environment(Core.self) private var core

    var body: some View {
        Button { choosing = true } label: {
            ZStack {
                if let photo, let image = UIImage(data: photo) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 144, height: 144).clipShape(.circle).transition(.scale.combined(with: .opacity)).id(photo)
                } else {
                    Blob(.cookie9).fill(Ink.primarySoft)
                    Image(systemName: "camera.fill").font(.largeTitle).foregroundStyle(Ink.onPrimarySoft)
                }
                if busy { ProgressView() }
            }
            .frame(width: 144, height: 144)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .photosPicker(isPresented: $choosing, selection: $chosen, matching: .images)
        .disabled(busy)
        .accessibilityLabel(said("choose_photo"))
        .overlay(alignment: .topTrailing) {
            if photo != nil {
                Button(said("remove_photo"), systemImage: "xmark") {
                    // The one that is still on its way is not wanted either.
                    chosen = nil
                    busy = false
                    change(nil)
                }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .transition(.scale)
            }
        }
        .animation(.leap, value: photo)
        // Together with the page: a cloud that answers late must not undo what was chosen after it.
        .task(id: chosen) {
            guard let now = chosen else { return }
            busy = true
            let raw = try? await now.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            busy = false
            if let small = raw.flatMap(square) { change(small) } else { core.say(said("damaged")) }
            chosen = nil
        }
    }
}

/// The middle of a picture as the small square JPEG the core takes: the rest is never seen.
func square(_ raw: Data) -> Data? {
    guard let image = UIImage(data: raw), image.size.width > 0, image.size.height > 0 else { return nil }
    let side = 512.0
    let scale = side / min(image.size.width, image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    (format.scale, format.opaque) = (1, true)
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.85) { _ in
        image.draw(in: CGRect(origin: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), size: size))
    }
}

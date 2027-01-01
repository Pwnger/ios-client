import SwiftUI

/// Marks the words that are hidden until the person taps them.
private struct Hidden: TextAttribute {}

/// The words of a letter: emphasis, addresses and what is hidden in them.
struct Lettering: View {
    let words: Words
    let links: [Address]
    /// The hidden words have been uncovered.
    let bare: Bool
    /// The room that the time takes at the end of the last line.
    let foot: Double
    let ink: Color
    let uncover: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(Core.self) private var core

    private var veiled: Bool { words.marks.contains(where: \.hidden) }

    var body: some View {
        // Made once and not for every frame.
        let text = pieces
        // Nothing moves without a reason: only what is hidden glimmers.
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !veiled || bare || still || core.closed)) { time in
            text.textRenderer(Veil(bare: bare ? 1 : 0, time: time.date.timeIntervalSinceReferenceDate, ink: ink))
        }
        .animation(still ? nil : .easeOut(duration: 0.5), value: bare)
        .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            if veiled, !bare {
                GeometryReader { room in
                    let spots = spots(layouts, room)
                    // The system takes a near miss for a hit, and here it must not.
                    Color.clear.contentShape(spots).onTapGesture { if spots.contains($0) { uncover() } }
                }
                .alike()
            }
        }
    }

    /// Where the hidden words stand: a tap on anything else uncovers nothing.
    private func spots(_ layouts: Text.LayoutKey.Value, _ room: GeometryProxy) -> Path {
        Path { path in
            for text in layouts {
                let corner = room[text.origin]
                for line in text.layout {
                    for run in line where run[Hidden.self] != nil { path.addRect(run.typographicBounds.rect.offsetBy(dx: corner.x, dy: corner.y)) }
                }
            }
        }
    }

    /// Those that may be known of by now: an address among hidden words would tell them.
    static func shown(_ links: [Address], _ words: Words, _ bare: Bool) -> [Address] {
        bare ? links : links.filter { link in !words.marks.contains { $0.hidden && $0.start < link.end && link.start < $0.end } }
    }

    /// Joined at once: one inside the other, hundreds of them would be too deep. Only a text of its own can be marked as hidden.
    private var pieces: Text {
        let whole = Self.styled(words, Self.shown(links, words, bare))
        var all = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: 2)
        for run in whole.runs[\.veil] {
            let piece = Text(AttributedString(whole[run.1]))
            all.appendInterpolation(run.0 == true ? piece.customAttribute(Hidden()) : piece)
        }
        // An empty picture as wide as the time: if the last line has no room for it, it makes a new one.
        if foot > 0 { all.appendInterpolation(Text(Image(size: CGSize(width: foot, height: 1)) { _ in })) }
        return Text(LocalizedStringKey(stringInterpolation: all))
    }

    /// Places come from the core in units of UTF-16.
    static func styled(_ words: Words, _ links: [Address]) -> AttributedString {
        let plain = words.text as NSString
        var text = AttributedString(words.text)
        func place(_ start: Int32, _ end: Int32) -> Range<AttributedString.Index>? {
            let (start, end) = (Int(start), Int(end))
            guard 0 <= start, start < end, end <= plain.length else { return nil }
            return Range(NSRange(location: start, length: end - start), in: text)
        }
        for mark in words.marks {
            guard let place = place(mark.start, mark.end) else { continue }
            if mark.bold { text[place].inlinePresentationIntent = (text[place].inlinePresentationIntent ?? []).union(.stronglyEmphasized) }
            if mark.italic { text[place].inlinePresentationIntent = (text[place].inlinePresentationIntent ?? []).union(.emphasized) }
            if mark.underline { text[place].underlineStyle = .single }
            if mark.strike { text[place].strikethroughStyle = .single }
            if mark.hidden { text[place].veil = true }
        }
        for link in links {
            guard let place = place(link.start, link.end) else { continue }
            text[place].link = URL(string: link.address)
            text[place].underlineStyle = .single
        }
        return text
    }
}

private enum VeilKey: AttributedStringKey {
    typealias Value = Bool
    static let name = "veil"
}

private extension AttributeScopes {
    struct OurAttributes: AttributeScope { let veil: VeilKey }
}

private extension AttributeDynamicLookup {
    subscript<T: AttributedStringKey>(dynamicMember path: KeyPath<AttributeScopes.OurAttributes, T>) -> T { self[T.self] }
}

/// A cloud of grains stands where the hidden words are. Uncovered, it blows away and the words come through.
private struct Veil: TextRenderer {
    var bare: Double
    let time: Double
    let ink: Color

    var animatableData: Double {
        get { bare }
        set { bare = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard run[Hidden.self] != nil, bare < 1 else {
                    context.draw(run)
                    continue
                }
                if bare > 0 {
                    var words = context
                    words.opacity = bare
                    words.draw(run)
                }
                var grains = context
                grains.opacity = 1 - bare
                let place = run.typographicBounds.rect
                // A grain for every ten square points, and not more than one line of any length needs.
                for i in 0..<min(Int(place.width * place.height / 10), 400) {
                    let (a, b) = (Self.noise(i, 1), Self.noise(i, 2))
                    let turn = time * (0.6 + a) + b * 2 * .pi
                    let x = place.minX + place.width * a + 3 * cos(turn) + bare * 24 * (a - 0.5)
                    let y = place.minY + place.height * b + 2 * sin(turn * 1.3) - bare * 16 * b
                    let side = 1 + Self.noise(i, 3)
                    grains.fill(Path(ellipseIn: CGRect(x: x, y: y, width: side, height: side)), with: .color(ink.opacity(0.35 + 0.6 * abs(sin(turn)))))
                }
            }
        }
    }

    /// The same number from 0 to 1 for the same grain each time.
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i * 127 + salt * 311)) * 43758.5453
        return x - x.rounded(.down)
    }
}

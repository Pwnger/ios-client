import SwiftUI

/// Night mail: deep sea green and mint. Orange is the signal: recording, new, what is happening now.
enum Ink {
    static let primary = shade(0x0E5A52, 0x7FE0C3)
    static let onPrimary = shade(0xFFFFFF, 0x00382F)
    static let primarySoft = shade(0xBFEBDD, 0x0F5148)
    static let onPrimarySoft = shade(0x05302B, 0xBFF3E3)
    static let signal = shade(0xB23C0B, 0xFFB08A)
    static let onSignal = shade(0xFFFFFF, 0x4A1B00)
    static let warm = shade(0x735600, 0xF2CC5B)
    static let onWarm = shade(0xFFFFFF, 0x3D2F00)
    static let warmSoft = shade(0xFFE08A, 0x574400)
    static let onWarmSoft = shade(0x261B00, 0xFFE49A)
    static let ground = shade(0xF4F6F3, 0x0D1211)
    static let card = shade(0xFFFFFF, 0x161D1B)
    static let theirs = shade(0xE1E8E4, 0x232C2A)
    static let faint = shade(0x3F4A47, 0xBDC8C4)
    static let error = shade(0xBA1A1A, 0xFFB4AB)
    static let errorSoft = shade(0xFFDAD6, 0x93000A)
    static let online = Color(red: 0x22 / 255, green: 0xB0 / 255, blue: 0x7D / 255)

    private static func shade(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension Font {
    /// The voice of the program: its name and headlines. Everything that is read is set in the font of the system.
    static func loud(_ size: CGFloat, _ style: Font.TextStyle = .title) -> Font {
        .custom("Unbounded", size: size, relativeTo: style).weight(.bold)
    }
}

/// Words out of the catalogue. `tools/words.py` checks that every key is there in both languages.
func said(_ key: String, _ values: any CVarArg...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: "?", table: nil)
    assert(text != "?", "no words for \(key)")
    return values.isEmpty ? text : String(format: text, locale: .current, arguments: values)
}

extension Animation {
    /// Things settle with a small leap over the end, as on the other systems.
    static let leap = Animation.spring(duration: 0.5, bounce: 0.35)
    static let glide = Animation.spring(duration: 0.4, bounce: 0.12)
}

/// Things come up one after another, and none of them waits for the one before it to settle.
private struct Arrives: ViewModifier {
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Self.Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || still ? 0 : 32)
            .onAppear { withAnimation(.spring(duration: 0.52, bounce: 0.25).delay(Double(order) * 0.09)) { here = true } }
    }
}

extension View {
    func arrives(_ order: Int) -> some View { modifier(Arrives(order: order)) }
}

/// The places with the words that were sought stand out.
func marked(_ text: String, _ words: String) -> AttributedString {
    var marked = AttributedString(text)
    var rest = marked.startIndex..<marked.endIndex
    while !words.isEmpty, let found = marked[rest].range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) {
        marked[found].inlinePresentationIntent = .stronglyEmphasized
        rest = found.upperBound..<marked.endIndex
    }
    return marked
}

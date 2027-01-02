import SwiftUI

/// The field for a message. The field of SwiftUI knows plain text only, so this is the one underneath it: the styles stand in the
/// menu that the system shows over selected words.
struct Field: UIViewRepresentable {
    @Binding var words: Words
    /// The cursor is here.
    @Binding var here: Bool
    let enabled: Bool
    let pen: Pen
    @Environment(Core.self) private var core

    static let inset = EdgeInsets(top: 13, leading: 18, bottom: 13, trailing: 18)
    private static let lines = 6.0

    func makeCoordinator() -> Hand { Hand(self) }

    func makeUIView(context: Context) -> UITextView {
        let field = Typing()
        field.take = { [core] in core.copy($0) }
        field.delegate = context.coordinator
        field.backgroundColor = .clear
        field.textContainerInset = UIEdgeInsets(top: Self.inset.top, left: Self.inset.leading, bottom: Self.inset.bottom, right: Self.inset.trailing)
        field.textContainer.lineFragmentPadding = 0
        // No words of ours go to a model of the system, and no pictures come from one.
        field.writingToolsBehavior = .none
        field.supportsAdaptiveImageGlyph = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityLabel = said("message")
        field.accessibilityIdentifier = "entry"
        pen.field = field
        return field
    }

    func updateUIView(_ field: UITextView, context: Context) {
        let hand = context.coordinator
        hand.entry = self
        field.isEditable = enabled
        // The size of the letters may have been changed in the settings of the phone.
        let size = UIFont.preferredFont(forTextStyle: .body).pointSize
        if hand.shown != words || hand.size != size {
            hand.size = size
            hand.put(words, field)
        }
        guard here != field.isFirstResponder else { return }
        // Not in the middle of drawing: the keyboard moves the whole page.
        Task { if hand.entry.here { field.becomeFirstResponder() } else { field.resignFirstResponder() } }
    }

    /// As tall as the words, up to a few lines; then it scrolls.
    func sizeThatFits(_ room: ProposedViewSize, uiView field: UITextView, context: Context) -> CGSize? {
        guard let width = room.width, width.isFinite, width > 0 else { return nil }
        let whole = field.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let most = UIFont.preferredFont(forTextStyle: .body).lineHeight * Self.lines + Self.inset.top + Self.inset.bottom
        if field.isScrollEnabled != (whole > most) { field.isScrollEnabled = whole > most }
        return CGSize(width: width, height: min(whole, most))
    }

    @MainActor
    final class Hand: NSObject, UITextViewDelegate {
        fileprivate var entry: Field
        /// What stands in the field.
        fileprivate var shown = Words(text: "", marks: [])
        fileprivate var size = 0.0

        fileprivate init(_ entry: Field) { self.entry = entry }

        fileprivate func put(_ words: Words, _ field: UITextView) {
            shown = words
            let text = NSMutableAttributedString(string: words.text, attributes: Self.style(0))
            for mark in words.marks {
                guard let place = words.place(mark) else { continue }
                text.setAttributes(Self.style(mark.looks), range: place)
            }
            let chosen = field.selectedRange
            let same = field.text == words.text
            field.attributedText = text
            field.selectedRange = same ? chosen : NSRange(location: text.length, length: 0)
            field.typingAttributes = Self.style(words.looks(typed: field.selectedRange))
        }

        /// How letters with these looks are drawn, and which ones they are.
        private static func style(_ looks: Int) -> [NSAttributedString.Key: Any] {
            let plain = UIFont.preferredFont(forTextStyle: .body)
            var traits: UIFontDescriptor.SymbolicTraits = []
            if looks & Look.bold.bit != 0 { traits.insert(.traitBold) }
            if looks & Look.italic.bit != 0 { traits.insert(.traitItalic) }
            let font = plain.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? plain
            var style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label, .looks: looks]
            if looks & Look.underline.bit != 0 { style[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if looks & Look.strike.bit != 0 { style[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            // Whoever writes the hidden words has to read them: here they only stand on another ground.
            if looks & Look.hidden.bit != 0 { style[.backgroundColor] = UIColor.systemGray.withAlphaComponent(0.4) }
            return style
        }

        private func read(_ field: UITextView) {
            var marks: [Mark] = []
            field.textStorage.enumerateAttribute(.looks, in: NSRange(location: 0, length: field.textStorage.length)) { looks, place, _ in
                if let looks = looks as? Int, looks != 0 { marks.append(Mark(place.location..<place.upperBound, looks)) }
            }
            shown = Words(text: field.text, marks: marks)
            entry.words = shown
            // The cursor has moved before the text was read, so its look was looked up in the old one.
            field.typingAttributes = Self.style(shown.looks(typed: field.selectedRange))
        }

        func textViewDidChange(_ field: UITextView) { read(field) }

        func textViewDidBeginEditing(_ field: UITextView) { if !entry.here { entry.here = true } }

        func textViewDidEndEditing(_ field: UITextView) { if entry.here { entry.here = false } }

        func textViewDidChangeSelection(_ field: UITextView) { field.typingAttributes = Self.style(shown.looks(typed: field.selectedRange)) }

        /// A word that the keyboard corrects keeps its look.
        func textView(_ field: UITextView, shouldChangeTextIn place: NSRange, replacementText text: String) -> Bool {
            field.typingAttributes = Self.style(shown.looks(typed: place))
            return true
        }

        func textView(_ field: UITextView, editMenuForTextIn place: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard place.length > 0 else { return nil }
            let has = shown.looks(typed: place)
            let looks = Look.allCases.map { look in
                UIAction(title: look.name, image: UIImage(systemName: look.sign), state: has & look.bit != 0 ? .on : .off) { [weak self, weak field] _ in
                    guard let self, let field else { return }
                    put(shown.switched(look, in: place), field)
                    entry.words = shown
                }
            }
            return UIMenu(children: [UIMenu(title: said("format"), image: UIImage(systemName: "bold.italic.underline"), children: looks)] + suggestedActions)
        }
    }
}

/// What is copied by the menu of the system or by the keys goes the same way as a letter: it stays on this phone, and not for long.
private final class Typing: UITextView {
    var take: (String) -> Void = { _ in }

    private var chosen: String? { selectedTextRange.flatMap(text(in:)).flatMap { $0.isEmpty ? nil : $0 } }

    override func copy(_ sender: Any?) { if let chosen { take(chosen) } }

    override func cut(_ sender: Any?) {
        guard isEditable, let chosen else { return }
        take(chosen)
        deleteBackward()
    }
}

/// Writes into the field from outside: what stands beside it puts its signs where the cursor was.
@MainActor
final class Pen {
    fileprivate weak var field: UITextView?

    func insert(_ text: String) { if field?.isEditable == true { field?.insertText(text) } }

    /// Takes away what is selected or the whole sign before the cursor.
    func erase() { if field?.isEditable == true { field?.deleteBackward() } }
}

private extension NSAttributedString.Key {
    static let looks = NSAttributedString.Key("looks")
}

private extension Look {
    var name: String {
        switch self {
        case .bold: said("bold")
        case .italic: said("italic")
        case .underline: said("underline")
        case .strike: said("strike")
        case .hidden: said("hidden_look")
        }
    }

    var sign: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .hidden: "eye.slash"
        }
    }
}

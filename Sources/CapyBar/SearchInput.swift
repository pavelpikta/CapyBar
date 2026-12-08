import AppKit
import CapyBarCore
import SwiftUI

/// The search field's link to the system's text input, so typing works in every
/// language: input methods compose (Japanese, Chinese, Korean, Vietnamese), dead keys
/// put accents on letters, ⌥ letters type (ą on a Polish keyboard), and holding a key
/// offers its accented letters.
///
/// The panel draws the field itself (`PanelView`), and its keys go through the key
/// monitor in `StatusItemController`; that monitor hands the keys that may type to
/// `handle`. This view sits invisibly behind the panel and is its first responder, so
/// input methods talk to it. The text it is given goes on to the navigator.
@MainActor
final class SearchInput: NSView, @preconcurrency NSTextInputClient {
    /// The committed query (`PanelNavigator.query`).
    var query: () -> String = { "" }
    /// Text typed after the query.
    var onInsert: (String) -> Void = { _ in }
    /// The whole query, rewritten by an input method.
    var onReplace: (String) -> Void = { _ in }
    /// What is being composed changed; empty when it is done or dropped.
    var onMark: (String) -> Void = { _ in }

    private var marked = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    /// The input method left the key alone and the key bindings named a command
    /// (an arrow, Return, Delete): the panel's own handling takes it.
    private var passedOn = false
    /// Off from `discard` until the next key: an input method that commits what it was
    /// composing late (as it lets go of the panel) must not bring it back into a search
    /// that was cleared or a panel that closed.
    private var isListening = false

    /// An input method is in the middle of something: every key goes to it first, so
    /// Return, Space and the arrows choose among its candidates.
    var isComposing: Bool { !marked.isEmpty }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    /// Gives `event` to the text input. True when it used the key: typed, composed or
    /// changed what is composed.
    func handle(_ event: NSEvent) -> Bool {
        if let window, window.firstResponder !== self { window.makeFirstResponder(self) }
        guard let inputContext else { return false }
        isListening = true
        passedOn = false
        return inputContext.handleEvent(event) && !passedOn
    }

    /// Drops what is being composed (the panel closed, the search was cleared).
    func discard() {
        isListening = false
        guard isComposing else { return }
        setMarked("", selection: NSRange(location: 0, length: 0))
        inputContext?.discardMarkedText()
    }

    override func doCommand(by selector: Selector) {
        passedOn = true
    }

    // MARK: NSTextInputClient
    //
    // The document the input method sees is the query followed by what is composed.

    func insertText(_ string: Any, replacementRange: NSRange) {
        guard isListening else { return }
        let text = Self.plain(string)
        // While composing, the range lies in what is composed, which the text replaces.
        let replaced = isComposing ? nil : replacingQuery(replacementRange, with: text)
        setMarked("", selection: NSRange(location: 0, length: 0))
        if let replaced {
            onReplace(replaced)
        } else if !text.isEmpty {
            onInsert(text)
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isListening else { return }
        if !isComposing, let replaced = replacingQuery(replacementRange, with: "") { onReplace(replaced) }
        setMarked(Self.plain(string), selection: selectedRange)
    }

    func unmarkText() {
        guard isListening else { return }
        let text = marked
        setMarked("", selection: NSRange(location: 0, length: 0))
        if !text.isEmpty { onInsert(text) }
    }

    func selectedRange() -> NSRange {
        let start = queryLength + (isComposing ? markedSelection.location : 0)
        return NSRange(location: start, length: isComposing ? markedSelection.length : 0)
    }

    func markedRange() -> NSRange {
        isComposing
            ? NSRange(location: queryLength, length: marked.utf16.count)
            : NSRange(location: NSNotFound, length: 0)
    }

    func hasMarkedText() -> Bool { isComposing }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        let document = (query() + marked) as NSString
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: document.length))
        guard clipped.length > 0 || range.length == 0 else { return nil }
        actualRange?.pointee = clipped
        return NSAttributedString(string: document.substring(with: clipped))
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    /// Where the characters sit in the search field at the top of the panel: candidate
    /// windows and the accent menu open next to them. The field is drawn by SwiftUI, so
    /// the place is worked out the way it lays the field out: the magnifier, a gap, then
    /// the text in the body font, never past the clear button.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let document = (query() + marked) as NSString
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: document.length))
        let characters =
            range.location <= document.length
            ? NSRange(location: range.location, length: clipped.length) : NSRange(location: document.length, length: 0)
        actualRange?.pointee = characters
        guard let window else { return .zero }
        let font = NSFont.preferredFont(forTextStyle: .body)
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        let inset = PanelMetrics.padding
        let magnifier =
            NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(textStyle: .body))?.size.width ?? 16
        let textStart = inset + magnifier + Self.fieldSpacing
        let textEnd = bounds.width - inset - PanelMetrics.gearWidth - Self.fieldSpacing
        let x = min(textStart + width(document.substring(to: characters.location)), textEnd)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let rect = NSRect(
            x: x, y: inset, width: min(width(document.substring(with: characters)), textEnd - x), height: lineHeight)
        return window.convertToScreen(convert(rect, to: nil))
    }

    /// The panel floats with the menu bar, above ordinary windows: input methods put their
    /// candidates and the accent menu above it, not behind it.
    func windowLevel() -> Int { window?.level.rawValue ?? NSWindow.Level.normal.rawValue }

    /// The gap between the magnifier, the text and the clear button (`SearchField`).
    static let fieldSpacing: CGFloat = 8

    func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    // MARK: -

    private var queryLength: Int { query().utf16.count }

    /// The query with `range` of it replaced; nil when `range` is not in the query.
    private func replacingQuery(_ range: NSRange, with text: String) -> String? {
        let current = query() as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= current.length else { return nil }
        return current.replacingCharacters(in: range, with: text)
    }

    /// `selection` is kept inside `text`: an input method may send none (NSNotFound).
    private func setMarked(_ text: String, selection: NSRange) {
        let length = text.utf16.count
        let start = selection.location == NSNotFound ? length : min(max(0, selection.location), length)
        markedSelection = NSRange(location: start, length: min(max(0, selection.length), length - start))
        guard text != marked else { return }
        marked = text
        onMark(text)
    }

    private static func plain(_ string: Any) -> String {
        (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }
}

/// Puts `SearchInput` behind the panel, filling it.
struct SearchInputHost: NSViewRepresentable {
    let input: SearchInput

    func makeNSView(context: Context) -> SearchInput { input }
    func updateNSView(_ nsView: SearchInput, context: Context) {}
}

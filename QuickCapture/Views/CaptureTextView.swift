import SwiftUI
import UIKit

/// The editable text-space. Wraps `UITextView` so the app can scroll to the
/// newest capture after each append, which SwiftUI's `TextEditor` can't do,
/// and so snapped quotes can look different from your own notes.
///
/// The page is stored as Markdown, but reads without it: quote markers (`> `) and
/// highlight markers (`==`) are hidden, except on the line you're editing. With the
/// keyboard down, all of them are hidden. Quotes are indented, with a bar beside them.
/// Editing keeps the Markdown right for you (`PageEditing`): Return and Backspace
/// write and remove quote markers, the cursor steps over markers, and Copy leaves them out.
struct CaptureTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isEditing: Bool
    /// Changes whenever a capture is appended; each change scrolls to the end.
    var scrollToEndTrigger: Int

    func makeUIView(context: Context) -> UITextView {
        let textView = PageTextView.make()
        textView.delegate = context.coordinator
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 16, bottom: 16, right: 16)
        textView.textContainer.lineFragmentPadding = 0
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.text = text
        context.coordinator.restyle(textView)
        context.coordinator.lastScrollTrigger = scrollToEndTrigger
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self

        if textView.text != text {
            textView.text = text
            context.coordinator.restyle(textView)
        }

        // Change focus after this SwiftUI update finishes. Dismissing the
        // keyboard mid-update leaves the capture bar stranded where the
        // keyboard was, because the layout misses the keyboard hiding.
        if isEditing, !textView.isFirstResponder {
            DispatchQueue.main.async { textView.becomeFirstResponder() }
        } else if !isEditing, textView.isFirstResponder {
            DispatchQueue.main.async { textView.resignFirstResponder() }
        }

        if context.coordinator.lastScrollTrigger != scrollToEndTrigger {
            context.coordinator.lastScrollTrigger = scrollToEndTrigger
            // Wait a run-loop turn so layout reflects the new text (and any
            // capture sheet has started dismissing).
            DispatchQueue.main.async {
                textView.layoutIfNeeded()
                textView.scrollRangeToVisible(NSRange(location: (textView.text as NSString).length, length: 0))
            }
        }
    }

    /// Quotes (lines starting with `>`) are in italics and a softer colour, indented
    /// with a bar beside them; everything else is plain. Highlights are yellow, and
    /// markers faded where they show. Only attributes change, so the cursor stays put.
    /// Which markers are hidden is set separately, in `reveal`, since that changes
    /// with the selection and mustn't touch the text storage.
    static func style(_ textView: UITextView) {
        let body = UIFont.preferredFont(forTextStyle: .body)
        let plain: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: UIColor.label]
        let storage = textView.textStorage
        storage.beginEditing()
        storage.setAttributes(plain, range: NSRange(location: 0, length: storage.length))
        let string = storage.string as NSString
        for line in NoteFormat.lineRanges(in: storage.string) {
            if line.isQuote {
                storage.addAttributes([.font: body.withTraits(.traitItalic),
                                       .foregroundColor: UIColor.secondaryLabel], range: line.range)
                // With its line break, so a quote's paragraphs share one bar.
                let withBreak = NSMaxRange(line.range) < storage.length
                    ? NSRange(location: line.range.location, length: line.range.length + 1) : line.range
                storage.addAttributes([.paragraphStyle: quoteStyle, PageLayoutManager.quoteBar: true],
                                      range: withBreak)
                storage.addAttribute(.foregroundColor, value: UIColor.tertiaryLabel,
                                     range: NSRange(location: line.range.location, length: line.markerLength))
            }
            for span in Highlights.parse(string.substring(with: line.range)).written {
                let offset = line.range.location
                storage.addAttributes([.backgroundColor: highlightColor, .foregroundColor: UIColor.label],
                                      range: NSRange(location: offset + span.text.location, length: span.text.length))
                for marker in [span.open, span.close] {
                    storage.addAttribute(.foregroundColor, value: UIColor.quaternaryLabel,
                                         range: NSRange(location: offset + marker.location, length: marker.length))
                }
            }
        }
        storage.endEditing()
        textView.typingAttributes = plain
    }

    static let quoteIndent: CGFloat = 14

    static let quoteStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = quoteIndent
        style.headIndent = quoteIndent
        return style
    }()

    static let highlightColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 0.4)
            : UIColor(red: 1, green: 0.894, blue: 0.361, alpha: 1)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CaptureTextView
        var lastScrollTrigger = 0
        /// Where the cursor was, to tell which way it's moving.
        private var lastSelection = NSRange(location: 0, length: 0)
        /// Set while the page makes an edit of its own, so it isn't edited again.
        private var applying = false
        init(parent: CaptureTextView) { self.parent = parent }

        /// Styles the text, then hides the markers.
        func restyle(_ textView: UITextView, editing: Bool? = nil) {
            CaptureTextView.style(textView)
            reveal(textView, editing: editing)
        }

        /// Hides every marker except on the lines the selection touches; with the
        /// keyboard down, hides them all.
        func reveal(_ textView: UITextView, editing: Bool? = nil) {
            let editing = editing ?? textView.isFirstResponder
            (textView.layoutManager as? PageLayoutManager)?.hide(
                NoteFormat.hiddenRanges(in: textView.text, revealing: editing ? textView.selectedRange : nil))
        }

        func textViewDidChange(_ textView: UITextView) {
            restyle(textView)
            parent.text = textView.text
        }

        /// Keys that would break the Markdown make the edit it needs instead.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText text: String) -> Bool {
            guard !applying, textView.markedTextRange == nil,
                  let change = PageEditing.change(textView.text, replacing: range, with: text) else { return true }
            applying = true
            defer { applying = false }
            if let start = textView.position(from: textView.beginningOfDocument, offset: change.range.location),
               let end = textView.position(from: start, offset: change.range.length),
               let target = textView.textRange(from: start, to: end) {
                // As a text input edit, so it can be undone.
                textView.replace(target, withText: change.text)
            }
            textView.selectedRange = NSRange(location: change.cursor, length: 0)
            restyle(textView, editing: true)
            parent.text = textView.text
            textView.scrollRangeToVisible(textView.selectedRange)
            return false
        }

        /// The cursor steps over markers rather than landing inside one. Moving to
        /// another line shows its markers and hides the last one's.
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.isFirstResponder else { return }
            let selection = textView.selectedRange
            if !applying, textView.markedTextRange == nil,
               let snapped = PageEditing.snap(textView.text, cursor: selection, from: lastSelection) {
                lastSelection = snapped
                textView.selectedRange = snapped  // Calls back here to reveal.
                return
            }
            lastSelection = selection
            reveal(textView, editing: true)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            reveal(textView, editing: true)
            if !parent.isEditing { parent.isEditing = true }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            reveal(textView, editing: false)
            if parent.isEditing { parent.isEditing = false }
        }

        /// Select text to highlight it (and add a note); with the cursor or selection
        /// on a highlight, add a note to it or remove it.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let text = textView.text ?? ""
            var actions: [UIMenuElement] = []
            if Highlights.isHighlighted(text, selection: range) {
                actions = [
                    UIAction(title: "Add Note", image: UIImage(systemName: "note.text.badge.plus")) { [weak self] _ in
                        self?.apply(Highlights.addNote(text, at: NSMaxRange(range)), to: textView)
                    },
                    UIAction(title: "Remove Highlight", image: UIImage(systemName: "highlighter"),
                             attributes: .destructive) { [weak self] _ in
                        if let edit = Highlights.removeHighlights(text, selection: range) { self?.apply(edit, to: textView) }
                    },
                ]
            } else if range.length > 0, let edit = Highlights.highlight(text, selection: range) {
                actions = [
                    UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in
                        self?.apply(edit, to: textView)
                    },
                    UIAction(title: "Highlight & Note", image: UIImage(systemName: "note.text.badge.plus")) { [weak self] _ in
                        self?.apply(Highlights.addNote(edit.text, at: edit.cursor), to: textView)
                    },
                ]
            }
            guard !actions.isEmpty else { return nil }
            return UIMenu(children: [UIMenu(options: .displayInline, children: actions)] + suggestedActions)
        }

        private func apply(_ edit: Highlights.Edit, to textView: UITextView) {
            // As a text input edit, so it can be undone (shake, or three-finger swipe).
            if let all = textView.textRange(from: textView.beginningOfDocument, to: textView.endOfDocument) {
                textView.replace(all, withText: edit.text)
            }
            textView.selectedRange = NSRange(location: edit.cursor, length: 0)
            restyle(textView)
            parent.text = textView.text
            if !textView.isFirstResponder { textView.becomeFirstResponder() }
            textView.scrollRangeToVisible(textView.selectedRange)
        }
    }
}

/// The page's text view. Copy and Cut give the text as it reads, without markers.
final class PageTextView: UITextView {
    /// Kept here because the TextKit 1 stack doesn't keep its own storage alive.
    private var storage: NSTextStorage?

    /// A text view on TextKit 1 from the start, so the page's layout manager can hide
    /// markers and draw the quote bars (and iOS never switches it mid-session).
    static func make() -> PageTextView {
        let storage = NSTextStorage()
        let layoutManager = PageLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        let textView = PageTextView(frame: .zero, textContainer: container)
        textView.storage = storage
        return textView
    }

    override func copy(_ sender: Any?) {
        let (text, range) = (self.text ?? "", selectedRange)
        super.copy(sender)
        UIPasteboard.general.string = PageEditing.clean(text, in: range)
    }

    override func cut(_ sender: Any?) {
        let (text, range) = (self.text ?? "", selectedRange)
        super.cut(sender)
        UIPasteboard.general.string = PageEditing.clean(text, in: range)
    }
}

/// Lays out the page: hides Markdown markers by giving them null glyphs, which take
/// no space, and draws a bar beside quotes.
final class PageLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    /// The characters (UTF-16 positions) laid out as nothing.
    private(set) var hidden = IndexSet()
    static let quoteBar = NSAttributedString.Key("QuickCaptureQuoteBar")
    static let barColor = UIColor.tertiaryLabel

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    /// Hides these ranges instead of the last ones, invalidating only the glyphs that
    /// change (and the layout after them), never the text storage.
    func hide(_ ranges: [NSRange]) {
        var next = IndexSet()
        for range in ranges { next.insert(integersIn: range.location..<NSMaxRange(range)) }
        let changed = next.symmetricDifference(hidden)
        hidden = next
        guard let storage = textStorage, let first = changed.first, first < storage.length else { return }
        let glyphs = NSRange(location: first, length: min(changed.last! + 1, storage.length) - first)
        invalidateGlyphs(forCharacterRange: glyphs, changeInLength: 0, actualCharacterRange: nil)
        // Lines can rewrap, moving everything after them.
        let rest = NSRange(location: first, length: storage.length - first)
        invalidateLayout(forCharacterRange: rest, actualCharacterRange: nil)
        invalidateDisplay(forCharacterRange: rest)
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: UIFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard !hidden.isEmpty else { return 0 }
        var changed: [NSLayoutManager.GlyphProperty]?
        for i in 0..<glyphRange.length {
            guard hidden.contains(characterIndexes[i]) else { continue }
            if changed == nil { changed = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length)) }
            changed?[i] = .null
        }
        guard let changed else { return 0 }  // Nothing hidden: lay out as usual.
        changed.withUnsafeBufferPointer { buffer in
            setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: characterIndexes,
                      font: font, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        PDFExporter.drawNoteBars(in: glyphsToShow, layoutManager: self, storage: storage, origin: origin,
                                 attribute: Self.quoteBar, color: Self.barColor)
    }
}

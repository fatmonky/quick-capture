import UIKit
import Testing
@testable import QuickCapture

struct NoteFormatTests {
    @Test func passageBecomesQuoteWithNoteUnderIt() {
        #expect(NoteFormat.snap(passage: "First line\nsecond line", note: " My thought ") ==
                "> First line\n>\n> second line\n\nMy thought")
    }

    @Test func paragraphsStayInOneQuote() {
        #expect(NoteFormat.quote("One.\n\n\nTwo.\n\n") == "> One.\n>\n> Two.")
    }

    @Test func noNoteMeansJustTheQuote() {
        #expect(NoteFormat.snap(passage: "Text", note: "  ") == "> Text")
    }

    @Test func findsQuoteLinesAndTheirMarkers() {
        let ranges = NoteFormat.lineRanges(in: "> Quoted\n>\nMy note")
        #expect(ranges.map(\.isQuote) == [true, true, false])
        #expect(ranges.map(\.markerLength) == [2, 1, 0])
        #expect(ranges[2].range == NSRange(location: 11, length: 7))
    }

    // MARK: Hidden markers

    private func hidden(_ text: String, revealing: NSRange? = nil) -> [String] {
        NoteFormat.hiddenRanges(in: text, revealing: revealing).map { (text as NSString).substring(with: $0) }
    }

    @Test func hidesQuoteMarkersAndBareQuoteLines() {
        let text = "> One\n>\n> Two"
        #expect(NoteFormat.hiddenRanges(in: text, revealing: nil) ==
                [NSRange(location: 0, length: 2), NSRange(location: 6, length: 1), NSRange(location: 8, length: 2)])
    }

    @Test func hidesHighlightMarkersInsideQuotesAndNotes() {
        let text = "> a ==b== c\n\nMy ==note=="
        #expect(NoteFormat.hiddenRanges(in: text, revealing: nil) == [
            NSRange(location: 0, length: 2), NSRange(location: 4, length: 2), NSRange(location: 7, length: 2),
            NSRange(location: 16, length: 2), NSRange(location: 22, length: 2),
        ])
    }

    @Test func plainTextAndLoneEqualsHideNothing() {
        #expect(hidden("My own words\n\n2 == 2").isEmpty)
        #expect(hidden("a ==b").isEmpty)
    }

    @Test func theCursorsLineShowsItsMarkers() {
        let text = "> One ==x==\n>\n> Two"
        // Cursor in "One": its line shows everything; the others stay hidden.
        #expect(NoteFormat.hiddenRanges(in: text, revealing: NSRange(location: 4, length: 0)) ==
                [NSRange(location: 12, length: 1), NSRange(location: 14, length: 2)])
        // At the very end of the first line, still only that line.
        #expect(NoteFormat.hiddenRanges(in: text, revealing: NSRange(location: 11, length: 0)).count == 2)
        // At the start of the last line, only that line shows.
        #expect(NoteFormat.hiddenRanges(in: text, revealing: NSRange(location: 14, length: 0)).count == 4)
    }

    @Test func aSelectionShowsEveryLineItTouches() {
        let text = "> One\n>\n> Two\n\nNote"
        #expect(NoteFormat.hiddenRanges(in: text, revealing: NSRange(location: 2, length: 10)).isEmpty)
    }

    @Test func positionsCountEmojiInUTF16() {
        let text = "> 📚 ==🙂 ok== end"
        let ranges = NoteFormat.hiddenRanges(in: text, revealing: nil)
        #expect(ranges == [NSRange(location: 0, length: 2), NSRange(location: 5, length: 2),
                           NSRange(location: 12, length: 2)])
        #expect(hidden(text) == ["> ", "==", "=="])
    }

    @Test func unquotedDropsTheMarker() {
        #expect(NoteFormat.unquoted("> Text") == "Text")
        #expect(NoteFormat.unquoted(">") == "")
        #expect(NoteFormat.unquoted("Plain") == "Plain")
    }
}

struct MarkdownFormatterTests {
    private let date = Date(timeIntervalSince1970: 1_795_000_000) // 2026-11-18 11:06:40 UTC
    private let singapore = TimeZone(identifier: "Asia/Singapore")!

    @Test func noteHasArticleSaverFrontMatterThenThePage() {
        let note = MarkdownFormatter.note(page: "> A passage\n\nMy note\n", title: "The \"Two\" Towers",
                                          at: date, in: singapore)
        #expect(note.text == """
            ---
            source: quick-capture
            captured_at: 2026-11-18T19:06:40+08:00
            status: fleeting
            title: "The \\"Two\\" Towers"
            tags:
              - "reading"
            ---

            # The "Two" Towers

            > A passage

            My note

            """)
        #expect(note.fileName == "2026-11-18-190640-the-two-towers.md")
    }

    @Test func blankTitleFallsBackToReadingNotes() {
        let note = MarkdownFormatter.note(page: "Text", title: "  ", at: date, in: singapore)
        #expect(note.text.contains("title: \"Reading notes\""))
        #expect(note.fileName == "2026-11-18-190640-reading-notes.md")
    }
}

struct RichTextFormatterTests {
    @Test func quotesLoseTheirMarkersAndAreItalic() {
        let note = RichTextFormatter.note(page: "> A passage\n\nMy note", title: "Book")
        #expect(note.string == "Book\nA passage\n\nMy note")

        let quoteFont = note.attribute(.font, at: (note.string as NSString).range(of: "A passage").location,
                                       effectiveRange: nil) as? UIFont
        let noteFont = note.attribute(.font, at: (note.string as NSString).range(of: "My note").location,
                                      effectiveRange: nil) as? UIFont
        #expect(quoteFont?.fontDescriptor.symbolicTraits.contains(.traitItalic) == true)
        #expect(noteFont?.fontDescriptor.symbolicTraits.contains(.traitItalic) == false)
    }
}

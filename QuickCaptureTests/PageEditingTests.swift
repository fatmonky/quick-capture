import Foundation
import Testing
@testable import QuickCapture

/// Typing on the page, written with `|` for the cursor (or `[…]` for a selection):
/// what the page holds afterwards, cursor included. Keys the page leaves to the
/// text view are typed as UIKit would type them.
private func type(_ key: String, on page: String) -> String {
    var text = page
    var range: NSRange
    if let open = text.range(of: "["), let close = text.range(of: "]") {
        let start = text.utf16.distance(from: text.startIndex, to: open.lowerBound)
        let end = text.utf16.distance(from: text.startIndex, to: close.lowerBound) - 1
        text.removeSubrange(close)
        text.removeSubrange(open)
        range = NSRange(location: start, length: end - start)
    } else {
        let bar = text.range(of: "|")!
        range = NSRange(location: text.utf16.distance(from: text.startIndex, to: bar.lowerBound), length: 0)
        text.removeSubrange(bar)
    }
    let backspace = key == "⌫"
    if backspace, range.length == 0 {
        // As UIKit sends Backspace: the character before the cursor.
        range = (text as NSString).rangeOfComposedCharacterSequence(at: range.location - 1)
    }
    let replacement = backspace ? "" : key
    let change = PageEditing.change(text, replacing: range, with: replacement)
        ?? PageEditing.Change(range: range, text: replacement, cursor: range.location + (replacement as NSString).length)
    let result = (text as NSString).replacingCharacters(in: change.range, with: change.text) as NSString
    return result.replacingCharacters(in: NSRange(location: change.cursor, length: 0), with: "|")
}

struct PageEditingTests {
    // MARK: Return

    @Test func returnInAQuoteStartsItsNextParagraph() {
        #expect(type("\n", on: "> One two|") == "> One two\n>\n> |")
        #expect(type("\n", on: "> One |two") == "> One \n>\n> |two")
        #expect(type("\n", on: "> One [two] three") == "> One \n>\n> | three")
    }

    @Test func returnOnAnEmptyQuoteLineEndsTheQuote() {
        #expect(type("\n", on: "> One\n>\n> |") == "> One\n\n|")
        // In the middle of a quote: an empty line for a note, apart from the quote on either side.
        #expect(type("\n", on: "> One\n>\n> |\n>\n> Two") == "> One\n\n|\n\n> Two")
        // On the gap between two paragraphs.
        #expect(type("\n", on: "> One\n>|\n> Two") == "> One\n\n|\n\n> Two")
    }

    @Test func returnOutsideQuotesIsUsual() {
        #expect(type("\n", on: "My note|") == "My note\n|")
        #expect(PageEditing.change("> One", replacing: NSRange(location: 1, length: 0), with: "\n") == nil)
    }

    // MARK: Backspace

    @Test func backspaceAtTheStartOfAQuoteMakesItYourOwnText() {
        #expect(type("⌫", on: "Note\n\n> |One") == "Note\n\n|One")
        // The rest of the quote stays a quote, apart from it.
        #expect(type("⌫", on: "> |One\n>\n> Two") == "|One\n\n> Two")
        #expect(type("⌫", on: "> |One\n> Two") == "|One\n\n> Two")
    }

    @Test func backspaceJoinsAQuotesParagraphs() {
        #expect(type("⌫", on: "> One\n>\n> |Two") == "> One|Two")
        #expect(type("⌫", on: "> One\n> |Two") == "> One|Two")
        // An empty paragraph just started goes again.
        #expect(type("⌫", on: "> One\n>\n> |") == "> One|")
        // On the gap between them, it removes the gap.
        #expect(type("⌫", on: "> One\n>|\n> Two") == "> One|\n> Two")
    }

    @Test func returnThenBackspaceGivesBackTheParagraph() {
        let split = type("\n", on: "> One |two")
        #expect(type("⌫", on: split) == "> One |two")
    }

    // MARK: Typing on the gap

    @Test func typingOnTheGapStartsANewParagraph() {
        #expect(type("x", on: "> One\n>|\n> Two") == "> One\n>\n> x|\n>\n> Two")
        #expect(type("x", on: "> One\n> |") == "> One\n> x|")
    }

    // MARK: Highlights

    @Test func deletingAHighlightsTextDeletesItsMarkers() {
        #expect(type("⌫", on: "a ==b|== c") == "a | c")
        #expect(type("⌫", on: "a [==bc==] d") == "a | d")
        #expect(type("⌫", on: "a ==[bc]== d") == "a | d")
        #expect(type("⌫", on: "> ==b|==") == "> |")
    }

    @Test func backspaceStepsOverHiddenMarkers() {
        #expect(type("⌫", on: "a ==bc==|") == "a ==b|==")
        #expect(type("⌫", on: "a ==|bc==") == "a|==bc==")  // The space before it.
        #expect(type("⌫", on: "==|bc==") == "|==bc==")
    }

    @Test func aSelectionAcrossAMarkerKeepsTheRestOfTheHighlight() {
        #expect(type("⌫", on: "a ==b[c== d]e") == "a ==b|==e")
        #expect(type("x", on: "a[b ==c]d==") == "ax|==d==")
    }

    @Test func editsInsideAHighlightAreUsual() {
        #expect(PageEditing.change("a ==bcd==", replacing: NSRange(location: 5, length: 1), with: "") == nil)
        #expect(PageEditing.change("a ==bcd==", replacing: NSRange(location: 5, length: 0), with: "x") == nil)
        #expect(type("⌫", on: "a ==b😀|c==") == "a ==b|c==")
    }

    // MARK: Cursor

    @Test func theCursorStepsOverQuoteMarkers() {
        let text = "Note\n> One"
        let at = { (position: Int) in NSRange(location: position, length: 0) }
        // Landing on the marker (a tap, or Down): to the start of the text.
        #expect(PageEditing.snap(text, cursor: at(5), from: at(0)) == at(7))
        #expect(PageEditing.snap(text, cursor: at(6), from: at(0)) == at(7))
        // Left from the start of the text: on to the line above.
        #expect(PageEditing.snap(text, cursor: at(6), from: at(7)) == at(4))
        // Right from the end of the line above: to the start of the text.
        #expect(PageEditing.snap(text, cursor: at(5), from: at(4)) == at(7))
        #expect(PageEditing.snap(text, cursor: at(7), from: at(0)) == nil)
        #expect(PageEditing.snap(text, cursor: NSRange(location: 5, length: 3), from: at(0)) == nil)
    }

    @Test func theCursorStepsOverMarkersAtALinesEnd() {
        let text = "a ==b==\n> c"
        let at = { (position: Int) in NSRange(location: position, length: 0) }
        // Right from b, before the hidden `==`: on to the start of the quote's text.
        #expect(PageEditing.snap(text, cursor: at(6), from: at(5)) == at(10))
    }

    @Test func theCursorStepsOverHighlightMarkers() {
        let text = "a ==b== c\nd"
        let at = { (position: Int) in NSRange(location: position, length: 0) }
        // Each arrow press moves past a letter, never just past markers.
        #expect(PageEditing.snap(text, cursor: at(3), from: at(2)) == at(5))  // a |b → a b|
        #expect(PageEditing.snap(text, cursor: at(3), from: at(4)) == at(1))  // a |b → a| b
        #expect(PageEditing.snap(text, cursor: at(6), from: at(5)) == at(8))  // b| c → b |c
        #expect(PageEditing.snap(text, cursor: at(6), from: at(7)) == at(4))  // b| c → |b c
        // A tap inside the markers: after them.
        #expect(PageEditing.snap(text, cursor: at(3), from: at(10)) == at(4))
        #expect(PageEditing.snap(text, cursor: at(4), from: at(0)) == nil)
        #expect(PageEditing.snap(text, cursor: at(2), from: at(0)) == nil)
    }

    // MARK: Copy

    @Test func copyGivesTheTextAsItReads() {
        let text = "> One ==two==\n>\n> Three\n\nMy ==note=="
        #expect(PageEditing.clean(text, in: NSRange(location: 0, length: (text as NSString).length))
                == "One two\n\nThree\n\nMy note")
        // Part of a line, starting inside a highlight.
        #expect(PageEditing.clean(text, in: NSRange(location: 9, length: 6)) == "wo\n")
    }
}

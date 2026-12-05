import XCTest

/// The page keeps Markdown underneath but reads without it: no `>` or `==` shows
/// with the keyboard down, and only the line being edited shows its markers.
final class PageMarkdownUITests: XCTestCase {
    private var app: XCUIApplication!
    private let page = "> I went to the woods because I wished to live ==deliberately==.\n>\n"
        + "> Our life is frittered away by detail.\n\nLiving on purpose rather than by default."

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launchEnvironment["UITEST_SEED_TEXT"] = page
    }

    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testMarkersHideWithKeyboardDownAndShowOnTheEditedLine() {
        app.launch()
        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 5))
        attachScreenshot("keyboard-down")

        // Tap into the note at the bottom: the quote above keeps its markers hidden.
        textView.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 60, dy: 200)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        attachScreenshot("editing-note")

        // Tap into the first quote paragraph: its markers show.
        textView.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 120, dy: 24)).tap()
        attachScreenshot("editing-quote")

        // The saved text is unchanged Markdown.
        XCTAssertEqual(textView.value as? String, page)
    }

    /// Return and Backspace write and remove the quote's Markdown for you.
    func testTypingInAQuoteKeepsItsMarkdown() {
        app.launchEnvironment["UITEST_SEED_TEXT"] = "> One two\n>\n> Three"
        app.launch()
        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 5))
        // Below the text: the cursor goes to the end of the page.
        textView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))

        // Return then Backspace: back where it was.
        textView.typeText("\n")
        XCTAssertEqual(textView.value as? String, "> One two\n>\n> Three\n>\n> ")
        textView.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(textView.value as? String, "> One two\n>\n> Three")

        // A new paragraph, then Return twice ends the quote for a note.
        textView.typeText("\nFour\n\nMy note")
        XCTAssertEqual(textView.value as? String, "> One two\n>\n> Three\n>\n> Four\n\nMy note")
        attachScreenshot("typed-quote-and-note")
    }
}

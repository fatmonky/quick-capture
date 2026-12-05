import SwiftUI
import Testing
import UIKit
@testable import QuickCapture

/// The page's text view, driven as the keyboard drives it.
@MainActor
struct CaptureTextViewTests {
    private final class Page {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let textView: PageTextView
        let coordinator: CaptureTextView.Coordinator

        init(_ text: String) {
            textView = PageTextView.make()
            textView.frame = window.bounds
            coordinator = CaptureTextView.Coordinator(parent: CaptureTextView(
                text: .constant(""), isEditing: .constant(true), scrollToEndTrigger: 0))
            textView.delegate = coordinator
            textView.text = text
            window.addSubview(textView)
            window.makeKeyAndVisible()
            textView.becomeFirstResponder()
            textView.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }

        /// Types `key` as the keyboard would: the page's own edit if it has one.
        func type(_ key: String) {
            let range = textView.selectedRange
            if coordinator.textView(textView, shouldChangeTextIn: range, replacementText: key) {
                textView.insertText(key)
            }
        }
    }

    @Test func thePagesOwnEditsCanBeUndone() throws {
        let page = Page("> One two")
        page.type("\n")
        #expect(page.textView.text == "> One two\n>\n> ")
        let undo = try #require(page.textView.undoManager)
        RunLoop.main.run(until: .now.addingTimeInterval(0.1))  // Closes the undo group.
        #expect(undo.canUndo)
        undo.undo()
        #expect(page.textView.text == "> One two")
    }

    @Test func copyLeavesTheMarkersOut() {
        let page = Page("> One ==two==\n>\n> Three")
        page.textView.selectedRange = NSRange(location: 0, length: (page.textView.text as NSString).length)
        page.textView.copy(nil)
        #expect(UIPasteboard.general.string == "One two\n\nThree")
        #expect(page.textView.text == "> One ==two==\n>\n> Three")
    }

    @Test func theEditedLineShowsItsMarkersAndTheKeyboardDownHidesThemAll() throws {
        let page = Page("> One ==two==\n\nNote")
        let layout = try #require(page.textView.layoutManager as? PageLayoutManager)
        // The cursor in the quote: its markers show.
        page.textView.selectedRange = NSRange(location: 4, length: 0)
        page.coordinator.restyle(page.textView, editing: true)
        #expect(layout.hidden.isEmpty)
        page.coordinator.reveal(page.textView, editing: false)
        #expect(Array(layout.hidden) == [0, 1, 6, 7, 11, 12])
    }
}

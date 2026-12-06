import Foundation

/// Editing the page as it reads, not as it's written: keys that would break the
/// Markdown underneath (Return in a quote, Backspace into a marker, deleting a
/// highlight's text) make the edit the Markdown needs instead. Positions are in
/// UTF-16, as UIKit counts them.
enum PageEditing {
    /// Replace `range` with `text`, then put the cursor at `cursor`.
    struct Change: Equatable {
        var range: NSRange
        var text: String
        var cursor: Int
    }

    /// The change to make when `replacement` is typed over `range`, or nil to let
    /// the text view make it as usual.
    static func change(_ text: String, replacing range: NSRange, with replacement: String) -> Change? {
        let page = Page(text)
        guard let index = page.line(at: range.location), NSMaxRange(range) <= page.lines[index].end else {
            return nil  // Edits across lines keep their usual behaviour.
        }
        if replacement == "\n" { return returnKey(page, index, range) }
        if replacement.isEmpty, range.length == 1, let change = backspaceIntoMarker(page, index, range) {
            return change
        }
        if !replacement.contains("\n") {
            return typingOnQuoteGap(page, index, range, replacement)
                ?? editAroundHighlights(page, index, range, replacement)
        }
        return nil
    }

    /// Where the cursor goes instead, so hidden markers are stepped over: nil if it
    /// can stay. A run of hidden markers takes no space, so the positions on either
    /// side of it look the same; an arrow press moves on past the next character, so
    /// it always moves. Elsewhere, the cursor never rests inside a run or before a
    /// quote's marker, where typing would break the Markdown.
    static func snap(_ text: String, cursor: NSRange, from previous: NSRange) -> NSRange? {
        guard cursor.length == 0 else { return nil }
        let runs = hiddenRuns(in: text)
        var position = cursor.location, from = previous
        // Stepping past one run can land before another (the next line's quote marker).
        for _ in 0..<4 {
            guard let next = step(text as NSString, runs, position, from: from) else { break }
            from = NSRange(location: next, length: 0)
            position = next
        }
        return position == cursor.location ? nil : NSRange(location: position, length: 0)
    }

    private static func step(_ string: NSString, _ runs: [Range<Int>], _ position: Int, from previous: NSRange) -> Int? {
        guard let run = runs.first(where: { $0.contains(position) || $0.upperBound == position })
        else { return nil }
        let from = previous.length == 0 ? previous.location : nil
        var target = position
        if from == run.lowerBound, position > run.lowerBound {
            // Right, from just before the run: on past it and the next character.
            target = run.upperBound < string.length
                ? NSMaxRange(string.rangeOfComposedCharacterSequence(at: run.upperBound)) : run.upperBound
        } else if from == run.upperBound, position < run.upperBound {
            // Left, from just after the run: on past it and the character before.
            target = run.lowerBound > 0
                ? string.rangeOfComposedCharacterSequence(at: run.lowerBound - 1).location : run.upperBound
        } else if position > run.lowerBound, position < run.upperBound {
            target = run.upperBound
        } else if position == run.lowerBound, isLineStart(run.lowerBound, in: string) {
            target = run.upperBound  // Before a quote's marker.
        }
        return target == position ? nil : target
    }

    /// The hidden markers, with markers that touch joined into one run.
    private static func hiddenRuns(in text: String) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for range in NoteFormat.hiddenRanges(in: text) where range.length > 0 {
            if let last = runs.last, range.location <= last.upperBound {
                runs[runs.count - 1] = last.lowerBound..<max(last.upperBound, NSMaxRange(range))
            } else {
                runs.append(range.location..<NSMaxRange(range))
            }
        }
        return runs
    }

    private static func isLineStart(_ position: Int, in string: NSString) -> Bool {
        position == 0 || string.character(at: position - 1) == 10
    }

    /// The text in `range` as it reads on the page: without quote or highlight markers.
    static func clean(_ text: String, in range: NSRange) -> String {
        var hidden = IndexSet()
        for marker in NoteFormat.hiddenRanges(in: text) {
            hidden.insert(integersIn: marker.location..<NSMaxRange(marker))
        }
        let units = Array(text.utf16)
        let upper = min(NSMaxRange(range), units.count)
        let kept = (range.location..<max(range.location, upper)).filter { !hidden.contains($0) }.map { units[$0] }
        return String(decoding: kept, as: UTF16.self)
    }

    // MARK: - Return

    /// Return inside a quote starts its next paragraph (writing the `>` line between
    /// and `> ` for you). Return on an empty quote line ends the quote, leaving an
    /// empty line for a note, with blank lines keeping it apart from the quote.
    private static func returnKey(_ page: Page, _ index: Int, _ range: NSRange) -> Change? {
        let line = page.lines[index]
        guard line.info.isQuote, range.location >= line.contentStart else { return nil }
        let before = page.string.substring(with: NSRange(location: line.contentStart,
                                                         length: range.location - line.contentStart))
        let after = page.string.substring(with: NSRange(location: NSMaxRange(range),
                                                        length: line.end - NSMaxRange(range)))
        if !(before + after).trimmingCharacters(in: .whitespaces).isEmpty {
            return Change(range: range, text: "\n>\n> ", cursor: range.location + 5)
        }

        let previous = page.lines[safe: index - 1], next = page.lines[safe: index + 1]
        let start = previous?.isGap == true ? previous!.start : line.start
        let end = next?.isGap == true ? next!.end : line.end
        let blankBefore = previous?.info.isQuote == true, blankAfter = next?.info.isQuote == true
        let lines = (blankBefore ? [""] : []) + [""] + (blankAfter ? [""] : [])
        return Change(range: NSRange(location: start, length: end - start), text: lines.joined(separator: "\n"),
                      cursor: start + (blankBefore ? 1 : 0))
    }

    // MARK: - Backspace

    /// Backspace at the start of a quote paragraph joins it to the paragraph above,
    /// if the quote goes on above it; at the start of a quote, it turns the
    /// paragraph into your own text.
    private static func backspaceIntoMarker(_ page: Page, _ index: Int, _ range: NSRange) -> Change? {
        let line = page.lines[index]
        guard line.info.isQuote, NSMaxRange(range) == line.contentStart else { return nil }
        let previous = page.lines[safe: index - 1], next = page.lines[safe: index + 1]

        if let previous, previous.info.isQuote {
            if line.isGap, !previous.isGap {  // The gap between two paragraphs: remove it.
                return Change(range: NSRange(location: previous.end, length: line.end - previous.end),
                              text: "", cursor: previous.end)
            }
            // Join onto the last paragraph above, past the gap between them.
            let above = previous.isGap ? page.lines[safe: index - 2] : previous
            let joinAt = above?.info.isQuote == true && above?.isGap == false ? above!.end : previous.end
            return Change(range: NSRange(location: joinAt, length: line.contentStart - joinAt),
                          text: "", cursor: joinAt)
        }

        // The first paragraph of a quote becomes plain text, kept apart from the rest.
        let content = page.string.substring(with: NSRange(location: line.contentStart,
                                                          length: line.end - line.contentStart))
        let end = next?.isGap == true ? next!.end : line.end
        let blankAfter = next?.info.isQuote == true
        return Change(range: NSRange(location: line.start, length: end - line.start),
                      text: content + (blankAfter ? "\n" : ""), cursor: line.start)
    }

    // MARK: - Typing

    /// Typing on the gap between two quote paragraphs starts a new paragraph there.
    private static func typingOnQuoteGap(_ page: Page, _ index: Int, _ range: NSRange,
                                         _ replacement: String) -> Change? {
        let line = page.lines[index]
        guard !replacement.isEmpty, range.length == 0, line.isGap, line.info.range.length == 1,
              range.location == line.end else { return nil }
        let gapAfter = page.lines[safe: index + 1]?.info.isQuote == true
        return Change(range: range, text: "\n> " + replacement + (gapAfter ? "\n>" : ""),
                      cursor: range.location + 3 + (replacement as NSString).length)
    }

    /// Edits on a line with highlights are made to its text, not its markers, so
    /// deleting a highlight's text deletes its `==` too, a selection across a marker
    /// keeps the rest of the highlight, and Backspace steps over hidden markers.
    private static func editAroundHighlights(_ page: Page, _ index: Int, _ range: NSRange,
                                             _ replacement: String) -> Change? {
        let line = page.lines[index]
        guard range.length > 0, range.location >= line.contentStart else { return nil }
        var parsed = Highlights.parse(page.string.substring(with: line.info.range))
        guard !parsed.written.isEmpty else { return nil }

        let content = parsed.content as NSString
        var lower = parsed.contentIndex[range.location - line.start]
        let upper = parsed.contentIndex[NSMaxRange(range) - line.start]
        if lower == upper, replacement.isEmpty {
            // Only markers were in the way: delete the character before them.
            guard lower > 0 else {
                return Change(range: NSRange(location: range.location, length: 0), text: "",
                              cursor: line.contentStart + markerOffset(parsed, at: 0))
            }
            lower = content.rangeOfComposedCharacterSequence(at: lower - 1).location
        }

        let inserted = (replacement as NSString).length
        let delta = inserted - (upper - lower)
        func moved(_ point: Int, start: Bool) -> Int {
            if point <= lower { return point }
            if point >= upper { return point + delta }
            return start ? lower + inserted : lower
        }
        parsed.content = content.replacingCharacters(in: NSRange(location: lower, length: upper - lower),
                                                     with: replacement)
        parsed.highlights = Highlights.merged(parsed.highlights.compactMap { range in
            let start = moved(range.lowerBound, start: true), end = moved(range.upperBound, start: false)
            return start < end ? start..<end : nil
        })

        let written = parsed.serialized
        let usual = (page.string.substring(with: line.info.range) as NSString)
            .replacingCharacters(in: NSRange(location: range.location - line.start, length: range.length),
                                 with: replacement)
        guard written != usual else { return nil }
        let cursor = line.start + (parsed.prefix as NSString).length + lower + inserted
            + markerOffset(parsed, at: lower + inserted)
        return Change(range: line.info.range, text: written, cursor: cursor)
    }

    /// How many marker characters come before position `content` of the line's text,
    /// with the cursor kept inside a highlight it ends.
    private static func markerOffset(_ line: Highlights.Line, at content: Int) -> Int {
        line.highlights.reduce(0) { total, range in
            total + (range.lowerBound < content ? 2 : 0) + (range.upperBound < content ? 2 : 0)
        }
    }

    // MARK: - Lines

    private struct Page {
        struct Line {
            var info: NoteFormat.LineRange
            var start: Int { info.range.location }
            var end: Int { NSMaxRange(info.range) }
            var contentStart: Int { start + info.markerLength }
            /// A `>` line with nothing on it: the gap between paragraphs of a quote.
            var isGap = false
        }

        let string: NSString
        let lines: [Line]

        init(_ text: String) {
            string = text as NSString
            let string = self.string
            lines = NoteFormat.lineRanges(in: text).map { info in
                Line(info: info, isGap: info.isQuote && Highlights.isBareQuote(string.substring(with: info.range)))
            }
        }

        /// The line `position` is on (its end counts as on it).
        func line(at position: Int) -> Int? {
            lines.firstIndex { $0.start <= position && position <= $0.end }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

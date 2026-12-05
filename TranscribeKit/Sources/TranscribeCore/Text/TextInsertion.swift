import Foundation

/// Text the app types into a field itself (the Mac chat field's ⇧Return adds a line, M16 review): it goes where the
/// caret is, in place of any selection, as the field's own typing would.
public enum TextInsertion {
    /// `text` with `insertion` in place of `range` (the field's selection), and the caret just after it. A nil range,
    /// or one that is not a range of `text` (a selection left from an earlier text), inserts at the end.
    public static func insert(_ insertion: String, into text: String,
                              replacing range: Range<String.Index>?) -> (text: String, caret: String.Index) {
        var lower = text.endIndex
        var upper = text.endIndex
        if let range, range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex,
           let l = range.lowerBound.samePosition(in: text), let u = range.upperBound.samePosition(in: text) {
            lower = l
            upper = u
        }
        let head = String(text[..<lower]) + insertion
        let result = head + String(text[upper...])
        return (result, String.Index(utf16Offset: head.utf16.count, in: result))
    }
}

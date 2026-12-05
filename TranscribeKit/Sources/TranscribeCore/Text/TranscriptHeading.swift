import Foundation

/// The transcript's heading (`TranscriptTitle`) and the line under it, worked out from one source so they never
/// disagree (`summaries.md` "Titles", `summaries-ui.md`): the heading is the typed title, else the automatic title,
/// else the date; the line under it repeats the date only when the heading is not the date.
public enum TranscriptHeading {
    /// What the heading shows: `typedTitle ?? autoTitle ?? dateTitle` (`Recording.displayTitle`).
    public static func title(typedTitle: String?, autoTitle: String?, dateTitle: String) -> String {
        typedTitle ?? autoTitle ?? dateTitle
    }

    /// The empty field's placeholder: the automatic title, else the date. The automatic title is never put into the
    /// field as text, so whatever the user types is saved as their title.
    public static func placeholder(autoTitle: String?, dateTitle: String) -> String {
        autoTitle ?? dateTitle
    }

    /// What an empty field leaves, for the title field's VoiceOver hint and the Rename alert's message: the automatic
    /// title when there is one, else the date (an empty field clears the typed title only).
    public static func emptyFieldNote(autoTitle: String?) -> String {
        autoTitle == nil ? "Leave it empty to show the date" : "Leave it empty to use the automatic title"
    }

    /// "Wed 18 Nov · 2:29 pm · 12:48" under a typed or automatic title; the length alone under the date, which is the
    /// heading already.
    public static func subtitle(typedTitle: String?, autoTitle: String?, dateTitle: String, length: String) -> String {
        (typedTitle ?? autoTitle) == nil ? length : "\(dateTitle) · \(length)"
    }
}

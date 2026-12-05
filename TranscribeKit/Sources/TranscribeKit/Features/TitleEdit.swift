import Foundation

/// What ending an edit of the transcript's title does (`summaries-ui.md` "Decisions: titles and rows"). The field holds
/// the typed title alone (empty on a recording without one, with the automatic title or the date as its placeholder),
/// so an empty field on an untitled recording changes nothing, and typing the automatic title makes it the user's own.
public enum TitleEdit: Equatable, Sendable {
    /// Nothing changed: leave the stored title as it is.
    case unchanged
    /// The field was emptied: clear the typed title (the automatic title, else the date, shows again).
    case clear
    /// Save this title (trimmed).
    case set(String)

    /// - Parameters:
    ///   - original: the typed title when the edit began (`Recording.title`), nil when the recording had none.
    ///   - typed: the field's text when the edit ended.
    public static func outcome(original: String?, typed: String) -> TitleEdit {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == (original ?? "") { return .unchanged }
        return trimmed.isEmpty ? .clear : .set(trimmed)
    }

    /// The title to store: nil to clear it. Nil for `.unchanged` too, so callers switch on the case first.
    public var newTitle: String? {
        if case .set(let title) = self { return title }
        return nil
    }
}

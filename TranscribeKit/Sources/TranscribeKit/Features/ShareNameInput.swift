import Foundation

/// The rules of the names the owner types for sharing (`sharing-ui.md` "Owner screens"), as the store applies them
/// (`LibraryStore.validShareName`: spaces collapsed, 1 to 40 characters), so the forms and the store never disagree.
/// Pure; Add Person and the person detail use it.
public enum ShareNameInput {
    public enum Problem: Equatable, Sendable {
        case empty, tooLong
    }

    /// Why `raw` cannot be a person's label or a sender name; nil when it can.
    public static func problem(_ raw: String) -> Problem? {
        let flat = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        if flat.isEmpty { return .empty }
        return flat.count > LibraryStore.maxShareNameLength ? .tooLong : nil
    }

    /// Add Person: "Their name" is always required; "Your name" only when there is no default (no voice marked as the
    /// user has a usable name: `ShareOwnerCoordinator.defaultSenderName()`), and then required. Nil when Create may run.
    public static func addPersonProblem(name: String, senderName: String, defaultSender: String?) -> Problem? {
        if let p = problem(name) { return p }
        return defaultSender == nil ? problem(senderName) : nil
    }

    /// Whether Add Person asks for "Your name".
    public static func asksForSenderName(defaultSender: String?) -> Bool { defaultSender == nil }

    /// The sender name a new person is created with: the default when there is one, else what was typed.
    public static func senderName(typed: String, defaultSender: String?) -> String { defaultSender ?? typed }

    /// What the person detail does with "Your name as Sam sees it" on Return, focus loss and closing.
    public enum SenderNameSave: Equatable, Sendable {
        /// The field is as it was loaded (or already as stored): nothing is written.
        case nothing
        /// An emptied field goes back to the stored name.
        case revert(String)
        case tooLong
        case save(String)
    }

    /// Only what the user edited is saved: a field still showing the name it was `loaded` with writes nothing, so a
    /// stale value never overwrites a name changed on another device while the detail was open.
    /// - Parameters:
    ///   - field: what the field shows now.
    ///   - loaded: the name the field last took from the store (when the detail opened, after a change from another
    ///     device reached it, or after a save).
    ///   - stored: the name in the store now.
    public static func senderNameSave(field: String, loaded: String, stored: String) -> SenderNameSave {
        guard field != loaded, field != stored else { return .nothing }
        switch problem(field) {
        case .empty?: return .revert(stored)
        case .tooLong?: return .tooLong
        case nil: return .save(field)
        }
    }

    /// What the field shows once the stored name changes (another device, or this detail's own save): the new name,
    /// unless the user has edits the field still holds.
    public static func fieldAfterStoredChange(field: String, loaded: String, stored: String) -> String {
        field == loaded ? stored : field
    }
}

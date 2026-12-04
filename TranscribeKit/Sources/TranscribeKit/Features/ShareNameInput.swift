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
}

import Foundation
import TranscribeCore

/// The chat panel's rules for the redesign of 2026-12-16 (`transcript-redesign.md` "Chat"; boards T-iPhone-Chat,
/// T-iPhone-ChatStates, T-Mac-Transcript), so the view only draws them. What a chat does is unchanged
/// (`summaries-ui.md` "Decisions: chat UI").
public enum ChatPanelRules {
    /// "Copy" shows under an answer once it has stopped changing and has words: never while it streams, never under
    /// an answer with no text ("Couldn't answer that." alone). A stopped or cut-short answer keeps its part, so it can
    /// be copied.
    public static func offersCopy(_ message: ChatMessage) -> Bool {
        message.role == .answer && message.status != .streaming
            && !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What Copy under an answer puts on the clipboard: the answer as the panel shows it, each time without its
    /// brackets ("[0:04]" reads "0:04", as the link does), whatever the recording's length or whether its audio is
    /// here; anything else that looks like a time ("[12:34pm]", "[1:2]") stays as written. Trimmed.
    public static func copyText(_ answer: String) -> String {
        let citations = ChatCitations.parse(answer, duration: .greatestFiniteMagnitude)
        var result = ""
        var cursor = answer.startIndex
        for citation in citations {
            result.append(contentsOf: answer[cursor..<citation.range.lowerBound])
            result.append(contentsOf: citation.text)
            cursor = citation.range.upperBound
        }
        result.append(contentsOf: answer[cursor...])
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Open Settings" under a chat that can't run: when the model needs setting up, or when this device lists more
    /// than Apple's model (the list in Settings → Summaries is then where to look). Apple's own reasons while only
    /// Apple's model is listed are fixed in the system's Settings, so nothing is offered then. The same rule on both
    /// platforms (the iPhone had none before the redesign).
    public static func offersOpenSettings(_ reason: LanguageUnavailableReason, onlyApple: Bool) -> Bool {
        reason == .notSetUp || !onlyApple
    }

    /// A chat that can't run yet but will by itself (the model is still getting ready) shows a small spinner beside
    /// its line; every other reason waits on the user and shows none.
    public static func showsProgress(_ reason: LanguageUnavailableReason) -> Bool {
        reason == .modelNotReady
    }
}

/// The chat's wording added by the redesign of 2026-12-16; the rest is `SummaryCopy`'s (`summaries-ui.md` "Wording").
public enum ChatRedesignCopy {
    /// The button under an answer, and its label once pressed ("Copied", for 1.5 s).
    public static let copy = "Copy"
    public static let copied = "Copied"
    /// VoiceOver: what Copy does, and what it heard once pressed.
    public static let copyHint = "Copies this answer."
    public static let copiedAnnouncement = "Answer copied"
    /// The empty chat's paragraph on the first chat this device ever opens (ChatStates board), above the note.
    public static let explainer = "Ask about one recording. The answer is made on this device from its transcript, "
        + "and a time in an answer plays that moment."
}

/// Whether this device has shown the chat's explainer (`ChatRedesignCopy.explainer`). Per device, never synced; kept in
/// the settings' own store (the UI-test suite under `-uiTesting`, so every UI-test launch starts unseen) under
/// `chat.explainerSeen`, behind the settings' fake-run prefix (a plain fake-engine run never hides it in the installed
/// app). Kept outside `AppSettings` like `ShortcutSettings`; nothing observes it: the panel reads it once when it opens.
@MainActor
public struct ChatExplainerStore {
    public static let key = "chat.explainerSeen"
    private let defaults: UserDefaults
    private let fullKey: String

    public init(settings: AppSettings) {
        defaults = settings.userDefaults
        fullKey = settings.fakeKeyPrefix + Self.key
    }

    /// The explainer was shown on this device before.
    public var seen: Bool { defaults.bool(forKey: fullKey) }

    /// The panel that shows it calls this when it opens, so it shows on that first chat and never again.
    public func markSeen() { defaults.set(true, forKey: fullKey) }

    /// Whether a panel opening now shows the explainer over its empty chat: only when this device has never shown it.
    public static func shows(seenBefore: Bool) -> Bool { !seenBefore }
}

// The transcript's and chat's new test ids (redesign of 2026-12-16, `transcript-redesign.md`). Existing ids stay in
// `AX.Transcript` and `AX.Chat` where the control is the same.
extension AX.Transcript {
    static let subtitle = "transcript.subtitle"
    /// The space name in the subtitle (opens the space sheet).
    static let space = "transcript.space"
    /// A people chip; value named | autoLabelled | suggested | unnamed.
    static func chip(_ i: Int) -> String { "transcript.chip.\(i)" }
    static let sharedWith = "transcript.sharedWith"
    static let summaryCard = "transcript.summaryCard"
    static let player = "transcript.player"
    static let playerPosition = "transcript.player.position"
    static let playerSpeed = "transcript.player.speed"
    static let askField = "transcript.askField"
    /// Mac only.
    static let chatToggle = "transcript.chatToggle"
}

extension AX.Chat {
    /// iPhone: the chat sheet (the Mac's panel is `AX.Chat.panel`).
    static let sheet = "chat.sheet"
    static func answer(_ i: Int) -> String { "chat.answer.\(i)" }
    static func answerCopy(_ i: Int) -> String { "chat.answer.\(i).copy" }
    static func time(_ i: Int, _ j: Int) -> String { "chat.time.\(i).\(j)" }
}

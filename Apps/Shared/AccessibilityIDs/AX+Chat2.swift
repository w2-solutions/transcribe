// Chat and Summary card ids added by workstream 2.7 (redesign of 2026-12-16, `transcript-redesign.md` "Chat" and
// "Header"). The rest stay in `AX.Chat`, `AX.Transcript.Summary` and `AX+Transcript.swift`.
extension AX.Chat {
    /// The explainer over the empty chat, on the first chat this device opens (`ChatExplainerStore`).
    static let explainer = "chat.explainer"
    /// The Mac side panel's × (2026-12-18): closes the panel, keeping the chat.
    static let close = "chat.close"
}

extension AX.Transcript.Summary {
    /// The card's header row ("Summary" and its chevron): a tap opens or closes the card, like Show more and Show less.
    /// Value "Collapsed" or "Expanded"; only a button while the card can expand.
    static let header = "transcript.summary.header"
}

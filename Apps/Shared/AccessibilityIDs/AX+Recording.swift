// The recording screen's and processing card's new test ids (redesign of 2026-12-16, `transcript-redesign.md`
// "Recording" and "Processing"). Existing ids stay in `AX.Recording` and `AX.Processing`.
extension AX.Recording {
    static let languageChip = "recording.languageChip"
    static let spaceChip = "recording.spaceChip"
    static let tagChip = "recording.tagChip"
    static let liveText = "recording.liveText"
    static let note = "recording.note"
    static let markCount = "recording.markCount"
}

extension AX.Processing {
    static let card = "processing.card"
    /// A step of the card, by place; value done | running | waiting. (`step(_:)` names the old panel's steps.)
    static func cardStep(_ i: Int) -> String { "processing.step.\(i)" }
    static let showTranscript = "processing.showTranscript"
    static let pill = "processing.pill"
}

// The transcript's test ids added by tranche 2.6 (redesign of 2026-12-16, `transcript-redesign.md`). The ids the
// specification named are in `AX+Transcript.swift` (`AX.Transcript.subtitle`, `.space`, `.chip(_:)`, `.sharedWith`,
// `.summaryCard`, `.player`, `.askField`, `.chatToggle`) and `AX+Spaces.swift` (`AX.Space.sheet`, `.sheetItem(_:)`,
// `.sheetNone`); these are the controls the specification left unnamed.
extension AX.Transcript {
    /// The new header's title block (title and subtitle), new home only. Its title keeps `AX.Transcript.title` on the
    /// text and `AX.Transcript.titleField` on the field while renaming.
    static let headline = "transcript.headline"
    /// A people chip's menu item: `slug` is `TranscriptChip.MenuItem.slug` (name, rename, notThem, play, open, discard).
    static func chipMenu(_ i: Int, _ slug: String) -> String { "transcript.chip.\(i).menu.\(slug)" }
    /// The people chips row (speakers, then tags and "Add tag"), new home only.
    static let chips = "transcript.chips"
    /// Discard Voice…'s confirmation button.
    static let discardConfirm = "transcript.discardConfirm"
    /// "Playing Karan’s turns" above the player while only one speaker's turns play; value the speaker's name.
    static let playFilter = "transcript.playFilter"
    /// Its × (stops filtering; playback goes on).
    static let playFilterClear = "transcript.playFilter.clear"
    /// The Mac pane header's "Share ▾" menu (new home) and its items.
    static let shareMenu = "transcript.shareMenu"
    static let shareMenuShareWith = "transcript.shareMenu.shareWith"
    static let shareMenuExport = "transcript.shareMenu.export"
}

extension AX.Space {
    /// The space sheet's reason line ("Filed in Work, because Karan is a Work person.").
    static let sheetReason = "space.sheet.reason"
}

// Glass build of 2026-12-19 (`transcript-redesign.md` "Glass build").
extension AX.Transcript {
    /// The iPhone bar's Share (opens the share sheet; its label names the first person shared with).
    static let shareButton = "transcript.shareButton"
    /// The Mac toolbar's small arrow beside Copy (opens the Copy menu; Copy itself keeps `copyButton`).
    static let copyMenuArrow = "transcript.copyButton.menu"
}

extension AX.Transcript.Menu {
    /// ⋯ ▸ AI (Redo Summary, Tags and Space; Summarise Again; Find Sections).
    static let ai = "transcript.menu.ai"
    static let findSections = "transcript.menu.findSections"
}

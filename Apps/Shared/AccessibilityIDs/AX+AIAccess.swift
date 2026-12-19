// Ids added by the glass build of 2026-12-19 for the shared Settings sections and the iPhone's Settings (workstream
// W8; `claude-access.md` "AI app access pane (glass build)", `model-providers-ui.md` "Glass build"). Every control that
// was there before keeps its id (`AX.Claude`, `AX.MacSettings.Claude`, `AX.Sync`, `AX.Summaries`, `AX.Settings`).
extension AX {
    /// Settings → AI app access (Mac): "What they can read".
    enum AIAccess {
        /// The heading "What they can read".
        static let readHeading = "settings.aiAccess.readHeading"
        /// The card with one row per space and "Recordings in no space".
        static let spaces = "settings.aiAccess.spaces"
        /// The i-th space's name and count (a button that opens the space's page); value "read" or "not read".
        static func space(_ i: Int) -> String { "settings.aiAccess.space.\(i)" }
        /// The i-th space's switch (`SpaceRules.claudeCanRead`).
        static func spaceSwitch(_ i: Int) -> String { "settings.aiAccess.space.\(i).switch" }
        /// "Also recordings others share with you. Never audio or voice data."
        static let readFootnote = "settings.aiAccess.readFootnote"
        /// "Adding an app with a button above also allows it, for 10 minutes. …" under Allowed apps.
        static let allowedFootnote = "settings.aiAccess.allowedFootnote"
    }

    /// The iPhone's Settings and the shared pages (glass build).
    enum PhoneSettings {
        /// A group's heading on the root ("Record", "After recording", "Your data", "App"), by its index.
        static func groupHeading(_ i: Int) -> String { "settings.root.group.\(i)" }
        /// Summaries & Models: the "Made by" card (the list's rows, read-only, then the Models row).
        static let madeBy = "settings.summaries.madeBy"
        /// The i-th model of the "Made by" card; value its status.
        static func madeByRow(_ i: Int) -> String { "settings.summaries.madeBy.\(i)" }
        /// iCloud: the "What syncs" card (and, on the Mac, "Stays on this Mac" beside it).
        static let whatSyncs = "settings.sync.whatSyncs"
        static let staysHere = "settings.sync.staysHere"
    }
}

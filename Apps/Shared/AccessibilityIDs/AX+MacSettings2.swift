// The Mac Settings window with a sidebar (tranche 2.11; `settings-redesign.md` "Mac"): ids that are not in
// `AX+Settings.swift`. The sidebar rows are `AX.Settings.pane(_:)`, the overview's steps `AX.Settings.whereStep(_:)`
// and its state rows `AX.Settings.row(_:)`; controls inside panes keep their existing ids.
extension AX {
    enum MacSettings {
        /// The sidebar (its rows are `settings.pane.<raw>`).
        static let sidebar = "settings.sidebar"
        /// The pane's title ("Overview", "iCloud", …); value the title.
        static let paneTitle = "settings.pane.title"
        /// The Overview pane.
        static let overview = "settings.overview"
        /// The Overview's card of state rows (Speech models, Always-on listening, Version).
        static let overviewStates = "settings.overview.states"
        /// The hidden ⌘[ and ⌘] buttons.
        static let previousPane = "settings.pane.previous"
        static let nextPane = "settings.pane.next"
        /// About's first row: "Transcribe" / "Version 0.8.0 (412)" (its button is `AX.Updates.checkNow`).
        static let aboutApp = "settings.about.app"
        /// Sharing without a share transport in this build.
        static let sharingUnavailable = "settings.sharing.unavailable"
        /// Shortcuts' "No fn key, or one macOS can't see?" (opens the existing help).
        static let keyboardHelp = "settings.shortcuts.keyboardHelp"
        /// Dictation's "How dictation pastes, and what stays on this Mac" (opens the privacy text).
        static let dictationPrivacy = "settings.dictation.privacy"
        /// Dictation words' "Syncs with iCloud" / "On this Mac".
        static let dictationWordsWhere = "settings.dictation.where"

        /// Settings → Claude's spaces (`spaces.md` "Let Claude read") and its "How allowing works" link.
        enum Claude {
            /// "Let Claude read recordings in no space" (`AppSettings.claudeReadsNoSpace`).
            static let noSpace = "settings.claude.noSpace"
            /// "Claude doesn't read: Personal"; value the names.
            static let unreadSpaces = "settings.claude.unreadSpaces"
            /// The i-th name in that line (opens the space's page).
            static func unreadSpace(_ i: Int) -> String { "settings.claude.unreadSpace.\(i)" }
            /// "How allowing works" (board S-Mac-Claude): shows `AX.Claude.allowNote` under it; value "collapsed" or
            /// "expanded".
            static let howAllowing = "settings.claude.howAllowing"
        }
    }
}

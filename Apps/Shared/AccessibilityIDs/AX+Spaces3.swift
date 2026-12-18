// The space options of 2026-12-18 (`spaces.md` "Space switcher", "Sort into spaces"): the switcher's No space and Edit,
// the switcher menu's delete confirmation, and the Sort Into Spaces screens.
extension AX.Spaces {
    /// The switcher's "No space" (Recordings only) and its Edit button (opens Manage Spaces).
    static let switcherNoSpace = "spaces.switcher.noSpace"
    static let switcherEdit = "spaces.switcher.edit"
    /// The delete confirmation a switcher name's Delete Space… asks.
    static let switcherDeleteConfirm = "spaces.switcher.deleteConfirm"

    /// Manage Spaces' "Sort Into Spaces…".
    static let manageSort = "spaces.manage.sort"
}

extension AX {
    /// Sort Into Spaces (`SortIntoSpacesView`).
    enum SpaceSort {
        static let sheet = "spaceSort.sheet"
        /// Step 1: the spaces it will use, with Edit Spaces and Continue.
        static let spacesStep = "spaceSort.spaces"
        static func spaceRow(_ i: Int) -> String { "spaceSort.spaces.row.\(i)" }
        static let editSpaces = "spaceSort.editSpaces"
        static let start = "spaceSort.start"
        static let cancel = "spaceSort.cancel"
        /// Step 2: working, with its progress line and Stop.
        static let working = "spaceSort.working"
        static let progress = "spaceSort.progress"
        static let stop = "spaceSort.stop"
        /// Step 3: the review, grouped by space; each item a toggle.
        static let review = "spaceSort.review"
        static func group(_ slug: String) -> String { "spaceSort.group.\(slug)" }
        static func person(_ i: Int) -> String { "spaceSort.person.\(i)" }
        static func recording(_ i: Int) -> String { "spaceSort.recording.\(i)" }
        static let apply = "spaceSort.apply"
        static let nothing = "spaceSort.nothing"
        static let modelNote = "spaceSort.modelNote"
        /// The toast after Apply, and its Undo.
        static let undo = "spaceSort.undo"
    }
}

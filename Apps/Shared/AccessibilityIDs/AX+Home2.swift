// Test ids added by tranche 2.1 (the iPhone shell and home, `home-timeline.md` "Screens as built"). The ids the skeleton
// fixed stay in AX+Home.swift and AX+Spaces.swift.
extension AX.Tabs {
    /// The floating tab bar (Recordings, People, the record key, Search, Settings).
    static let bar = "tab.bar"
}

extension AX.Home {
    /// The ⋯ menu's items.
    enum More {
        static let importAudio = "home.more.import"
        static let alwaysOn = "home.more.alwaysOn"
        /// Show ▸ `everything`, `mine`, `shared` (`WhoseFilter.slug`).
        static func whose(_ slug: String) -> String { "home.more.whose.\(slug)" }
    }

    /// A row's swipe actions: leading Tags, trailing Move to Space and Delete.
    static func rowSwipeTags(_ i: Int) -> String { "home.row.\(i).swipe.tags" }
    static func rowSwipeMove(_ i: Int) -> String { "home.row.\(i).swipe.move" }
    static func rowSwipeDelete(_ i: Int) -> String { "home.row.\(i).swipe.delete" }

    /// A row's context menu (own recording: Open, Copy, Share…, Tags…, Move to Space ▸, Rename…, Delete…; shared copy:
    /// Open, Copy, Stop Receiving from Sam…).
    enum RowMenu {
        static let open = "home.rowMenu.open"
        static let copy = "home.rowMenu.copy"
        static let share = "home.rowMenu.share"
        static let tags = "home.rowMenu.tags"
        static let move = "home.rowMenu.move"
        /// A space in Move to Space ▸, by `AX.slug(name)`.
        static func moveTo(_ slug: String) -> String { "home.rowMenu.move.\(slug)" }
        static let moveToNone = "home.rowMenu.move.none"
        static let rename = "home.rowMenu.rename"
        static let delete = "home.rowMenu.delete"
        static let stopReceiving = "home.rowMenu.stopReceiving"
    }

    /// The swipe's Move to Space dialog.
    static let moveDialog = "home.moveDialog"
    static func moveDialogItem(_ slug: String) -> String { "home.moveDialog.item.\(slug)" }
    static let moveDialogNone = "home.moveDialog.none"
    /// The Delete confirmation's Delete.
    static let deleteConfirm = "home.deleteConfirm"
    /// The Stop Receiving confirmation's Stop Receiving.
    static let leaveConfirm = "home.leaveConfirm"
}

// Glass build of 2026-12-19 (`iphone-glass.md`).
extension AX.Home {
    /// The plain "Home" title shown until a space exists (the switcher takes its place after).
    static let title = "home.title"
    /// The first-run home's three steps, and "or import an audio file" under "Tap to start your first recording".
    /// The promise itself keeps `home.empty`.
    static let firstSteps = "home.first.steps"
    static let firstImport = "home.first.import"
}

extension AX.Home.More {
    /// "New Space…" in the ⋯ menu.
    static let newSpace = "home.more.newSpace"
}

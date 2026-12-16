// The new home's test ids (redesign of 2026-12-16, `home-timeline.md`): the iPhone tab bar, Recordings, the timeline,
// the Now card and the Mac home. Compiled into both apps and both UI test targets, like AccessibilityID.swift.
extension AX {
    /// The iPhone tab bar (`TabShell`).
    enum Tabs {
        static let shell = "tab.shell"
        static let recordings = "tab.recordings"
        static let people = "tab.people"
        static let search = "tab.search"
        static let settings = "tab.settings"
    }

    /// Recordings (`HomeView`) and its timeline.
    enum Home {
        static let screen = "home.screen"
        /// The record key in the middle of the tab bar (label "Start recording").
        static let recordKey = "home.recordKey"
        /// The ⋯ menu button.
        static let more = "home.more"
        static let timeline = "home.timeline"
        static let empty = "home.empty"
        /// The Group by control on the first heading; value the grouping.
        static let groupBy = "home.groupBy"
        /// `day`, `week`, `month`, `year`.
        static func groupByOption(_ raw: String) -> String { "home.groupBy.\(raw)" }
        /// A section heading; value the heading.
        static func section(_ i: Int) -> String { "home.section.\(i)" }
        /// A row; value "recording" or "shared".
        static func row(_ i: Int) -> String { "home.row.\(i)" }
        static func rowTitle(_ i: Int) -> String { "home.row.\(i).title" }
        static func rowPreview(_ i: Int) -> String { "home.row.\(i).preview" }
        static func rowPeople(_ i: Int) -> String { "home.row.\(i).people" }
        static func rowTags(_ i: Int) -> String { "home.row.\(i).tags" }
        static func rowSpace(_ i: Int) -> String { "home.row.\(i).space" }
        static func rowUnseen(_ i: Int) -> String { "home.row.\(i).unseen" }
        /// Value as today's card status: new | ready | processing | waiting | failed | recording.
        static func rowStatus(_ i: Int) -> String { "home.row.\(i).status" }
        /// The inline ask ("Is this Priya?") and its answers.
        static func rowAsk(_ i: Int) -> String { "home.row.\(i).ask" }
        static func rowAskYes(_ i: Int) -> String { "home.row.\(i).askYes" }
        static func rowAskNo(_ i: Int) -> String { "home.row.\(i).askNo" }
        /// The ask's toast ("Saved as Priya", "Not Priya") and its Undo.
        static let askToast = "home.askToast"
        static let askUndo = "home.askUndo"
    }

    /// The Now card (`NowCardView`).
    enum NowCard {
        /// Value: recording | keepGoing | listening | paused | settingUp | setupFailed | importing | notice.
        static let card = "home.nowCard"
        static let options = "home.nowCard.options"
        static let save5 = "home.nowCard.save5"
        static let save15 = "home.nowCard.save15"
        static let saveAll = "home.nowCard.saveAll"
        static let stopAndSave = "home.nowCard.stopAndSave"
        static let tryAgain = "home.nowCard.tryAgain"
        /// Value: syncQuestion | syncPaused | audioSyncIntro | update | macAudioOK | shortcuts.
        static let notice = "home.nowCard.notice"
        static let noticeOK = "home.nowCard.noticeOK"
        static let noticeTurnOff = "home.nowCard.noticeTurnOff"
    }

    /// The Mac home (`MacHomeView`).
    enum MacHome {
        static let screen = "mac.home"
        static let recordings = "mac.home.recordings"
        static let people = "mac.home.people"
        static let search = "mac.home.search"
        /// `person`, `tag`, `when`, `whose`.
        static func menu(_ name: String) -> String { "mac.home.menu.\(name)" }
        static let settings = "mac.home.settings"
        static let recordControl = "mac.home.recordControl"
        static let source = "mac.home.source"
        static let footer = "mac.home.footer"
        static let detailEmpty = "mac.home.detailEmpty"
    }
}

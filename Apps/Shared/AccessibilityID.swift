// Compiled into the app target AND TranscribeUITests. Never use raw strings elsewhere.
enum AX {
    static func slug(_ name: String) -> String { name.lowercased().replacingOccurrences(of: " ", with: "-") }

    /// Library search (redesign round 3), the same on both platforms: the filter row, its three menus and their items,
    /// the chips, Clear, the suggestions, the custom range sheet and the empty state's Clear filters.
    enum Search {
        static let filterRow = "search.filterRow"
        /// The menu buttons: label "Person" / "Tag" / "When", value what is chosen ("Karan, Liam") or "None".
        static let personButton = "search.person"
        static let tagButton = "search.tag"
        static let whenButton = "search.when"
        /// Menu items, in menu order (people most recordings first; tags in display order).
        static func personItem(_ i: Int) -> String { "search.person.\(i)" }
        static func tagItem(_ i: Int) -> String { "search.tag.\(i)" }
        /// `today`, `yesterday`, `last7Days`, `last30Days`, `thisMonth`, `lastMonth`, `thisYear`, `month.<y>.<m>`.
        static func dateItem(_ slug: String) -> String { "search.when.\(slug)" }
        /// `morning`, `afternoon`, `evening`, `night`.
        static func timeItem(_ raw: String) -> String { "search.when.time.\(raw)" }
        static let monthMenu = "search.when.month"
        static let timeMenu = "search.when.time"
        static let customRange = "search.when.custom"
        /// The active filters in chip order (people, tags, date, time); label e.g. "Person, Karan"; a tap removes it.
        static func chip(_ i: Int) -> String { "search.chip.\(i)" }
        static let clear = "search.clear"
        static let suggestions = "search.suggestions"
        /// Label the suggestion's own ("Person, Karan, 3 recordings").
        static func suggestion(_ i: Int) -> String { "search.suggestion.\(i)" }
        static let customSheet = "search.custom"
        static let customFrom = "search.custom.from"
        static let customTo = "search.custom.to"
        static let customApply = "search.custom.apply"
        static let customCancel = "search.custom.cancel"
        static let clearFilters = "search.clearFilters"
    }

    enum Library {
        static let screen = "library.screen"
        static let searchButton = "library.searchButton"
        static let settingsButton = "library.settingsButton"
        static func filter(_ f: String) -> String { "library.filter.\(f)" }        // all (tags: tagFilter)
        static func card(_ i: Int) -> String { "library.card.\(i)" }
        static func cardStatus(_ i: Int) -> String { "library.card.\(i).status" } // value: new | ready | processing | waiting | failed | recording
        static func cardDelete(_ i: Int) -> String { "library.card.\(i).delete" }       // swipe action
        static let deleteConfirm = "library.deleteConfirm"
        static let importButton = "library.importButton"
        static let recordButton = "library.recordButton"
        static let voicesButton = "library.voicesButton"
        static let recordingPill = "library.recordingPill"
        static let modelsCard = "library.modelsCard"
        static let modelsRetryButton = "library.modelsCard.retryButton"
        static let emptyState = "library.emptyState"
        static let noResults = "library.noResults"
        /// A row's keyword excerpt while searching (round 3; label "Match: …").
        static func cardExcerpt(_ i: Int) -> String { "library.card.\(i).excerpt" }
        /// A row's line 2 when it is the summary's overview (O1; label "Summary: …").
        static func cardOverview(_ i: Int) -> String { "library.card.\(i).overview" }
        enum MicDenied {
            static let sheet = "micDenied.sheet"
            static let openSettings = "micDenied.openSettings"
            static let importInstead = "micDenied.importInstead"
            static let close = "micDenied.close"
            /// Both mode on the Mac: record Mac audio alone instead.
            static let macAudioOnly = "micDenied.macAudioOnly"
        }

        // Redesign (F0): the title menu's items (the title menu itself has no id: tests tap the title "Recordings"), the
        // chip bar, grouping, row tags, status slot and the record key's menu.
        enum TitleMenu {
            static let groupByTag = "library.titleMenu.groupByTag"
            static let manageTags = "library.titleMenu.manageTags"
            static let alwaysOn = "library.titleMenu.alwaysOn"
        }
        static let filterBar = "library.filterBar"
        /// One chip per tag, in `Folder.displayOrder`.
        static func tagFilter(_ i: Int) -> String { "library.filter.tag.\(i)" }
        /// The Group by tag toggle (iPhone chip bar; Mac list header).
        static let groupToggle = "library.groupToggle"
        static func section(_ i: Int) -> String { "library.section.\(i)" }
        static func cardTag(_ i: Int, _ j: Int) -> String { "library.card.\(i).tag.\(j)" }
        static func cardUnseen(_ i: Int) -> String { "library.card.\(i).unseen" }
        /// The row's Tags swipe action.
        static func cardTags(_ i: Int) -> String { "library.card.\(i).tags" }
        /// The row menu's "Share with…" (M23; ready recordings, while a share transport exists).
        static let rowMenuShareWith = "library.rowMenu.shareWith"
        static let statusSlot = "library.statusSlot"
        static let importing = "library.importing"
        static let syncCapsule = "library.syncCapsule"
        static let setupSheet = "library.setupSheet"
        /// The idle record key's long-press menu (iPhone).
        enum KeyMenu {
            static let importAudio = "library.keyMenu.import"
            static let language = "library.keyMenu.language"
            static let alwaysOn = "library.keyMenu.alwaysOn"
        }
    }

    enum Recording {
        static let screen = "recording.screen"
        static let minimiseButton = "recording.minimiseButton"
        static let statusCapsule = "recording.statusCapsule"
        static let elapsed = "recording.elapsed"
        static let liveTranscript = "recording.liveTranscript"
        static let liveTextNote = "recording.liveTextNote"
        static let levelMeter = "recording.levelMeter"            // the one meter (microphone, or Mac audio only)
        // Mac audio (Mac only): what this recording captures, the Both mode's two meters and its notes.
        static let source = "recording.source"                    // "Recording the microphone and Mac audio"
        static let levelMeterMic = "recording.levelMeter.mic"
        static let levelMeterMacAudio = "recording.levelMeter.macAudio"
        static let macAudioNote = "recording.macAudioNote"        // silent / muted / lost
        static let macAudioNoteOpenSettings = "recording.macAudioNote.openSettings"
        static let headphonesHint = "recording.headphonesHint"
        static let pauseButton = "recording.pauseButton"     // label "Pause recording" / "Resume recording"
        static let stopButton = "recording.stopButton"
        static let markButton = "recording.markButton"
        static let markToast = "recording.markToast"
        // Redesign (F0): the recording screen's ⋯ menu.
        static let moreButton = "recording.moreButton"
        enum Menu {
            static let language = "recording.menu.language"
            static let tags = "recording.menu.tags"
            static let discard = "recording.menu.discard"
        }
        static let discardConfirm = "recording.discardConfirm"
    }

    enum Processing {
        static let panel = "processing.panel"
        static let heading = "processing.heading"
        static func step(_ s: String) -> String { "processing.step.\(s)" }   // transcribing | separating | matching
        static let progressBar = "processing.progressBar"
        static let stepCounter = "processing.stepCounter"
        static let continueInBackground = "processing.continueInBackground"
        static let showTranscriptNow = "processing.showTranscriptNow"
        static let collapsedPill = "processing.collapsedPill"
        /// "Try again" when the recording waits for a setup that failed.
        static let retrySetup = "processing.retrySetup"
    }

    enum Transcript {
        /// Round 2 (D1): the title's container (iPhone navigation bar, Mac detail toolbar; title over "date · length")
        /// and its text field, always a field drawn as plain text, so one click or tap edits it (label = the title, or
        /// "Title" while editing; Return or clicking away saves, Esc cancels).
        static let title = "transcript.title"
        static let titleField = "transcript.titleField"
        static let screen = "transcript.screen"
        static let searchButton = "transcript.searchButton"
        static let moreButton = "transcript.moreButton"
        static let searchField = "transcript.searchField"
        static let searchCount = "transcript.searchCount"
        static let searchPrevious = "transcript.searchPrevious"
        static let searchNext = "transcript.searchNext"
        static let speakersPendingPill = "transcript.speakersPendingPill"
        static let pendingPlaceholder = "transcript.pendingPlaceholder"
        static let nameSpeakersButton = "transcript.nameSpeakersButton"
        static let askBanner = "transcript.askBanner"
        static let askPlay = "transcript.askBanner.play"
        static let askYes = "transcript.askBanner.yes"
        static let askNo = "transcript.askBanner.no"
        static let askDetail = "transcript.askBanner.detail"   // "Speaker 2 sounds like Karan." or the other-device copy
        static let audioElsewhere = "transcript.audioElsewhere" // the audio banner: "Audio is in iCloud …" (no player bar then)
        static let audioBannerAction = "transcript.audioElsewhere.action"     // Download Now / Try Again
        static let audioBannerProgress = "transcript.audioElsewhere.progress" // download progress bar
        static let noSpeechCard = "transcript.noSpeechCard"
        static let failedCard = "transcript.failedCard"
        static let retryButton = "transcript.failedCard.retry"
        static func turn(_ i: Int) -> String { "transcript.turn.\(i)" }
        static func turnChip(_ i: Int) -> String { "transcript.turn.\(i).chip" }        // label = speaker display name
        static func turnTimestamp(_ i: Int) -> String { "transcript.turn.\(i).timestamp" }
        static func turnText(_ i: Int) -> String { "transcript.turn.\(i).text" }
        static func turnMark(_ i: Int) -> String { "transcript.turn.\(i).mark" }        // bookmark glyph
        /// The Mac audio glyph beside a turn's chip, for a speaker heard through Mac audio (label "Heard through Mac audio").
        static func turnSource(_ i: Int) -> String { "transcript.turn.\(i).source" }
        /// The speaker's colour bar down a turn (round 3; label "Speaker colour", value the colour's name, "Cyan").
        /// Hidden while VoiceOver or Switch Control runs.
        static func turnBar(_ i: Int) -> String { "transcript.turn.\(i).bar" }
        static let copyButton = "transcript.copyButton"
        static let copiedToast = "transcript.copiedToast"
        // Redesign (F0): the speakers line, tags in the header, the ask's dismiss, Back to now, the Copy menu and
        // each turn's context menu.
        static let speakers = "transcript.speakers"
        /// One speaker in the header's speakers line; label = chip name ("Speaker 2", "Karan?", "Karan").
        static func speaker(_ ordinal: Int) -> String { "transcript.speaker.\(ordinal)" }
        static let tags = "transcript.tags"
        static func tag(_ j: Int) -> String { "transcript.tag.\(j)" }
        static let addTag = "transcript.addTag"
        static let askDismiss = "transcript.askBanner.dismiss"
        static let backToNow = "transcript.backToNow"
        // Redesign (C): Find in transcript moved into ⋯, so the bar has its own close button.
        static let searchClose = "transcript.searchClose"
        enum CopyMenu {
            static let withSpeakers = "transcript.copy.withSpeakers"
            static let textOnly = "transcript.copy.textOnly"
            static let export = "transcript.copy.export"
            /// "Copy summary" (only while a ready summary exists).
            static let summary = "transcript.copy.summary"
        }
        /// The Summary section (`summaries-ui.md`), on the ready layout after the tags line. The section's value is its
        /// slug ("ready", "updating", "stale", "summarising", "declined", "off", "waiting", …).
        enum Summary {
            static let section = "transcript.summary"
            /// Mac Debug builds only: the section's slug again, on a 1 pt static text inside it. macOS publishes no value
            /// for a group, so `section`'s value is empty there (F2, 2026-12-04); Mac UI tests read this instead.
            static let state = "transcript.summary.state"
            /// Show more under a collapsed summary, Show less at the end of an expanded one (only when it can expand);
            /// value "Collapsed" or "Expanded".
            static let toggle = "transcript.summary.toggle"
            static let overview = "transcript.summary.overview"
            /// The status line, or the header's status: label = its text, value = its slug.
            static let status = "transcript.summary.status"
            /// Try Again or Summarise.
            static let action = "transcript.summary.action"
            /// The provenance line ("qwen3:14b · this Mac"), a menu "Summarise again with" while this device has a ready
            /// model; label "Made by qwen3:14b on this Mac.".
            static let madeOn = "transcript.summary.madeOn"
            /// The provenance menu's models, in list order.
            static func model(_ i: Int) -> String { "transcript.summary.model.\(i)" }
            /// "Check important details in the transcript." (with the summary shown whole).
            static let checkDetails = "transcript.summary.checkDetails"
            static let partial = "transcript.summary.partial"
            static func point(_ i: Int) -> String { "transcript.summary.point.\(i)" }
            /// Detail `j` under key point `i` (shown once the point is opened).
            static func pointDetail(_ i: Int, _ j: Int) -> String { "transcript.summary.point.\(i).detail.\(j)" }
            /// Action topic `i`'s headline (its tasks keep `actionItem(_:)`, numbered across the whole list).
            static func actionTopic(_ i: Int) -> String { "transcript.summary.actionTopic.\(i)" }
            static func decision(_ i: Int) -> String { "transcript.summary.decision.\(i)" }
            static func actionItem(_ i: Int) -> String { "transcript.summary.actionItem.\(i)" }
            /// The iPhone's "Chat about this recording" at the foot of the section, only while chat is available.
            static let chat = "transcript.summary.chat"
        }
        enum TurnMenu {
            static func play(_ i: Int) -> String { "transcript.turn.\(i).menu.play" }
            static func copy(_ i: Int) -> String { "transcript.turn.\(i).menu.copy" }
            static func copyText(_ i: Int) -> String { "transcript.turn.\(i).menu.copyText" }
            static func changeSpeaker(_ i: Int) -> String { "transcript.turn.\(i).menu.changeSpeaker" }
        }
        enum Menu {
            static let rename = "transcript.menu.rename"
            static let shareText = "transcript.menu.shareText"
            static let shareAudio = "transcript.menu.shareAudio"
            static let delete = "transcript.menu.delete"
            /// The Library row's Rename… alert (the transcript renames in place: `Transcript.titleField`).
            static let renameField = "transcript.renameField"
            static let renameSave = "transcript.renameSave"
            static let deleteConfirm = "transcript.deleteConfirm"
            // Redesign (F0).
            static let tags = "transcript.menu.tags"
            static let hideFillers = "transcript.menu.hideFillers"
            /// ⋯ Summarise again (this device can make the summary, and it is not being made now).
            static let summariseAgain = "transcript.menu.summariseAgain"
            /// ⋯ "Summarise again with", the submenu shown instead of `summariseAgain` with two ready models or more,
            /// and its models in list order.
            static let summariseAgainWith = "transcript.menu.summariseAgainWith"
            static func summariseWith(_ i: Int) -> String { "transcript.menu.summariseWith.\(i)" }
            /// ⋯ Chat about this recording (the ready layout with turns).
            static let chat = "transcript.menu.chat"
        }
        /// The Mac's toolbar item "Chat" (before Share): shows or hides the chat inspector.
        static let toolbarChat = "transcript.toolbar.chat"
        /// M23: the iPhone Copy menu's "Share with…", the Mac toolbar's "Share With…", and the sharing line after the
        /// tags line ("Shared with Sam · Sending…"; a tap opens the share sheet).
        static let copyMenuShareWith = "transcript.copyMenu.shareWith"
        static let toolbarShareWith = "transcript.toolbar.shareWith"
        static let sharedLine = "transcript.sharedLine"
    }

    /// The chat panel (`summaries-ui.md` "Decisions: chat UI"): the iPhone's sheet, the Mac's inspector.
    enum Chat {
        static let panel = "chat.panel"
        static let field = "chat.field"
        static let send = "chat.send"
        static let stop = "chat.stop"
        static let newChat = "chat.newChat"
        /// iPhone only: closes the sheet (the chat is kept until the transcript closes).
        static let done = "chat.done"
        /// "Answers are made on this iPhone from this transcript. …" over an empty chat.
        static let note = "chat.note"
        /// Why chat can't run here (no input bar then).
        static let unavailable = "chat.unavailable"
        /// D18: the chat's model was removed from the list after it began (in place of the input bar).
        static let rowRemoved = "chat.rowRemoved"
        /// The Mac's "Open Settings" under `notSetUp`.
        static let openSettings = "chat.openSettings"
        /// O2: the iPhone header's play/pause while this recording plays.
        static let playPause = "chat.playPause"
        static func suggestion(_ i: Int) -> String { "chat.suggestion.\(i)" }
        /// A message: label = its text; value `user`, `answering`, `answer`, `stopped`, `declined`, `cutShort` or
        /// `failed`.
        static func message(_ i: Int) -> String { "chat.message.\(i)" }
        /// Mac Debug builds only: the message's value again, on a 1 pt static text beside it. An answer with times that
        /// play is a group on the Mac (its links are children), and macOS publishes no value for a group (F2,
        /// 2026-12-04); Mac UI tests read every message's value here.
        static func messageState(_ i: Int) -> String { "chat.message.\(i).state" }
    }

    enum Player {   // hard-coded inside TranscribeDesign.PlayerBar — keep in sync
        static let bar = "player.bar"
        static let playButton = "player.playButton"        // label "Play" / "Pause"
        static let scrubber = "player.scrubber"            // value "0:12 of 0:20"
        static let time = "player.time"
        static let speedButton = "player.speedButton"      // label "1×" …
        /// UI tests (iPhone Debug): "playing" or "stopped", whatever screen is showing (M25).
        static let state = "player.state"
    }

    enum NameSpeaker {
        static let sheet = "nameSpeaker.sheet"
        static let subtitle = "nameSpeaker.subtitle"       // "Speaker 2 · spoke for 0:13"
        static let askPrompt = "nameSpeaker.askPrompt"     // "Karan was named on your iPhone. … Is this Karan?"
        static let title = "nameSpeaker.title"             // "Who is this?" / "Who said this?"
        static let closeButton = "nameSpeaker.closeButton"
        static func clip(_ i: Int) -> String { "nameSpeaker.clip.\(i)" }
        static let nameField = "nameSpeaker.nameField"
        static let clearName = "nameSpeaker.clearName"
        static func savedVoice(_ slug: String) -> String { "nameSpeaker.savedVoice.\(slug)" }
        static func sameAsSpeaker(_ ordinal: Int) -> String { "nameSpeaker.speaker.\(ordinal)" } // correct mode: other speakers here
        static let newPerson = "nameSpeaker.newPerson"
        static let scopePicker = "nameSpeaker.scopePicker"         // segments "All of X's turns here" / "Just this turn"
        static let rememberToggle = "nameSpeaker.rememberToggle"
        static let rememberHelp = "nameSpeaker.rememberHelp"
        static let saveButton = "nameSpeaker.saveButton"           // "Save and label 2 turns"
        static let notNowButton = "nameSpeaker.notNowButton"
        /// A speaker heard on both the microphone and Mac audio: not learned from this recording.
        static let notLearned = "nameSpeaker.notLearned"
    }

    enum Voices {
        static let screen = "voices.screen"
        static func profile(_ slug: String) -> String { "voices.profile.\(slug)" }
        static func waiting(_ i: Int) -> String { "voices.waiting.\(i)" }
        static func waitingName(_ i: Int) -> String { "voices.waiting.\(i).nameButton" }
        static let privacyCard = "voices.privacyCard"
        static let speakerSettingsLink = "voices.speakerSettingsLink"
        static let emptyState = "voices.emptyState"
        static func waitingAsk(_ i: Int) -> String { "voices.waiting.\(i).ask" }   // other-device ask copy
        static let duplicateBanner = "voices.duplicateBanner"
        static let duplicateBannerMerge = "voices.duplicateBanner.merge"
        static let updateBanner = "voices.updateBanner"
        /// Voice samples grouped by capture channel ("On this Mac · 2", "On your iPhone · 3").
        static func sampleGroup(_ channel: String) -> String { "voices.sampleGroup.\(channel)" }
        /// The collapsible "Unnamed voices · N" section (redesign, F0).
        static let waitingSection = "voices.waitingSection"
        // Tags on voices (V11, `voice-tags.md`): the chip row (shown once a saved voice carries a tag), its group
        // toggle, the "All" chip, one chip per carried tag in display order, and the grouped view's section headers.
        static let filterBar = "voices.filterBar"
        static let groupToggle = "voices.groupToggle"
        static let filterAll = "voices.filter.all"
        static func tagFilter(_ i: Int) -> String { "voices.filter.tag.\(i)" }
        static func section(_ i: Int) -> String { "voices.section.\(i)" }
    }

    enum VoiceDetail {
        static let screen = "voiceDetail.screen"
        static let editButton = "voiceDetail.editButton"
        static let name = "voiceDetail.name"
        static let status = "voiceDetail.status"
        static func sample(_ i: Int) -> String { "voiceDetail.sample.\(i)" }
        static func samplePlay(_ i: Int) -> String { "voiceDetail.sample.\(i).play" }
        static let addSample = "voiceDetail.addSample"
        static func appearance(_ i: Int) -> String { "voiceDetail.appearance.\(i)" }
        static let mergeButton = "voiceDetail.mergeButton"
        static let autoLabelToggle = "voiceDetail.autoLabelToggle"
        static let forgetButton = "voiceDetail.forgetButton"
        static let forgetConfirm = "voiceDetail.forgetConfirm"
        static let footnote = "voiceDetail.footnote"
        static let toast = "voiceDetail.toast"                    // WP7 addition: "Sample added" / skip reason
        static let showAllAppearances = "voiceDetail.showAllAppearances"   // WP7 addition
        static func sampleOrigin(_ i: Int) -> String { "voiceDetail.sample.\(i).origin" }      // "Named by you" …
        static func sampleRemove(_ i: Int) -> String { "voiceDetail.sample.\(i).remove" }      // context-menu item
        static let removeSampleConfirm = "voiceDetail.removeSampleConfirm"
        /// The Voice profile's "Colour" row (round 2, D4), holding `SpeakerColourPicker`.
        static let colourRow = "voiceDetail.colourRow"
        /// The voice's tags line (V11, `voice-tags.md`): the container, each chip, and "Add tag".
        static let tags = "voiceDetail.tags"
        static func tag(_ j: Int) -> String { "voiceDetail.tag.\(j)" }
        static let addTag = "voiceDetail.addTag"
        // Voice sample groups (§7). `n` is the group's 0-based position within its channel.
        static let samplesNote = "voiceDetail.samplesNote"                                      // grouping note / default note
        static func group(_ channel: String, _ n: Int) -> String { "voiceDetail.group.\(channel).\(n)" }   // "Close · 3"
        static func groupPlay(_ channel: String, _ n: Int) -> String { group(channel, n) + ".play" }
        static func groupSubtitle(_ channel: String, _ n: Int) -> String { group(channel, n) + ".subtitle" }
        static func groupLabelButton(_ channel: String, _ n: Int) -> String { group(channel, n) + ".label" }   // "Label" / "Edit"
        static func groupMacAudio(_ channel: String, _ n: Int) -> String { group(channel, n) + ".macAudio" }   // "Heard through Mac audio"
        static func ungrouped(_ channel: String) -> String { "voiceDetail.ungrouped.\(channel)" }             // "Not grouped · 2"
        enum GroupLabel { static let field = "voiceDetail.groupLabel.field"; static let save = "voiceDetail.groupLabel.save"; static let remove = "voiceDetail.groupLabel.remove"; static let cancel = "voiceDetail.groupLabel.cancel" }
        enum Edit { static let sheet = "voiceEdit.sheet"; static let nameField = "voiceEdit.nameField"; static let isMeToggle = "voiceEdit.isMeToggle"; static let saveButton = "voiceEdit.saveButton"; static let cancelButton = "voiceEdit.cancelButton" }
        enum Merge { static let sheet = "voiceMerge.sheet"; static func target(_ slug: String) -> String { "voiceMerge.target.\(slug)" }; static let confirm = "voiceMerge.confirm"; static let cancelButton = "voiceMerge.cancelButton" }
        enum AddSample { static let sheet = "voiceAddSample.sheet"; static func candidate(_ i: Int) -> String { "voiceAddSample.candidate.\(i)" }; static let cancelButton = "voiceAddSample.cancelButton"; static let emptyState = "voiceAddSample.emptyState" }
    }

    enum Settings {
        static let screen = "settings.screen"
        static let identifySpeakers = "settings.identifySpeakers"
        static let recogniseVoices = "settings.recogniseVoices"
        static let modelRow = "settings.modelRow"
        static let languageRow = "settings.languageRow"
        static let removeFillers = "settings.removeFillers"
        static let appearanceRow = "settings.appearanceRow"     // Menu picker
        static let tagIconsRow = "settings.tagIconsRow"         // Menu picker: Emoji or Symbols
        static let autoCopyRow = "settings.autoCopyRow"         // Menu picker
        static let acknowledgementsRow = "settings.acknowledgementsRow"
        static let privacyRow = "settings.privacyRow"
        static let versionRow = "settings.versionRow"
        static let footer = "settings.footer"
        static let copyMatchLogRow = "settings.copyMatchLogRow"
        static let copiedToast = "settings.copiedToast"
        static let privacyDetail = "settings.privacyDetail"
        // Redesign (F0): the iPhone root's page rows and the Mac Settings tabs.
        static let syncRow = "settings.syncRow"
        static let alwaysOnRow = "settings.alwaysOnRow"
        static let troubleshootingRow = "settings.troubleshootingRow"
        /// The iPhone root's Sharing row (value "None", "1 person", "2 people", "Receiving from Sam").
        static let sharingRow = "settings.sharingRow"
        /// A Mac Settings tab: general | recording | summaries | icloud | sharing | shortcuts | claude | updates | about.
        static func tab(_ name: String) -> String { "settings.tab.\(name)" }
    }

    /// Settings → Sharing (`sharing-ui.md` "Accessibility identifiers"): the page, Add Person and the person detail; the
    /// share sheet, markers, accepting and the recipient's screens come with M23 to M25.
    enum Sharing {
        static let section = "sharing.section"
        static let syncNeeded = "sharing.syncNeeded"
        static let openICloud = "sharing.openICloud"
        static let paused = "sharing.paused"
        static let quotaPaused = "sharing.quotaPaused"
        static let accountNotReady = "sharing.accountNotReady"
        /// A person row, in people order: label is the person's name and subtitle, value the status ("Accepted").
        static func person(_ i: Int) -> String { "sharing.person.\(i)" }
        static let addPerson = "sharing.addPerson"
        /// A sender row of "Shared with me", in sender order, and its Stop Receiving….
        static func sender(_ i: Int) -> String { "sharing.sender.\(i)" }
        static func senderLeave(_ i: Int) -> String { "sharing.sender.\(i).leave" }
        static let leaveConfirm = "sharing.leaveConfirm"
        static let pasteLink = "sharing.pasteLink"
        static let footnote = "sharing.footnote"
        static let toast = "sharing.toast"
        static let error = "sharing.error"

        /// Add Person (a sheet).
        enum AddPerson {
            static let sheet = "sharing.addPerson.sheet"
            static let name = "sharing.addPerson.name"
            static let senderName = "sharing.addPerson.senderName"
            static let create = "sharing.addPerson.create"
            static let cancel = "sharing.addPerson.cancel"
            static let error = "sharing.addPerson.error"
        }

        /// The person detail.
        enum PersonDetail {
            static let screen = "sharing.personDetail"
            static let name = "sharing.personDetail.name"
            /// "Your name as Sam sees it".
            static let senderName = "sharing.personDetail.senderName"
            /// Value: the status ("Not invited", "Invited", "Accepted", "Paused").
            static let status = "sharing.personDetail.status"
            /// The status line under it ("Waiting for Sam to accept.").
            static let statusLine = "sharing.personDetail.statusLine"
            static let invite = "sharing.personDetail.invite"
            static let preparing = "sharing.personDetail.preparing"
            static let copyLink = "sharing.personDetail.copyLink"
            static let manage = "sharing.personDetail.manage"
            /// A rule group's row (tags first, then recordings by date): value the level's title.
            static func item(_ i: Int) -> String { "sharing.personDetail.item.\(i)" }
            static func itemLevel(_ i: Int) -> String { "sharing.personDetail.item.\(i).level" }
            static let stopSharing = "sharing.personDetail.stopSharing"
            static let stopSharingConfirm = "sharing.personDetail.stopSharingConfirm"
            static let lowerConfirm = "sharing.personDetail.lowerConfirm"
            static let error = "sharing.personDetail.error"
        }

        /// Level options in a level menu.
        static func level(_ raw: String) -> String { "sharing.level.\(raw)" }

        /// The share sheet (`ShareWithSheet`, M23): one row per person in people order. A row's level menu is
        /// `sheet.person.<i>` (label the person's name, value the level's title: "Not shared" with no rule on this
        /// target); `.state` is a Mac Debug probe with the same value (a Mac menu publishes none reliably).
        static let sheet = "sharing.sheet"
        static func sheetPerson(_ i: Int) -> String { "sharing.sheet.person.\(i)" }
        static func sheetPersonState(_ i: Int) -> String { "sharing.sheet.person.\(i).state" }
        /// "Also shared through 💼 Work: …" / "Still shared through 💼 Work."
        static func sheetPersonVia(_ i: Int) -> String { "sharing.sheet.person.\(i).via" }
        /// The copy's status line ("Sent", "Waiting for Sam to accept.").
        static func sheetPersonStatus(_ i: Int) -> String { "sharing.sheet.person.\(i).status" }
        static func sheetPersonInvite(_ i: Int) -> String { "sharing.sheet.person.\(i).invite" }
        static let sheetAddPerson = "sharing.sheet.addPerson"
        static let sheetDone = "sharing.sheet.done"
        static let sheetSyncNeeded = "sharing.sheet.syncNeeded"
        static let sheetOpenICloud = "sharing.sheet.openICloud"
        static let sheetError = "sharing.sheet.error"
        /// The confirm button of a level change that takes something away ("Stop Sharing" / "Share Less").
        static let unshareConfirm = "sharing.sheet.unshareConfirm"
        /// "Remove Tag" in the untag question (the tag picker, the row menu, the transcript's tag chip).
        static let untagConfirm = "sharing.untagConfirm"

        /// Held removals (`.sharingPrompts()`).
        static let heldConfirm = "sharing.heldRemovals.confirm"
        static let heldKeep = "sharing.heldRemovals.keep"

        /// The accept sheet (`AcceptShareSheet`, M24): an invitation from the system or `TRANSCRIBE_SHARE_INVITE`.
        static let acceptSheet = "sharing.accept.sheet"
        static let acceptMessage = "sharing.accept.message"
        static let acceptButton = "sharing.accept.accept"
        static let acceptNotNow = "sharing.accept.notNow"
        /// Done on an invitation refused up front (the account's own share, or one that has ended).
        static let acceptClose = "sharing.accept.close"
        /// "Couldn't accept" with the reason ("This is your own share.").
        static let acceptError = "sharing.accept.error"
        static let acceptSpinner = "sharing.accept.spinner"
        /// After an accept: "Recordings from Sam appear under Shared with me." (at the root).
        static let acceptedToast = "sharing.accept.toast"
        /// Paste Invite Link (a sheet from Settings → Sharing).
        static let pasteSheet = "sharing.paste.sheet"
        static let pasteField = "sharing.paste.field"
        static let pasteButton = "sharing.paste.pasteButton"
        static let pasteContinue = "sharing.paste.continue"
        static let pasteCancel = "sharing.paste.cancel"
        static let pasteError = "sharing.paste.error"

        /// The fake invitation sheet (DEBUG test runs).
        static let fakeInviteSheet = "sharing.fakeInvite"
        static let fakeInviteSend = "sharing.fakeInvite.send"
        static let fakeInviteSendAndAccept = "sharing.fakeInvite.sendAndAccept"
        static let fakeInviteCancel = "sharing.fakeInvite.cancel"
    }

    /// The recipient's lists (`sharing-ui.md` "Recipient screens", M24): the iPhone's entry row and Shared with me
    /// screen, the Mac's sidebar section and list. Senders `<s>` in list order (by name); cards `<i>` counted across
    /// the senders from 0, as the `shared:<n>` launch route.
    enum SharedWithMe {
        /// The Library's entry row (iPhone): label "Shared with me" and "From Sam and Priya", value `unseen` / `seen`.
        static let entry = "library.sharedEntry"
        static let screen = "sharedWithMe.screen"
        /// iCloud gave no account (signed out, offline at launch, or still starting): "Checking iCloud…".
        static let signedOut = "sharedWithMe.signedOut"
        static func sender(_ s: Int) -> String { "sharedWithMe.sender.\(s)" }
        static func senderMenu(_ s: Int) -> String { "sharedWithMe.sender.\(s).menu" }
        static func senderLeave(_ s: Int) -> String { "sharedWithMe.sender.\(s).leave" }
        /// "Nothing shared by Sam yet."
        static func senderEmpty(_ s: Int) -> String { "sharedWithMe.sender.\(s).empty" }
        static func card(_ i: Int) -> String { "sharedWithMe.card.\(i)" }
        /// Value `new` or `seen`.
        static func cardStatus(_ i: Int) -> String { "sharedWithMe.card.\(i).status" }
        /// The level's short form ("Summary", "Transcript", "Audio") or "Update needed".
        static func cardLevel(_ i: Int) -> String { "sharedWithMe.card.\(i).level" }
        static let leaveConfirm = "sharedWithMe.leaveConfirm"
        /// "You stopped receiving recordings from Sam." and the withdrawal notices.
        static let removedToast = "sharedWithMe.removedToast"
        static let error = "sharedWithMe.error"
        /// Mac: the sidebar's "Shared with Me" section, its sender rows (value `unseen` / `seen`) and their Stop
        /// Receiving…, and the list column.
        static let macSection = "mac.sidebar.sharedSection"
        static func macSender(_ s: Int) -> String { "mac.sidebar.sender.\(s)" }
        static func macSenderLeave(_ s: Int) -> String { "mac.sidebar.sender.\(s).leave" }
        static let macList = "mac.list.shared"
        static let macListHeader = "mac.list.shared.header"
    }

    /// The shared transcript (`sharing-ui.md` "The shared transcript"; M24 shows its title, sender line and level
    /// note, M25 the rest).
    enum SharedTranscript {
        static let screen = "sharedTranscript.screen"
        static let title = "sharedTranscript.title"
        static let from = "sharedTranscript.from"
        static let levelNote = "sharedTranscript.levelNote"
        static let newerFormat = "sharedTranscript.newerFormat"
        /// The Mac's in-place notice for a copy withdrawn while on screen ("Sam stopped sharing this recording.").
        static let withdrawn = "sharedTranscript.withdrawn"
        /// The summary section (iPhone value: the notice's slug, or `summaries`); the Mac reads `summaryState`.
        static let summarySection = "sharedTranscript.summary"
        static let summaryState = "sharedTranscript.summary.state"
        /// UI-test runs only: present once the copy's eligibility has been worked out (until then Summarise is never
        /// offered), so a test checks that Summarise is absent only after it could have appeared.
        static let summaryChecked = "sharedTranscript.summary.checked"
        /// The recipient's own summary (open) and the sender's (collapsed under it, or open alone); each's overview.
        static let summaryOwn = "sharedTranscript.summary.own"
        static let summarySender = "sharedTranscript.summary.sender"
        /// The sender's summary's header ("Sam's summary"), a button that opens and closes it below the own one.
        static let summarySenderToggle = "sharedTranscript.summary.senderToggle"
        /// The provenance line under the recipient's own summary, and under the sender's (label "Made by … on …").
        static let summaryOwnMadeBy = "sharedTranscript.summary.own.madeBy"
        static let summarySenderMadeBy = "sharedTranscript.summary.sender.madeBy"
        /// "Check important details in the transcript." at the end of the summaries.
        static let summaryCheckDetails = "sharedTranscript.summary.checkDetails"
        /// The quiet line when there is no summary to read, or why Summarise is not offered (value: its slug,
        /// `SharedSummaryPresentation.Notice`: "pending", "noSummary", "syncPaused", …).
        static let summariseNote = "sharedTranscript.summariseNote"
        /// UI-test runs only: whether the screen holds a chat and shows its panel (value `chat open`, `chat closed`,
        /// `noChat closed`, …), so a test sees the chat dropped when the copy is lowered below the transcript.
        static let chatProbe = "sharedTranscript.chatProbe"
        static let summarise = "sharedTranscript.summarise"
        static let summarising = "sharedTranscript.summarising"
        static let moreButton = "sharedTranscript.moreButton"
        enum Menu {
            static let find = "sharedTranscript.menu.find"
            static let hideFillers = "sharedTranscript.menu.hideFillers"
            static let summariseAgain = "sharedTranscript.menu.summariseAgain"
            static let chat = "sharedTranscript.menu.chat"
            static let leave = "sharedTranscript.menu.leave"
            static let leaveConfirm = "sharedTranscript.menu.leaveConfirm"
        }
    }

    /// Settings → Summaries (the iPhone root's section, the Mac's tab; `summaries-ui.md`).
    enum Summaries {
        static let section = "settings.summaries.section"
        /// "Summarise recordings automatically".
        static let auto = "settings.summaries.auto"
        /// The iPhone root's Models row: label holds its value ("qwen3:14b on MacBook Pro", "No model ready"); it opens
        /// the Models page.
        static let model = "settings.summaries.model"
        static let footnote = "settings.summaries.footnote"
        // The model list card (`model-providers.md` §8). `i` is the row's 0-based place in the list.
        static let models = "settings.summaries.models"
        /// A row: label = its title ("1. qwen3:14b") and subtitle, value = its status. On the Mac, dragging it reorders.
        static func modelRow(_ i: Int) -> String { "settings.summaries.modelRow.\(i)" }
        /// A row's grip (the Mac; hidden from VoiceOver, which moves rows with the row's actions).
        static func modelGrip(_ i: Int) -> String { "settings.summaries.modelGrip.\(i)" }
        static func modelMenu(_ i: Int) -> String { "settings.summaries.modelMenu.\(i)" }
        static func moveTop(_ i: Int) -> String { "settings.summaries.moveTop.\(i)" }
        static func moveUp(_ i: Int) -> String { "settings.summaries.moveUp.\(i)" }
        static func moveDown(_ i: Int) -> String { "settings.summaries.moveDown.\(i)" }
        static func remove(_ i: Int) -> String { "settings.summaries.remove.\(i)" }
        /// The row menu's "Open {App} When Needed".
        static func openWhenNeeded(_ i: Int) -> String { "settings.summaries.openWhenNeeded.\(i)" }
        /// A row's trailing "Open {App}".
        static func openServerApp(_ i: Int) -> String { "settings.summaries.openServerApp.\(i)" }
        static let emptyList = "settings.summaries.emptyList"
        static let addModel = "settings.summaries.addModel"
        /// The Add Model menu's items, top first (removed rows, found models, apps), `i` 0-based.
        static func addModelOption(_ i: Int) -> String { "settings.summaries.addModelOption.\(i)" }
        static let addNothing = "settings.summaries.addNothing"
        /// "Add a Server Address…" and its sheet (the Mac).
        static let addServer = "settings.summaries.addServer"
        static let addServerSheet = "settings.summaries.addServerSheet"
        static let serverAddressField = "settings.summaries.serverAddressField"
        static let serverAddressError = "settings.summaries.serverAddressError"
        static let addServerConfirm = "settings.summaries.addServerConfirm"
        static let addServerCancel = "settings.summaries.addServerCancel"
        // The notes under the card.
        static let removedNote = "settings.summaries.removedNote"
        static let listNote = "settings.summaries.listNote"
        static let syncOffNote = "settings.summaries.syncOffNote"
        static let serverNote = "settings.summaries.serverNote"
        static let listLoading = "settings.summaries.listLoading"
        static let listFull = "settings.summaries.listFull"
        /// The Mac's row order for the UI tests (`macStateProbe`): "key on device; …", top first.
        static let order = "settings.summaries.order"
        // The wait (D10): "If a preferred model isn't ready", its menu items (`WaitChoice.id`: useNext, 5, 15, 30, 60,
        // custom), the custom minutes field, its hint and the footnote.
        static let waitChoice = "settings.summaries.waitChoice"
        static func waitOption(_ id: String) -> String { "settings.summaries.waitOption.\(id)" }
        static let waitMinutes = "settings.summaries.waitMinutes"
        static let waitHint = "settings.summaries.waitHint"
        static let waitFootnote = "settings.summaries.waitFootnote"
        /// The iPhone's Done above the number pad.
        static let waitDone = "settings.summaries.waitDone"
        // The summary instructions (D25): the row (on the iPhone it opens the page), the Mac's sheet and the editor.
        static let instructionsRow = "settings.summaries.instructionsRow"
        /// The Mac's Edit… beside it.
        static let instructionsEdit = "settings.summaries.instructionsEdit"
        static let instructionsSheet = "settings.summaries.instructionsSheet"
        static let instructionsEditor = "settings.summaries.instructionsEditor"
        static let instructionsCount = "settings.summaries.instructionsCount"
        static let instructionsLineHint = "settings.summaries.instructionsLineHint"
        static let instructionsReset = "settings.summaries.instructionsReset"
        static let instructionsSave = "settings.summaries.instructionsSave"
        static let instructionsCancel = "settings.summaries.instructionsCancel"
        // The iPhone's pages (`SettingsPages`): Models and Summary instructions.
        static let modelsPage = "settings.summaries.modelsPage"
        static let instructionsPage = "settings.summaries.instructionsPage"
        /// "Open {App} when Transcribe needs it?" on the Mac's main window (D23) and its two buttons.
        static let openAppQuestion = "summaries.openAppQuestion"
        static let openAppAllow = "summaries.openAppQuestion.open"
        static let openAppDeny = "summaries.openAppQuestion.dontOpen"
    }

    /// Settings → Recording (Mac only): what New Recording captures.
    enum RecordingSource {
        static let section = "settings.recording.section"
        static let picker = "settings.recording.source"
        static func option(_ raw: String) -> String { "settings.recording.source.\(raw)" }   // microphone | both | macAudio
        static let footnote = "settings.recording.footnote"
    }

    /// The Mac audio explainer, shown once before the first recording of Mac audio.
    enum MacAudioExplainer {
        static let sheet = "macAudioExplainer.sheet"
        static let continueButton = "macAudioExplainer.continue"
        static let cancel = "macAudioExplainer.cancel"
        /// Records the microphone and makes it the default (redesign, F0).
        static let microphoneOnly = "macAudioExplainer.microphoneOnly"
    }

    /// "Sync with iCloud" (§8.6): the Settings section, the leave dialog, and the account and mass-delete sheets.
    enum Sync {
        static let section = "settings.sync.section"
        static let master = "settings.sync.master"
        static let explanation = "settings.sync.explanation"
        static let status = "settings.sync.status"
        static let now = "settings.sync.now"
        static let removeCloud = "settings.sync.removeCloud"
        static let removeCloudConfirm = "settings.sync.removeCloudConfirm"
        static let review = "settings.sync.review"          // reopens the account-change or mass-delete question
        static let audio = "settings.sync.audio"            // the Sync audio switch
        static let audioStatus = "settings.sync.audioStatus" // label = value = the audio status line
        static let audioNow = "settings.sync.audioNow"      // Sync Audio Now
        static let quotaAudio = "settings.sync.quotaAudio"  // "Synced audio uses about …" under the quota pause
        static let downloadAudioFirst = "settings.sync.downloadAudioFirst" // button in the remove and leave dialogs
        static let audioIntro = "library.audioIntro"        // the one-time "Audio now syncs with iCloud" card
        static let audioIntroTurnOff = "library.audioIntro.turnOff"
        static let audioIntroOK = "library.audioIntro.ok"
        enum Leave {
            static let keep = "sync.leave.keep"
            static let remove = "sync.leave.remove"
            static let cancel = "sync.leave.cancel"
        }
        enum Account {
            static let sheet = "sync.account.sheet"
            static let merge = "sync.account.merge"
            static let keepPaused = "sync.account.keepPaused"
        }
        enum MassDelete {
            static let sheet = "sync.massDelete.sheet"
            static let confirm = "sync.massDelete.confirm"
            static let restore = "sync.massDelete.restore"
        }
    }

    /// "Let Claude read transcripts" (Mac only): Settings → Claude.
    enum Claude {
        static let section = "settings.claude.section"
        static let master = "settings.claude.master"
        static let explanation = "settings.claude.explanation"
        static let allowNote = "settings.claude.allowNote"
        static let status = "settings.claude.status"
        static let addCode = "settings.claude.addCode"
        static let addDesktop = "settings.claude.addDesktop"
        static let copyDesktopConfig = "settings.claude.copyDesktopConfig"
        static let copiedToast = "settings.claude.copiedToast"
        static let desktopHelp = "settings.claude.desktopHelp"
        static let problem = "settings.claude.problem"
        static let moveWarning = "settings.claude.moveWarning"
        static let removeHelp = "settings.claude.removeHelp"
        /// The Allowed apps card, and its line when no app is allowed yet.
        static let allowedApps = "settings.claude.allowedApps"
        static let noAllowedApps = "settings.claude.noAllowedApps"
        static let removeConfirm = "settings.claude.removeConfirm"
        /// One allowed app (by client id) and its Remove button.
        static func allowedApp(_ clientID: String) -> String { "settings.claude.allowed.\(clientID)" }
        static func removeApp(_ clientID: String) -> String { "settings.claude.allowed.\(clientID).remove" }
        /// A request waiting in Settings (by client id): the row (its text holds the code), Allow and Don't Allow.
        static func request(_ clientID: String) -> String { "settings.claude.request.\(clientID)" }
        static func requestAllow(_ clientID: String) -> String { "settings.claude.request.\(clientID).allow" }
        static func requestDeny(_ clientID: String) -> String { "settings.claude.request.\(clientID).deny" }
        /// The same request as an alert on the main window.
        static let alertAllow = "claude.pairingAlert.allow"
        static let alertDeny = "claude.pairingAlert.deny"
    }

    /// Software updates (Mac only): Settings → Updates.
    enum Updates {
        static let section = "settings.updates.section"
        static let automatic = "settings.updates.automatic"
        static let checkNow = "settings.updates.checkNow"
        static let note = "settings.updates.note"
    }

    /// Settings → Shortcuts (Mac only). `a` is a `ShortcutAction` raw value.
    enum Shortcuts {
        static let section = "settings.shortcuts.section"
        static func recorder(_ a: String) -> String { "settings.shortcuts.\(a).recorder" }
        static func clear(_ a: String) -> String { "settings.shortcuts.\(a).clear" }
        static func status(_ a: String) -> String { "settings.shortcuts.\(a).status" }
        static let reset = "settings.shortcuts.reset"
        static let problem = "settings.shortcuts.problem"
        static let accessibility = "settings.shortcuts.accessibility"
        static let inputMonitoring = "settings.shortcuts.inputMonitoring"
        static let pasteGuide = "settings.shortcuts.pasteGuide"
        static let pasteOpenSettings = "settings.shortcuts.pasteGuide.openSettings"
        static let pasteShowInFinder = "settings.shortcuts.pasteGuide.showInFinder"
        static let pasteStatus = "settings.shortcuts.pasteGuide.status"
        static let pasteRelaunch = "settings.shortcuts.pasteGuide.relaunch"
        static let pasteDone = "settings.shortcuts.pasteGuide.done"
        static let clipboard = "settings.shortcuts.clipboard"
        static let clipboardNote = "settings.shortcuts.clipboardNote"
        static let note = "settings.shortcuts.note"
        static let keyboardNote = "settings.shortcuts.keyboardNote"
        static let privacy = "settings.shortcuts.privacy"
    }

    /// The dictation word list (Mac only): the correction panel behind Edit → Copy Last Dictation…, its consent, and
    /// the list in Settings → Shortcuts (rows by position in the list).
    enum DictationWords {
        static let panel = "dictationWords.panel"
        static let panelText = "dictationWords.panel.text"
        static let panelHint = "dictationWords.panel.hint"
        static let panelCopy = "dictationWords.panel.copy"
        static let panelCancel = "dictationWords.panel.cancel"
        static let consent = "dictationWords.consent"
        static let consentLearn = "dictationWords.consent.learn"
        static let consentNotNow = "dictationWords.consent.notNow"
        static let learnToggle = "settings.dictationWords.learn"
        static func word(_ i: Int) -> String { "settings.dictationWords.word.\(i)" }
        static func delete(_ i: Int) -> String { "settings.dictationWords.word.\(i).delete" }
        static let addField = "settings.dictationWords.addField"
        static let addButton = "settings.dictationWords.add"
        static let problem = "settings.dictationWords.problem"
        static let footer = "settings.dictationWords.footer"
    }

    /// The dictation HUD (Mac only).
    enum Dictation {
        static let hud = "dictation.hud"
        static let hudTitle = "dictation.hud.title"
        static let hudDetail = "dictation.hud.detail"
        /// DEBUG, simulated shortcuts only: a hidden element whose value is the text the last dictation delivered.
        static let lastDelivered = "dictation.lastDelivered"
        /// DEBUG, simulated shortcuts only: a hidden element whose value is the HUD title of the last dictation's
        /// outcome ("Cancelled", "Copied — press ⌘V"), kept after the notice hides; empty before the first.
        static let lastOutcome = "dictation.lastOutcome"
    }

    enum ModelSettings {
        static let screen = "modelSettings.screen"
        static let speechRow = "modelSettings.speechRow"
        static let speakersRow = "modelSettings.speakersRow"
        static let status = "modelSettings.status"
        static let downloadButton = "modelSettings.downloadButton"
        static let removeButton = "modelSettings.removeButton"
        static let removeConfirm = "modelSettings.removeConfirm"
        static let cellularConfirm = "modelSettings.cellularConfirm"   // WP7 addition
    }

    /// The setup status (`SetupStatusView`): one prefix per place it shows, so ids stay unique when the Mac's
    /// Settings and main windows are open together.
    enum Setup {
        static let library = "library.setup"
        static let modelSettings = "modelSettings.setup"
        static let processing = "processing.setup"

        static func id(_ prefix: String, _ part: Part) -> String { "\(prefix).\(part.rawValue)" }

        enum Part: String {
            case headline, step, progress, timeLeft, typicalTime, onceNote, keepOpenNote, recordNote, waitingNote,
                 resumedNote, pausedNote
        }
    }

    enum Language {
        static let screen = "language.screen"
        static func option(_ code: String) -> String { "language.option.\(code)" }  // "auto" for automatic
    }

    /// Always-on listening: Settings → Always-on, the consent sheet, the Library pill (iPhone), the panel (an iPhone
    /// sheet, a Mac popover from the sidebar chip) and the toast after a save.
    enum AlwaysOn {
        static let settingsSection = "alwaysOn.settings.section"
        static let settingsToggle = "alwaysOn.settings.toggle"
        static let settingsStatus = "alwaysOn.settings.status"          // value = the status line; label = it and the note
        static let settingsFootnote = "alwaysOn.settings.footnote"      // the on / off footnote
        static let settingsUnavailable = "alwaysOn.settings.unavailable" // why it can't run here
        static let settingsNotificationsOff = "alwaysOn.settings.notificationsOff" // iPhone, notifications denied
        static let consentSheet = "alwaysOn.consentSheet"
        static let consentTurnOn = "alwaysOn.consent.turnOn"
        static let consentNotNow = "alwaysOn.consent.notNow"
        static let pill = "alwaysOn.pill"                               // label = the status line
        static let panel = "alwaysOn.panel"
        static let panelStatus = "alwaysOn.panel.status"                // value = the status line; label = it and the note
        static let panelClose = "alwaysOn.panel.close"                  // iPhone only
        static let panelUnavailable = "alwaysOn.panel.unavailable"
        static let save5 = "alwaysOn.panel.save5"
        static let save15 = "alwaysOn.panel.save15"
        static let save60 = "alwaysOn.panel.save60"
        static let saveAll = "alwaysOn.panel.saveAll"                   // "All 7 min"
        static let customMinutes = "alwaysOn.panel.customMinutes"       // the "Last N min" field
        static let saveCustom = "alwaysOn.panel.saveCustom"             // its Save button
        static let customHint = "alwaysOn.panel.customHint"             // why what was typed can't be saved
        static let keepGoing = "alwaysOn.panel.keepGoing"
        static let keepGoingFootnote = "alwaysOn.panel.keepGoingFootnote"
        static let backgroundFootnote = "alwaysOn.panel.backgroundFootnote" // iPhone only
        static let turnOff = "alwaysOn.panel.turnOff"
        static let toast = "alwaysOn.toast"                             // label = value = the toast's text
        static let toastOpen = "alwaysOn.toast.open"
        static let toastDelete = "alwaysOn.toast.delete"
        /// "Nothing to save yet": the panel's line while the buffer holds under 3 s, and the text inside that toast
        /// (whose container is still `toast`).
        static let nothingToSave = "alwaysOn.nothingToSave"

        /// The save button for a choice: Last 5 min, Last 15 min, Last hour, or All N min (plain values: the UI tests
        /// compile this file without TranscribeKit).
        static func save(minutes: Int, all: Bool) -> String {
            if all { return saveAll }
            switch minutes {
            case 5: return save5
            case 15: return save15
            default: return save60
            }
        }
    }

    /// The Mac's prompt when another app starts a call (`CallPromptView`).
    enum CallPrompt {
        static let panel = "callPrompt.panel"
        static let title = "callPrompt.title"
        static let body = "callPrompt.body"
        static let name = "callPrompt.name"
        static let notNow = "callPrompt.notNow"
        static let record = "callPrompt.record"
        /// When a recorded call ends.
        static let keepRecording = "callPrompt.keepRecording"
        static let stopRecording = "callPrompt.stopRecording"
        /// Settings → Recording → Calls: "Ask to record calls" and its footnote.
        static let setting = "settings.recording.askToRecordCalls"
        static let footnote = "settings.recording.callsFootnote"
    }

    /// The Mac app's own screens. Recording rows on the Mac reuse `Library.card(i)`.
    enum Mac {
        static let main = "screen.mac.main"
        static let sidebarAll = "mac.sidebar.all"
        /// Retired in round 2 (favourites removed): nothing carries it; tests check it stays gone.
        static let sidebarFavourites = "mac.sidebar.favourites"
        static let sidebarVoices = "mac.sidebar.voices"
        static let sidebarFooter = "mac.sidebar.footer"
        /// "Update available · 0.3.1" above the footer while an update waits (D23).
        static let sidebarUpdate = "mac.sidebar.update"
        /// "Shortcuts need permission", below the update reminder.
        static let sidebarShortcuts = "mac.sidebar.shortcuts"
        /// The always-on chip above the privacy line while the setting is on; a click opens the panel in a popover.
        static let sidebarAlwaysOn = "mac.sidebar.alwaysOn"
        static let recordingList = "mac.list.recordings"
        static let voiceList = "mac.list.voices"
        static let detailEmpty = "mac.detail.empty"
        /// The record button on a Mac that cannot record Mac audio (no source menu).
        static let toolbarRecord = "mac.toolbar.record"
        /// The toolbar record control: a click records with the current source; touch and hold (or the chevron) opens the
        /// source menu. Its accessibility value is the source.
        static let toolbarRecordSourceMenu = "mac.toolbar.record.sourceMenu"
        /// The record control's chevron: the same menu on a click.
        static let toolbarRecordMenu = "mac.toolbar.record.menu"
        static func toolbarRecordSource(_ raw: String) -> String { "mac.toolbar.record.source.\(raw)" }
        /// The menu bar item (`MacMenuBarLabel`).
        static let menuBarItem = "mac.menuBar.item"
        static let toolbarRecordingPill = "mac.toolbar.recordingPill"
        static let recordingWindow = "mac.recordingWindow"
        static let recordingSearch = "mac.list.recordings.search"
        static let recordingSearchClear = "mac.list.recordings.searchClear"
        static let voiceSearch = "mac.list.voices.search"
        // Redesign (F0): the Settings row and the stop button, the list header, sidebar Tags and the Mac audio notice.
        /// The "Settings" row at the foot of the sidebar (round 2, D6; the toolbar gear before).
        static let settingsButton = "mac.settingsButton"
        static let toolbarStop = "mac.toolbar.stop"
        static let listHeader = "mac.list.header"
        static let sidebarTags = "mac.sidebar.tags"
        static let sidebarNewTag = "mac.sidebar.newTag"
        static func sidebarTag(_ i: Int) -> String { "mac.sidebar.tag.\(i)" }
        static func sidebarTagRename(_ i: Int) -> String { "mac.sidebar.tag.\(i).rename" }
        /// A sidebar tag's Change Emoji… (round 2): `TagEmojiPicker` in a popover.
        static func sidebarTagEmoji(_ i: Int) -> String { "mac.sidebar.tag.\(i).emoji" }
        static func sidebarTagDelete(_ i: Int) -> String { "mac.sidebar.tag.\(i).delete" }
        /// A sidebar tag's "Share…" (M23); a shared tag's row has the value "Shared" and `.shared`, a Debug probe with
        /// the same value.
        static func sidebarTagShare(_ i: Int) -> String { "mac.sidebar.tag.\(i).share" }
        static func sidebarTagShared(_ i: Int) -> String { "mac.sidebar.tag.\(i).shared" }
        static let tagDeleteConfirm = "mac.sidebar.tagDelete.confirm"
        static let tagDeleteCancel = "mac.sidebar.tagDelete.cancel"
        /// "Mac audio needs a one-time OK", after a background start fell back to the microphone.
        static let sidebarMacAudioNote = "mac.sidebar.macAudioNote"
        /// View → Show Chat / Hide Chat (⌘J).
        static let menuChat = "mac.menuChat"
    }

    /// The tag picker and its rename / merge / delete flows (redesign, F0). `i` is the option's row index.
    enum Tags {
        static let sheet = "tags.sheet"
        static let field = "tags.field"
        static let create = "tags.create"
        static func option(_ i: Int) -> String { "tags.option.\(i)" }
        static func optionRename(_ i: Int) -> String { "tags.option.\(i).rename" }
        static func optionDelete(_ i: Int) -> String { "tags.option.\(i).delete" }
        /// Manage mode's "Share…" (context menu and swipe; M23). A shared tag's row reads ", shared" in its value.
        static func optionShare(_ i: Int) -> String { "tags.option.\(i).share" }
        static let done = "tags.done"
        static let emptyState = "tags.emptyState"
        static let renameField = "tags.renameField"
        static let renameSave = "tags.renameSave"
        static let mergeConfirm = "tags.mergeConfirm"
        static let deleteConfirm = "tags.deleteConfirm"
        // Round 2 (D2): tag emoji.
        /// The emoji button on the "Create “X”" row (opens the emoji picker for the new tag; label = its emoji).
        static let createEmoji = "tags.create.emoji"
        /// A tag row's "Change Emoji…" (context menu, iPhone swipe action).
        static func optionEmoji(_ i: Int) -> String { "tags.option.\(i).emoji" }
        /// `TagEmojiPicker`: the whole picker, its type-or-paste field, "Default" and each suggested emoji (`i` counts
        /// across `TagName.suggestions`, group by group).
        static let emojiPicker = "tags.emojiPicker"
        static let emojiField = "tags.emojiPicker.field"
        static let emojiDefault = "tags.emojiPicker.default"
        static func emojiOption(_ i: Int) -> String { "tags.emojiPicker.option.\(i)" }
        /// The sheet (iPhone) or popover (Mac) the emoji picker comes in, and its Done.
        static let emojiDone = "tags.emojiPicker.done"
    }

    /// `SpeakerColourPicker` (round 2, D4): one swatch per palette slot (0 to 11; label = the colour's name).
    enum SpeakerColours {
        static let picker = "speakerColour.picker"
        static func swatch(_ slot: Int) -> String { "speakerColour.swatch.\(slot)" }
    }

    enum Attributions {
        static let screen = "attributions.screen"
        static func entry(_ id: String) -> String { "attributions.entry.\(id)" }    // parakeet | community-1 | fluidaudio
        static func link(_ id: String) -> String { "attributions.entry.\(id).link" }                 // WP7 addition
        static func licenceToggle(_ id: String) -> String { "attributions.entry.\(id).licenceToggle" } // WP7 addition
    }
}

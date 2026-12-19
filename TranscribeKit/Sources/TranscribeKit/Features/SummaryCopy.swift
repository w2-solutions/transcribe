import Foundation
import TranscribeCore

/// Every string of summaries and chat (`summaries-ui.md` "Wording"): the Summary section, its statuses, the menus, the
/// chat panel and Settings → Summaries. The one home of these strings; the views never spell one out. Strings that
/// name the device take it from `platform` ("this iPhone", "this Mac"); the waits and the provenance line, which name
/// another device, are `DeviceCopy`'s (`summaryWait`, `summaryMadeOn`). Mac buttons and menu items are in title case.
public struct SummaryCopy: Sendable, Equatable {
    public var platform: DevicePlatform

    public init(platform: DevicePlatform = .current) {
        self.platform = platform
    }

    private var noun: String { platform.noun }
    private var isMac: Bool { platform == .mac }

    // MARK: The section

    public static let sectionTitle = "Summary"
    /// The header's status while this device makes the summary again.
    public static let updating = "Updating…"
    /// The header's status while the summary is stale and a remake is coming.
    public static let willUpdate = "Will update"
    public static let keyPoints = "Key points"
    public static let decisions = "Decisions"
    /// The heading over tasks no one owns, after the people's.
    public static let unassigned = "Unassigned"
    #if os(macOS)
    public static let collapseAll = "Collapse All"
    public static let expandAll = "Expand All"
    #else
    public static let collapseAll = "Collapse all"
    public static let expandAll = "Expand all"
    #endif
    public static let actionItems = "Action items"
    /// After an action item's text, in secondary: " — Karan".
    public static func owner(_ name: String) -> String { " — \(name)" }
    public static let partialNote = "Part of this conversation couldn’t be summarised."
    /// The provenance line's second sentence, after "Made on this Mac." (`DeviceCopy.summaryMadeOn`).
    public static let checkDetails = " Check important details in the transcript."
    /// The line under an expanded summary (and one shown whole), in the section's footer.
    public static let checkDetailsLine = "Check important details in the transcript."
    /// The provenance line (Liam, 2026-12-11): the exact model, then where it was made ("qwen3:14b · this Mac").
    public static func provenance(model: String, place: String) -> String { "\(model) · \(place)" }
    /// The provenance line's menu, and ⋯'s submenu with two ready models or more.
    public var summariseAgainWith: String { isMac ? "Summarise Again With" : "Summarise again with" }
    /// VoiceOver hint of the provenance line when it is a menu.
    public static let provenanceMenuHint = "Makes the summary again with a model you choose."
    /// "Summarise again with" a model whose row was not ready when the job was picked: nothing else ran.
    public static func pinNotReady(_ model: String) -> String { "\(model) isn’t ready. Pick another model or try again." }
    /// The control under a collapsed summary, and its match at the end of an expanded one.
    public var showMore: String { isMac ? "Show More" : "Show more" }
    public var showLess: String { isMac ? "Show Less" : "Show less" }

    /// What a collapsed summary hides, beside Show more: "4 key points · 1 decision · 2 action items", only the kinds
    /// it has; nil when it has no list (Show more alone: only the overview continues).
    public static func hiddenParts(keyPoints: Int, decisions: Int, actionItems: Int) -> String? {
        let parts = partNames(keyPoints: keyPoints, decisions: decisions, actionItems: actionItems)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The same for VoiceOver, as the Show more button's hint: "Shows 4 key points, 1 decision and 2 action items."
    public static func hiddenPartsSpoken(keyPoints: Int, decisions: Int, actionItems: Int) -> String? {
        let parts = partNames(keyPoints: keyPoints, decisions: decisions, actionItems: actionItems)
        guard let last = parts.last else { return nil }
        let list = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return "Shows \(list)."
    }

    private static func partNames(keyPoints: Int, decisions: Int, actionItems: Int) -> [String] {
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n > 0 ? "\(n) \(n == 1 ? one : many)" : nil }
        return [count(keyPoints, "key point", "key points"), count(decisions, "decision", "decisions"),
                count(actionItems, "action item", "action items")].compactMap { $0 }
    }

    /// VoiceOver hint of a key point with details under it, while they are hidden: "Shows 3 details."
    public static func pointDetailsHint(_ count: Int) -> String {
        count == 1 ? "Shows 1 detail." : "Shows \(count) details."
    }

    /// VoiceOver hint of a closed group: a key point's details ("Shows 3 details.") or an action topic's tasks
    /// ("Shows 2 action items.").
    public static func groupHint(_ count: Int, actions: Bool) -> String {
        guard actions else { return pointDetailsHint(count) }
        return count == 1 ? "Shows 1 action item." : "Shows \(count) action items."
    }

    /// VoiceOver value of the section's Show more / Show less control (and the shared sender's toggle).
    public static let collapsed = "Collapsed"
    public static let expanded = "Expanded"
    /// VoiceOver label of a Library row's line 2 when it is the summary's overview (O1), as a keyword excerpt's is
    /// "Match: …".
    public static func rowOverview(_ overview: String) -> String { "Summary: \(overview)" }

    // MARK: Statuses without a summary

    public static let tooShort = "Too short to summarise."
    public static let newer = "Update Transcribe to read this summary."
    public static let unreadable = "This summary can’t be read."
    public static let off = "Automatic summaries are off."

    /// "Summarising…", or "Summarising… part 2 of 5" while the summariser reads one part of several.
    public static func summarising(_ progress: ChunkedSummariser.Progress) -> String {
        if case .reading(let part, let of) = progress, of > 1 { return "Summarising… part \(part) of \(of)" }
        return "Summarising…"
    }

    /// Why this device's job waits.
    public func hold(_ hold: SummaryHold) -> String {
        switch hold {
        case .busy, .inLine: "The summary will be made in a moment."
        case .lowPower: "The summary waits while Low Power Mode is on."
        case .hot: "The summary waits until your \(noun) cools down."
        case .namesChanging: "The summary will update in a moment."
        case .inFrontOnly: "The summary is made while Transcribe is open."
        }
    }

    /// Why this device cannot make the summary now, when no other device will (`SummaryStatus.notHere`). Only
    /// `appleIntelligenceOff` and `modelNotReady` reach the section; the others have a fallback line.
    public func notHere(_ reason: LanguageUnavailableReason) -> String {
        switch reason {
        case .appleIntelligenceOff:
            isMac ? "Turn on Apple Intelligence in System Settings to make summaries on this Mac."
                : "Turn on Apple Intelligence in Settings to make summaries on this \(noun)."
        case .modelNotReady: "Apple Intelligence is still getting ready on this \(noun). Summaries start when it’s done."
        case .deviceNotEligible: "This \(noun) can’t make summaries."
        case .notSetUp: Self.notSetUp
        case .serverNotRunning: "The model server on this Mac isn’t running. Summaries start when it is."
        case .modelNotDownloaded: "The model server on this Mac doesn’t have this model. Summaries start when it does."
        case .notLoaded: "The model isn’t loaded in LM Studio. Summaries start when it is."
        case .notOnThisMac: "This is a cloud model that doesn’t run on this Mac, so Transcribe doesn’t use it."
        case .addressRefused: "The model server’s address isn’t on this Mac, so Transcribe doesn’t use it."
        case .unsupportedLanguage: Self.declinedLanguage
        case .keyRejected: Self.claudeKeyRejected
        case .outOfCredit: Self.claudeOutOfCredit
        }
    }

    /// Any row's model may have declined (`model-providers.md` §8), not only the on-device one.
    public static let declinedRefused = "The model wouldn’t summarise this conversation."
    public static let declinedLanguage = "Summaries aren’t available in this recording’s language."
    public static let failedLine = "Couldn’t make a summary."

    /// A declined summary's line: the model refused (or its guardrails stopped it), or the language is not supported.
    public static func declined(_ reason: RecordingSummary.DeclineReason?) -> String {
        reason == .language ? declinedLanguage : declinedRefused
    }

    /// A transient failure's line (the job tries again later by itself).
    public static func failed(_ failure: SummaryFailure) -> String {
        switch failure {
        case .model, .unknown: failedLine
        }
    }

    /// The section's buttons, drawn in ink like "Add tag".
    public var tryAgain: String { isMac ? "Try Again" : "Try again" }
    public static let summarise = "Summarise"

    // MARK: Menus, Copy and the toast

    public var summariseAgain: String { isMac ? "Summarise Again" : "Summarise again" }
    public var chatAboutThisRecording: String { isMac ? "Chat About This Recording" : "Chat about this recording" }
    public var copySummary: String { isMac ? "Copy Summary" : "Copy summary" }
    public static let summaryCopied = "Summary copied"
    /// The Mac toolbar item and its help.
    public static let chatToolbar = "Chat"
    public static let chatToolbarHelp = "Chat about this recording (⌘J)"
    /// The pane header's Chat while the side panel is open.
    public static let chatToolbarHideHelp = "Hide chat (⌘J)"
    /// The Mac side panel's × (2026-12-18).
    public static let closeChat = "Close Chat"
    public static let closeChatHelp = "Close chat (Esc)"
    /// The Mac's View menu.
    public static let showChat = "Show Chat"
    public static let hideChat = "Hide Chat"

    // MARK: Chat

    public static let chatTitle = "Chat"
    public static let chatPrompt = "Ask about this conversation"
    public static let send = "Send"
    public static let stop = "Stop"
    public var newChat: String { isMac ? "New Chat" : "New chat" }
    public static let done = "Done"
    /// The note at the top of an empty chat.
    public var chatNote: String { "Answers are made on this \(noun) from this transcript. Chats aren’t saved." }
    /// The two suggestions of an empty chat.
    public static let suggestions = ["What was decided?", "Who agreed to do what?"]
    public static let notSetUp = "This model isn’t set up yet."

    // MARK: Claude (`claude-summaries.md`)

    public static let claudeKeyRejected = "Anthropic didn’t accept your Claude API key. Change it in Settings → Models."
    public static let claudeOutOfCredit =
        "Your Claude API credit has run out. Summaries with Claude start again when it comes back."
    /// A Claude row's status.
    public static let claudeKeyRejectedShort = "Key not accepted"
    public static let claudeOutOfCreditShort = "Out of credit"
    public static let claudeNoKeyShort = "No API key on this device yet"
    /// Add Model's section heading and its setup item.
    public static let claudeSection = "Claude"
    public static let claudeAddKey = "Add Your Claude API Key…"
    /// What a Claude row sends, under the list (shown while any Claude row is listed).
    public static let claudeNote = "Claude models run at Anthropic, not on your devices. Transcribe sends them the "
        + "transcript text with speaker names and your summary instructions, never audio or voice data. They’re paid "
        + "from the Console organisation your key belongs to."
    /// Settings → Summaries → Claude API key.
    public static let claudeKeyTitle = "Claude API key"
    public static let claudeKeyNone = "Not added"
    public static let claudeKeyChecking = "Checking…"
    public static func claudeKeySaved(_ hint: String) -> String { "Added · \(hint)" }
    public static let claudeChangeKey = "Change Key…"
    public static let claudeRemoveKey = "Remove Key"
    public static let claudeRemoveKeyMessage =
        "The key is removed from this device and, through iCloud Keychain, from your other devices. Claude rows stay "
        + "in your list and wait for a key."
    /// The key sheet.
    public static let claudeKeySheetTitle = "Claude API Key"
    public static let claudeKeyField = "sk-ant-…"
    public static let claudeKeyExplanation =
        "Paste an API key from console.anthropic.com. If your Claude plan includes monthly API credit, link it to that "
        + "key’s Console organisation in claude.ai Settings → Billing; summaries then use that credit first. The key is "
        + "kept in your iCloud Keychain, so your other devices get it too."
    public static let claudeKeySave = "Save"
    public static let claudeKeyMalformed = "That doesn’t look like a Claude API key. It starts with sk-ant-."
    public static let claudeKeyRefused = "Anthropic didn’t accept that key."
    public static let claudeKeyOffline = "Couldn’t reach Anthropic. Check your connection and try again."
    public static let claudeKeyNotKept = "The key couldn’t be saved in your Keychain."

    public static func claudeKeyError(_ error: HostedKeyError) -> String {
        switch error {
        case .malformed: claudeKeyMalformed
        case .rejected: claudeKeyRefused
        case .offline: claudeKeyOffline
        case .couldNotSave: claudeKeyNotKept
        }
    }

    public static func claudeKeyStatus(_ state: HostedKeyState, hint: String?) -> String {
        switch state {
        case .none: claudeKeyNone
        case .checking: claudeKeyChecking
        case .valid: claudeKeySaved(hint ?? "")
        case .rejected: claudeKeyRejectedShort
        case .outOfCredit: claudeOutOfCreditShort
        }
    }

    /// The model for tags and spaces (per device).
    public static let smallJobsTitle = "Model for tags and spaces"
    public static let smallJobsSame = "Same as summaries"
    public static let smallJobsAuto = "Automatic"
    /// The value the "Model for tags and spaces" row shows (`AppSettings.smallJobsModel`).
    public static func smallJobsValue(_ choice: String, hasKey: Bool) -> String {
        switch choice {
        case "": hasKey ? "\(smallJobsAuto) (\(ClaudeModels.displayName(ClaudeModels.smallJobsDefault)))"
            : smallJobsAuto
        case "same": smallJobsSame
        default: ClaudeModels.displayName(choice)
        }
    }
    public static let smallJobsFootnote =
        "Picking tags and a space is a short job, so a small model does it well. It reads the new summary, your tag "
        + "names and your space names."
    /// Settings → Summaries switch: file a new recording in a space from its summary.
    public static let suggestSpace = "Suggest a space"
    public static let suggestSpaceFootnote =
        "When no rule files a new recording, the model picks one of your spaces from its summary, or leaves it."
    public static let openSettings = "Open Settings"
    public static let noText = "There’s nothing to chat about in this recording."
    /// D18: the chat's model was removed from the list.
    public static let chatRowRemoved = "This model is no longer in your list. Choose New Chat to use another."
    public static let answering = "Answering"
    public static let stopped = "Stopped"
    public static let couldNotAnswer = "Couldn’t answer that."
    public static let cutShort = "The answer was cut short."
    /// O2: the iPhone chat header's play/pause while this recording plays (the player bar is under the sheet), as the
    /// player bar's own labels.
    public static let play = "Play"
    public static let pause = "Pause"

    /// Chat with no model ready here, while this device's list holds a model other than Apple's (`model-providers.md`
    /// §8 "Wording elsewhere").
    public var chatNeedsModel: String { "Chat needs a model that’s ready on this \(noun). Check Settings → Models." }

    /// Why chat cannot run here (the panel shows it instead of the input bar). `onlyApple`: this device's rows in the
    /// list are Apple’s model alone, so Apple Intelligence's own reasons are the ones to give; otherwise any reason
    /// reads `chatNeedsModel`, except a language the model doesn't take.
    public func chatUnavailable(_ reason: LanguageUnavailableReason, onlyApple: Bool) -> String {
        if !onlyApple, reason != .unsupportedLanguage { return chatNeedsModel }
        return chatUnavailable(reason)
    }

    /// Why chat cannot run here, by the reason alone.
    public func chatUnavailable(_ reason: LanguageUnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible: "Chat isn’t available on this \(noun): it needs Apple Intelligence."
        case .appleIntelligenceOff: "Turn on Apple Intelligence to chat about this transcript."
        case .modelNotReady: "Apple Intelligence is still getting ready."
        case .notSetUp: Self.notSetUp
        case .serverNotRunning: "The model server on this Mac isn’t running."
        case .modelNotDownloaded: "The model server on this Mac doesn’t have this model."
        case .notLoaded: "The model isn’t loaded in LM Studio."
        case .notOnThisMac: "This is a cloud model that doesn’t run on this Mac, so Transcribe doesn’t use it."
        case .addressRefused: "The model server’s address isn’t on this Mac, so Transcribe doesn’t use it."
        case .unsupportedLanguage: "Chat isn’t available in this recording’s language."
        case .keyRejected: Self.claudeKeyRejected
        case .outOfCredit: Self.claudeOutOfCredit
        }
    }

    // MARK: Settings → Summaries

    /// The combined place for summaries and the model list (the Mac pane, the iPhone page and its root row; it was
    /// "Summaries" until the glass build of 2026-12-19).
    public static let settingsTitle = "Summaries & Models"
    /// The Summaries half of it (the Mac pane's segment, a section heading).
    public static let summariesSegmentTitle = "Summaries"
    public static let autoSwitch = "Summarise recordings automatically"
    /// The switch under it (`AppSettings.suggestTags`, `auto-tags.md`), and what it does.
    public static let suggestTagsSwitch = "Suggest tags"
    public static let suggestTagsNote = "When a recording’s first summary is made, the same model adds up to 2 of your tags "
        + "that fit it, if it has no tags yet. It sees only the summary and your tag names."
    /// The iPhone root's row that opens the model list, and the Mac's header above it.
    public static let modelsRow = "Models"

    // MARK: Settings → Models (2026-12-18, Liam: model selection apart from summaries; `model-providers-ui.md`)

    /// The page (iPhone) and pane (Mac) that hold the providers, the order, the wait and the model for tags and spaces.
    public static let modelsTitle = "Models"
    public static let providersHeader = "Providers"
    /// The ranked list's heading on Models ("All your devices" at its right).
    public static let orderHeader = "Order"
    public static let providerApple = "Apple Intelligence"
    public static let providerAnthropic = "Anthropic (Claude)"
    public static let providerServers = "Model servers on this Mac"
    public static let providerNotListed = "Not in your list"
    public static func providerAppleUnavailable(_ noun: String) -> String { "Not available on this \(noun)" }
    /// A provider's count of rows in the list: "1 model in your list", "3 models in your list".
    public static func providerInList(_ n: Int) -> String { n == 1 ? "1 model in your list" : "\(n) models in your list" }
    public static let providerServersNone = "None found yet"
    /// Under the providers: who runs what (the one hosted provider is Anthropic; `claude-summaries.md`).
    public static let providersFootnote = "Apple’s model and model servers run on your own devices. Claude models run "
        + "at Anthropic with your own API key."
    /// Settings → Models: the heading over "Model for tags and spaces".
    public static let smallJobsHeader = "Tags and spaces"
    /// Settings → Summaries: the row that names the model summaries use now and opens Models.
    public static let summariesUses = "Uses"
    /// The iPhone root's Models row with no row ready anywhere.
    public static let noModelReady = "No model ready"
    public static let localReady = "Ready"
    public static let serverNotRunning = "Server not running"
    public static let modelNotDownloaded = "Model not downloaded"
    public static let notLoadedInLMStudio = "Not loaded in LM Studio"
    /// An Ollama cloud model (`notOnThisMac`), never an address: that is `addressNotOnThisMac`.
    public static let cloudModel = "Cloud model: not on this Mac"
    public static let addressNotOnThisMac = "Not an address on this Mac"
    /// The app of a model server that Transcribe may open (D23): Ollama.app and LM Studio. nil for a server kind with
    /// no app Transcribe opens (llama.cpp, `mlx_lm.server`, any other).
    public static func serverAppName(_ kind: ServerKind) -> String? {
        switch kind {
        case .ollama: "Ollama"
        case .lmstudio: "LM Studio"
        case .llamacpp, .mlx, .other: nil
        }
    }
    /// The question asked once per app (D23), on the Mac's main window.
    public static func openAppTitle(_ app: String) -> String { "Open \(app) when Transcribe needs it?" }
    public static func openAppMessage(_ app: String) -> String {
        "Transcribe can open \(app) when a summary needs one of its models. It never quits \(app)."
    }
    public static let openWhenNeeded = "Open When Needed"
    public static let dontOpen = "Don’t Open"

    /// The status line of one local model server's model: its availability in the spec's words.
    public static func localStatus(_ availability: LanguageAvailability) -> String {
        switch availability {
        case .available: localReady
        case .unavailable(.serverNotRunning): serverNotRunning
        case .unavailable(.modelNotDownloaded): modelNotDownloaded
        case .unavailable(.notLoaded): notLoadedInLMStudio
        case .unavailable(.notOnThisMac): cloudModel
        case .unavailable(.addressRefused): addressNotOnThisMac
        case .unavailable: "Not set up"
        }
    }

    // MARK: Settings → Summaries: the model list (`model-providers.md` §8)

    /// A row's title as one string, what VoiceOver reads before the subtitle: its place, then its model ("1. qwen3:14b",
    /// "2. Apple’s model"). On screen the place is a badge of its own beside the model.
    public static func rowTitle(_ place: Int, model: String) -> String { "\(place). \(model)" }
    /// A row's subtitle: "on this Mac · Ready", "on MacBook Pro · Ready · seen 2 minutes ago".
    public static func rowSubtitle(device: String, status: String) -> String { "on \(device) · \(status)" }
    /// Where a Claude model's one row runs (`ModelList.groupKey`): "on all your devices · Ready".
    public static let allYourDevices = "all your devices"
    /// The removed or found model an Add Model item brings back: "qwen3:14b on this Mac".
    public static func modelOnDevice(_ model: String, device: String) -> String { "\(model) on \(device)" }

    public var moveToTop: String { isMac ? "Move to Top" : "Move to top" }
    public var moveUp: String { isMac ? "Move Up" : "Move up" }
    public var moveDown: String { isMac ? "Move Down" : "Move down" }
    public var removeFromList: String { isMac ? "Remove from List" : "Remove from list" }
    /// The VoiceOver label of a row's dots menu: "Options for qwen3:14b".
    public static func rowOptions(_ model: String) -> String { "Options for \(model)" }
    /// The VoiceOver label of a row's drag handle on the iPhone's Summaries page (board S-iPhone-Summaries).
    public static let dragToReorder = "Drag to reorder"
    /// The rows' VoiceOver actions.
    public static let moveUpAction = "Move up"
    public static let moveDownAction = "Move down"
    /// The row menu's switch for a model server's app (D23), checked while the answer kept for it is `open`.
    public func openWhenNeeded(_ app: String) -> String { isMac ? "Open \(app) When Needed" : "Open \(app) when needed" }
    /// The trailing button of a row whose server is not running while its app is installed, and the Add Model item
    /// for an installed server app with no rows here.
    public static func openApp(_ app: String) -> String { "Open \(app)" }
    public var addModel: String { isMac ? "Add Model…" : "Add Model" }
    /// The Add Model menu's section of models found on this Mac but not added by themselves (`mlx_lm.server`, D21).
    public var foundHere: String { "Found on this \(noun)" }
    public static let addServerAddress = "Add a Server Address…"
    /// The one, disabled, item of an Add Model menu with nothing to add.
    public static let addedByThemselves = "Models on your devices are added by themselves."
    /// The one row of an empty list. Only a Mac finds models by itself (model servers run on a Mac); an iPhone or iPad
    /// lists the Mac's models through iCloud, and a removed row comes back from Add Model (the removed note says so).
    public var emptyList: String {
        isMac ? "No models yet. Models on this Mac are added by themselves when found."
            : "No models yet. Models on your Mac are listed here when Sync with iCloud is on."
    }
    public static let listLoading = "Loading your list from iCloud…"
    public static let listFull = "Your model list is full. Remove a model first."
    public static let removedNote = "Removed models aren’t added again by themselves. Use Add Model to bring one back."
    /// The one note on what the order means and, while there are two rows or more, how to change it.
    public func listNote(reorderable: Bool) -> String {
        let order = "Summaries use the first model in your list that’s ready, on any of your devices. Chat uses the first one that’s ready on this \(noun)."
        return order + (reorderable ? " Drag to change the order; new models are added at the bottom."
                                    : " New models are added at the bottom.")
    }
    public var syncOffNote: String { "Sync with iCloud is off, so only this \(noun)'s models are listed." }
    public static let serverNote = "Transcribe sends transcript text only to model servers on this Mac. It can’t tell whether a server passes it on."

    // Row statuses (the table in §8 "Row statuses").
    public static let ready = "Ready"
    public static func readySeen(_ relative: String) -> String { "Ready · seen \(relative)" }
    public static let gettingReady = "Getting ready"
    public static let aiOff = "Apple Intelligence is off"
    public static func notAvailableOn(_ device: String) -> String { "Not available on \(device)" }
    public static let offThere = "Summaries are off there"
    public static func notOpenSeen(_ relative: String) -> String { "Not open now · seen \(relative)" }
    public static func notSeenSince(_ date: String) -> String { "Not seen since \(date)" }
    public static let needsNewer = "Needs a newer version of Transcribe"
    public static let notReported = "Not reported"

    // The wait (D10; `model-providers-ui.md` "The wait"). The choices and the footnote are `WaitChoice`'s.
    public static let waitingHeader = "When a model isn’t ready"
    public static let waitRow = "If a preferred model isn’t ready"
    /// The choice for 0 minutes, the default.
    public static let waitUseNext = "Use the next one"
    /// A preset's menu item and the row's value: "Wait up to 15 minutes", "Wait up to 1 hour".
    public static func waitUpTo(_ minutes: Int) -> String { "Wait up to \(waitDuration(minutes))" }
    /// The menu item that shows the minutes field.
    public static let waitCustomItem = "Custom…"
    /// The row's value while the stored wait is not a preset.
    public static let waitCustomValue = "Custom"
    /// The custom row: "Wait up to [ 20 ] minutes".
    public static let waitCustomLead = "Wait up to"
    public static func minutesUnit(_ minutes: Int?) -> String { minutes == 1 ? "minute" : "minutes" }
    /// The minutes field's VoiceOver label.
    public static let waitFieldLabel = "Minutes to wait"
    /// The footnote while summaries don't wait.
    public static let waitFootnoteNow = "Summaries are made straight away by the first model in your list that’s ready."
    /// The footnote while they do.
    public static func waitFootnote(_ minutes: Int) -> String {
        "If a model higher in your list isn’t ready (its device may be asleep), summaries wait up to \(waitDuration(minutes)) for it, then use the next one that’s ready."
    }
    public static let waitHint = "Enter a whole number of minutes, 1 to 1440."
    /// A wait as words: "1 minute", "20 minutes", "90 minutes", "1 hour", "2 hours" (whole hours only, so a typed 90
    /// reads as typed).
    public static func waitDuration(_ minutes: Int) -> String {
        if minutes >= 60, minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    // The summary instructions (D25).
    public static let instructionsHeader = "Summary instructions"
    public static let instructionsTitle = "Summary instructions"
    public static let instructionsRow = "What to put in a summary"
    public static let instructionsDefault = "Default"
    public static let instructionsCustom = "Custom"
    public var editInstructions: String { isMac ? "Edit…" : "Edit" }
    /// "250 of 1,000".
    public static func instructionsCount(_ characters: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_AU")
        let limit = f.string(from: NSNumber(value: SummaryPrompts.guidanceCharacterLimit)) ?? "1,000"
        let n = f.string(from: NSNumber(value: characters)) ?? "\(characters)"
        return "\(n) of \(limit)"
    }
    public static let instructionsLineHint = "Use at most 20 lines."
    public static let instructionsFootnote = "Transcribe still asks for a title, an overview, key points, decisions and action items, so it can show them. Your instructions apply to new summaries on all your devices; summaries already made don’t change."
    public var resetToDefault: String { isMac ? "Reset to Default" : "Reset to default" }
    public static let cancel = "Cancel"
    public static let save = "Save"

    // Add a server address (the Mac).
    public static let addServerTitle = "Add a Model Server"
    public static let serverAddressField = "Server address"
    public static let serverAddressPrompt = "http://localhost:11434"
    public static let add = "Add"
    public static let serverAddressError = "Enter an address on this Mac, such as http://localhost:11434."

    /// Under the switch, while the visible list holds only Apple’s model.
    public var footnote: String {
        "Summaries and titles are made on this \(noun) by Apple’s on-device model; nothing is sent anywhere to make them. With Sync with iCloud on, they sync to your other devices, and a device that can’t make them gets them from one that can. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."
    }

    /// Under the disabled switch on a device that cannot run Apple’s model, while the visible list holds only Apple's.
    public var ineligibleFootnote: String {
        "This \(noun) can’t run Apple’s on-device model. With Sync with iCloud on, summaries made on your Mac or another iPhone sync here."
    }

    /// The footnote while the list holds any model other than Apple's.
    public static let listFootnote = "Summaries and titles are made by the first ready model in Settings → Models. A model server on your Mac gets the transcript text there. With Sync with iCloud on, summaries sync to your other devices. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."

    // MARK: Copy summary

    /// The text "Copy summary" puts on the clipboard: the recording's title as shown (when there is one) on one line,
    /// the overview, then each list that has items under its heading as "- " lines (an action item's owner after
    /// " — "; a key point's details, and the tasks of an action topic, under it as "  - " lines), then the partial note. Blocks are separated by one blank line. Nil for a summary that is not ready (a
    /// declined one has no text).
    /// - Parameter title: `Recording.effectiveTitle`, the title the transcript and the Library show: the typed title,
    ///   else the automatic one. The summary's own title is never used, so a typed title always wins.
    public static func plainText(_ summary: RecordingSummary, title: String?) -> String? {
        guard summary.status == .ready else { return nil }
        var blocks: [String] = []
        if let title = title?.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " "),
           !title.isEmpty {
            blocks.append(title)
        }
        let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty { blocks.append(overview) }
        func list(_ heading: String, _ items: [String]) {
            let lines = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { return }
            blocks.append(([heading] + lines.map { "- " + $0 }).joined(separator: "\n"))
        }
        func trimmed(_ items: [String]) -> [String] {
            items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        let points = summary.keyPointGroups.compactMap { g -> String? in
            let point = g.point.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !point.isEmpty else { return nil }
            return (["- " + point] + trimmed(g.details).map { "  - " + $0 }).joined(separator: "\n")
        }
        if !points.isEmpty { blocks.append(([Self.keyPoints] + points).joined(separator: "\n")) }
        list(Self.decisions, summary.decisions)
        func task(_ item: RecordingSummary.ActionItem) -> String? {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let who = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return who.isEmpty ? text : text + Self.owner(who)
        }
        let actions = summary.actionItemGroups.flatMap { g -> [String] in
            let tasks = g.items.compactMap(task)
            let title = g.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !tasks.isEmpty else { return [] }
            if title.isEmpty { return tasks.map { "- " + $0 } }
            return [(["- " + title] + tasks.map { "  - " + $0 }).joined(separator: "\n")]
        }
        if !actions.isEmpty { blocks.append(([Self.actionItems] + actions).joined(separator: "\n")) }
        if summary.partial == true { blocks.append(partialNote) }
        guard !blocks.isEmpty else { return nil }
        return blocks.joined(separator: "\n\n")
    }
}

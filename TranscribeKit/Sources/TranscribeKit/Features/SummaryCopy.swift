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
    public static let actionItems = "Action items"
    /// After an action item's text, in secondary: " — Karan".
    public static func owner(_ name: String) -> String { " — \(name)" }
    public static let partialNote = "Part of this conversation couldn't be summarised."
    /// The provenance line's second sentence, after "Made on this Mac." (`DeviceCopy.summaryMadeOn`).
    public static let checkDetails = " Check important details in the transcript."
    /// VoiceOver value of the section's header button.
    public static let collapsed = "Collapsed"
    public static let expanded = "Expanded"
    /// VoiceOver label of a Library row's line 2 when it is the summary's overview (O1), as a keyword excerpt's is
    /// "Match: …".
    public static func rowOverview(_ overview: String) -> String { "Summary: \(overview)" }

    // MARK: Statuses without a summary

    public static let tooShort = "Too short to summarise."
    public static let newer = "Update Transcribe to read this summary."
    public static let unreadable = "This summary can't be read."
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
        case .modelNotReady: "Apple Intelligence is still getting ready on this \(noun). Summaries start when it's done."
        case .deviceNotEligible: "This \(noun) can't make summaries."
        case .notSetUp: Self.notSetUp
        case .serverNotRunning: "The model server on this Mac isn't running. Summaries start when it is."
        case .modelNotDownloaded: "The model server on this Mac doesn't have this model. Summaries start when it does."
        case .notLoaded: "The model isn't loaded in LM Studio. Summaries start when it is."
        case .notOnThisMac: "This is a cloud model that doesn't run on this Mac, so Transcribe doesn't use it."
        case .addressRefused: "The model server's address isn't on this Mac, so Transcribe doesn't use it."
        case .unsupportedLanguage: Self.declinedLanguage
        }
    }

    /// Any row's model may have declined (`model-providers.md` §8), not only the on-device one.
    public static let declinedRefused = "The model wouldn't summarise this conversation."
    public static let declinedLanguage = "Summaries aren't available in this recording's language."
    public static let failedLine = "Couldn't make a summary."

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
    public var chatNote: String { "Answers are made on this \(noun) from this transcript. Chats aren't saved." }
    /// The two suggestions of an empty chat.
    public static let suggestions = ["What was decided?", "Who agreed to do what?"]
    public static let notSetUp = "This model isn't set up yet."
    public static let openSettings = "Open Settings"
    public static let noText = "There's nothing to chat about in this recording."
    /// D18: the chat's model was removed from the list.
    public static let chatRowRemoved = "This model is no longer in your list. Choose New Chat to use another."
    public static let answering = "Answering"
    public static let stopped = "Stopped"
    public static let couldNotAnswer = "Couldn't answer that."
    public static let cutShort = "The answer was cut short."
    /// O2: the iPhone chat header's play/pause while this recording plays (the player bar is under the sheet), as the
    /// player bar's own labels.
    public static let play = "Play"
    public static let pause = "Pause"

    /// Chat with no model ready here, while this device's list holds a model other than Apple's (`model-providers.md`
    /// §8 "Wording elsewhere").
    public var chatNeedsModel: String { "Chat needs a model that's ready on this \(noun). Check Settings → Summaries." }

    /// Why chat cannot run here (the panel shows it instead of the input bar). `onlyApple`: this device's rows in the
    /// list are Apple's model alone, so Apple Intelligence's own reasons are the ones to give; otherwise any reason
    /// reads `chatNeedsModel`, except a language the model doesn't take.
    public func chatUnavailable(_ reason: LanguageUnavailableReason, onlyApple: Bool) -> String {
        if !onlyApple, reason != .unsupportedLanguage { return chatNeedsModel }
        return chatUnavailable(reason)
    }

    /// Why chat cannot run here, by the reason alone.
    public func chatUnavailable(_ reason: LanguageUnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible: "Chat isn't available on this \(noun): it needs Apple Intelligence."
        case .appleIntelligenceOff: "Turn on Apple Intelligence to chat about this transcript."
        case .modelNotReady: "Apple Intelligence is still getting ready."
        case .notSetUp: Self.notSetUp
        case .serverNotRunning: "The model server on this Mac isn't running."
        case .modelNotDownloaded: "The model server on this Mac doesn't have this model."
        case .notLoaded: "The model isn't loaded in LM Studio."
        case .notOnThisMac: "This is a cloud model that doesn't run on this Mac, so Transcribe doesn't use it."
        case .addressRefused: "The model server's address isn't on this Mac, so Transcribe doesn't use it."
        case .unsupportedLanguage: "Chat isn't available in this recording's language."
        }
    }

    // MARK: Settings → Summaries

    public static let settingsTitle = "Summaries"
    public static let autoSwitch = "Summarise recordings automatically"
    /// The iPhone root's row that opens the model list, and the Mac's header above it.
    public static let modelsRow = "Models"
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
    public static let dontOpen = "Don't Open"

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

    /// A row's title: its place, two spaces, its model ("1  qwen3:14b", "2  Apple's model").
    public static func rowTitle(_ place: Int, model: String) -> String { "\(place)  \(model)" }
    /// A row's subtitle: "on this Mac · Ready", "on MacBook Pro · Ready · seen 2 minutes ago".
    public static func rowSubtitle(device: String, status: String) -> String { "on \(device) · \(status)" }
    /// The removed or found model an Add Model item brings back: "qwen3:14b on this Mac".
    public static func modelOnDevice(_ model: String, device: String) -> String { "\(model) on \(device)" }

    public var moveToTop: String { isMac ? "Move to Top" : "Move to top" }
    public var moveUp: String { isMac ? "Move Up" : "Move up" }
    public var moveDown: String { isMac ? "Move Down" : "Move down" }
    public var removeFromList: String { isMac ? "Remove from List" : "Remove from list" }
    /// The iPhone's swipe action on a row of the Models page.
    public static let removeSwipe = "Remove"
    /// The VoiceOver label of a row's dots menu (as the transcript's "More options").
    public static let rowOptions = "More options"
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
    public static let removedNote = "Removed models aren't added again by themselves. Use Add Model to bring one back."
    public var listNote: String {
        "Summaries use the first model in this list that's ready, on any of your devices. Chat uses the first one that's ready on this \(noun). New models on your devices are added at the bottom."
    }
    public var syncOffNote: String { "Sync with iCloud is off, so only this \(noun)'s models are listed." }
    public static let serverNote = "Transcribe sends transcript text only to model servers on this Mac. It can't tell whether a server passes it on."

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

    // The wait (D10).
    public static let waitingHeader = "Waiting"
    public static let waitRow = "Wait for a model higher up"
    public static let minutesUnit = "min"
    public static let waitFootnote = "When a model higher in the list isn't ready, summaries wait this long for it before using the next one. 0 uses whatever is ready now."
    public static let waitHint = "Enter a whole number of minutes, 0 to 1440."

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
    public static let instructionsFootnote = "Transcribe still asks for a title, an overview, key points, decisions and action items, so it can show them. Your instructions apply to new summaries on all your devices; summaries already made don't change."
    public var resetToDefault: String { isMac ? "Reset to Default" : "Reset to default" }
    public static let cancel = "Cancel"
    public static let save = "Save"

    // Add a server address (the Mac).
    public static let addServerTitle = "Add a Model Server"
    public static let serverAddressField = "Server address"
    public static let serverAddressPrompt = "http://localhost:11434"
    public static let add = "Add"
    public static let serverAddressError = "Enter an address on this Mac, such as http://localhost:11434."

    /// Under the switch, while the visible list holds only Apple's model.
    public var footnote: String {
        "Summaries and titles are made on this \(noun) by Apple's on-device model; nothing is sent anywhere to make them. With Sync with iCloud on, they sync to your other devices, and a device that can't make them gets them from one that can. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."
    }

    /// Under the disabled switch on a device that cannot run Apple's model, while the visible list holds only Apple's.
    public var ineligibleFootnote: String {
        "This \(noun) can't run Apple's on-device model. With Sync with iCloud on, summaries made on your Mac or another iPhone sync here."
    }

    /// The footnote while the list holds any model other than Apple's.
    public static let listFootnote = "Summaries and titles are made on your own devices by the models in this list. A model server on your Mac gets the transcript text there. With Sync with iCloud on, summaries sync to your other devices. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."

    // MARK: Copy summary

    /// The text "Copy summary" puts on the clipboard: the recording's title as shown (when there is one) on one line,
    /// the overview, then each list that has items under its heading as "- " lines (an action item's owner after
    /// " — "), then the partial note. Blocks are separated by one blank line. Nil for a summary that is not ready (a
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
        list(Self.keyPoints, summary.keyPoints)
        list(Self.decisions, summary.decisions)
        list(Self.actionItems, summary.actionItems.map { item in
            let who = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return who.isEmpty ? item.text : item.text + Self.owner(who)
        })
        if summary.partial == true { blocks.append(partialNote) }
        guard !blocks.isEmpty else { return nil }
        return blocks.joined(separator: "\n\n")
    }
}

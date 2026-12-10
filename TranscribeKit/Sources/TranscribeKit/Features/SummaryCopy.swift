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

    /// Why chat cannot run here (the panel shows it instead of the input bar).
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
    public static let modelRow = "Model"
    public static let localServerField = "Server address"
    public static let modelNameField = "Model name"
    public static let apiKeyField = "API key"
    public static let apiKeyNote = "Kept until Transcribe quits."
    public static let stubStatus = "Not set up. Connecting to other models isn't available in this version."
    /// A local model's status (`model-providers.md` "The model list").
    public static let localStatusRow = "Status"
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
    /// Under the local server's fields: what the loopback check can and cannot promise.
    public static let localServerNote = "Transcribe sends transcript text only to this Mac. It can't tell whether that server passes it on."

    /// The status line of the local model server: its availability in the spec's words.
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

    /// The Model row's value: what the chosen provider can do on this device.
    public func modelValue(_ availability: LanguageAvailability) -> String {
        switch availability {
        case .available, .unavailable(.unsupportedLanguage): "Apple Intelligence"
        case .unavailable(.appleIntelligenceOff): "Turn on Apple Intelligence"
        case .unavailable(.modelNotReady): "Getting ready"
        case .unavailable(.deviceNotEligible): "Not available on this \(noun)"
        case .unavailable(.notSetUp): "Not set up"
        case .unavailable(.serverNotRunning): Self.serverNotRunning
        case .unavailable(.modelNotDownloaded): Self.modelNotDownloaded
        case .unavailable(.notLoaded): Self.notLoadedInLMStudio
        case .unavailable(.notOnThisMac): Self.cloudModel
        case .unavailable(.addressRefused): Self.addressNotOnThisMac
        }
    }

    /// The Mac's hidden provider picker (`-showModelProviders`). The fake is never offered there; it reads as Apple's.
    public static func providerOption(_ kind: LanguageProviderKind) -> String {
        switch kind {
        case .apple, .fake: "Apple (on this Mac)"
        case .localServer: "Local model server"
        case .remoteAPI: "Hosted model (API key)"
        }
    }

    /// Under the switch.
    public var footnote: String {
        "Summaries and titles are made on this \(noun) by Apple's on-device model; nothing is sent anywhere to make them. With Sync with iCloud on, they sync to your other devices, and a device that can't make them gets them from one that can. Turning this off keeps the summaries you have; a recording can still be summarised from its transcript."
    }

    /// Under the disabled switch on a device that cannot run Apple's model.
    public var ineligibleFootnote: String {
        "This \(noun) can't run Apple's on-device model. With Sync with iCloud on, summaries made on your Mac or another iPhone sync here."
    }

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

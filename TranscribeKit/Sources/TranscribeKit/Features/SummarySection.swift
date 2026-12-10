import Foundation
import TranscribeCore

/// What a transcript's Summary section shows (`summaries-ui.md` "Decisions: the Summary section"), worked out from one
/// `SummaryStatus` the way `LibraryRowStatus.make` works out a row: the view draws it and combines no facts itself.
/// Pure; nil from `make` means no section.
public struct SummarySectionModel: Equatable, Sendable {
    /// A quiet status: one secondary line without a summary, or the header's short status with one.
    public struct Status: Equatable, Sendable {
        public var text: String
        /// The accessibility value UI tests wait on: "ready", "updating", "stale", "summarising", "tooShort", "newer",
        /// "unreadable", "declined", "off", "hold.<case>", "failed.<case>", "noModel.<reason>", or a wait's slug
        /// ("making", "waiting", "offElsewhere", "aiOffElsewhere", "preparingElsewhere", "needsSync", "noDevice").
        public var slug: String
        /// Show a small progress indicator before the text.
        public var progress: Bool
        /// The one text button, drawn in ink.
        public var action: Action?
        /// In the header row beside "Summary" ("Updating…", "Will update"); otherwise a line of the section.
        public var inHeader: Bool

        public init(text: String, slug: String, progress: Bool = false, action: Action? = nil, inHeader: Bool = false) {
            self.text = text; self.slug = slug; self.progress = progress; self.action = action; self.inHeader = inHeader
        }
    }

    /// Both call `SummaryJobs.summariseNow`.
    public enum Action: String, Equatable, Sendable {
        case tryAgain, summarise

        public func title(_ copy: SummaryCopy) -> String {
            switch self {
            case .tryAgain: copy.tryAgain
            case .summarise: SummaryCopy.summarise
            }
        }
    }

    /// The ready summary to show, if any (a declined summary has no text, so it is never here).
    public var summary: RecordingSummary?
    /// "ready" with a summary and nothing else to say; else the status's slug. The section's accessibility value.
    public var slug: String
    public var status: Status?
    /// The header is a button that expands the summary: it has a list, it is partial, or its overview is longer than
    /// `collapsedOverviewLimit` characters. A summary that cannot expand shows whole from the start (`showsWhole`).
    public var canExpand: Bool
    /// "Made on this Mac. Check important details in the transcript." (at the end of the whole summary).
    public var madeOn: String?
    /// "Part of this conversation couldn't be summarised." (at the end of the whole summary).
    public var showsPartialNote: Bool

    public init(summary: RecordingSummary? = nil, slug: String, status: Status? = nil, canExpand: Bool = false,
                madeOn: String? = nil, showsPartialNote: Bool = false) {
        self.summary = summary; self.slug = slug; self.status = status; self.canExpand = canExpand
        self.madeOn = madeOn; self.showsPartialNote = showsPartialNote
    }

    /// An overview longer than this can be expanded even without a list (collapsed, it shows three lines).
    public static let collapsedOverviewLimit = 240

    /// Whether the summary shows whole (the overview with no line limit, the lists, the partial note and `madeOn`):
    /// when it is expanded, or when it has nothing to expand, so a short overview is never cut at three lines with no
    /// way to read the rest (an iPhone line holds about 45 characters of `cardBody`, fewer at larger sizes) and its
    /// provenance never disappears (M14 review).
    public func showsWhole(expanded: Bool) -> Bool { expanded || !canExpand }

    /// - Parameters:
    ///   - status: `SummaryJobs.status(of:)` (or `viewStatus(of:)`).
    ///   - copy: this device's wording (its platform names the device).
    ///   - selfDeviceID: this device's derived device id (`LibraryStore.deviceRecordID`), for "Made on this Mac".
    ///   - askedDeclined: Summarise Again by hand that this device's model declined over a ready summary
    ///     (`SummaryJobs.askedDeclined`): the summary stays and the declined line shows under it, only while the ready
    ///     summary shown is the one it was declined over (same provenance); under any later summary it is ignored.
    ///   - now: the app's clock, for "last active 2 hours ago".
    public static func make(status: SummaryStatus, copy: DeviceCopy, selfDeviceID: UUID?, now: Date,
                            askedDeclined: SummaryAskedDecline? = nil,
                            locale: Locale = .current) -> SummarySectionModel? {
        let words = SummaryCopy(platform: copy.platform)
        func line(_ text: String, _ slug: String, progress: Bool = false, action: Action? = nil) -> SummarySectionModel {
            SummarySectionModel(slug: slug, status: Status(text: text, slug: slug, progress: progress, action: action))
        }
        switch status {
        case .none:
            return nil
        case .tooShort:
            return line(SummaryCopy.tooShort, "tooShort")
        case .newer:
            return line(SummaryCopy.newer, "newer")
        case .unreadable:
            return line(SummaryCopy.unreadable, "unreadable")
        case .ready(let summary, let update):
            var model = SummarySectionModel(
                summary: summary, slug: "ready", canExpand: Self.canExpand(summary),
                madeOn: copy.summaryMadeOn(device: summary.by.device, channel: summary.by.channel, selfDeviceID: selfDeviceID,
                                           model: DeviceCopy.madeByModel(summary.by)),
                showsPartialNote: summary.partial == true)
            switch update {
            case .updating:
                model.status = Status(text: SummaryCopy.updating, slug: "updating", progress: true, inHeader: true)
            case .willUpdate:
                model.status = Status(text: SummaryCopy.willUpdate, slug: "stale", inHeader: true)
            case nil:
                break
            }
            // A by-hand remake declined over this very summary: it stays and says so, unless a new run is making it. A
            // summary written or synced since is not the one declined, so the line does not show under it.
            if let askedDeclined, askedDeclined.over == summary.by, model.status?.slug != "updating" {
                model.status = Status(text: SummaryCopy.declined(askedDeclined.reason), slug: "declined")
            }
            model.slug = model.status?.slug ?? "ready"
            return model
        case .declined(let summary, let canRetry):
            return line(SummaryCopy.declined(summary.declined), "declined", action: canRetry ? .tryAgain : nil)
        case .making(let progress):
            return line(SummaryCopy.summarising(progress), "summarising", progress: true)
        case .held(let hold):
            return line(words.hold(hold), "hold.\(hold.rawValue)")
        case .failed(let failure, let canRetry):
            return line(SummaryCopy.failed(failure), "failed.\(failure.rawValue)", action: canRetry ? .tryAgain : nil)
        case .elsewhere(let wait):
            return line(copy.summaryWait(wait, now: now, locale: locale), Self.slug(wait))
        case .notHere(let reason):
            return line(words.notHere(reason), "noModel.\(reason.rawValue)")
        case .off(let canSummarise):
            return line(SummaryCopy.off, "off", action: canSummarise ? .summarise : nil)
        }
    }

    /// Any key point, decision or action item, a partial summary (its note sits at the end), or an overview over
    /// `collapsedOverviewLimit` characters.
    public static func canExpand(_ summary: RecordingSummary) -> Bool {
        !summary.keyPoints.isEmpty || !summary.decisions.isEmpty || !summary.actionItems.isEmpty
            || summary.partial == true
            || summary.overview.trimmingCharacters(in: .whitespacesAndNewlines).count > collapsedOverviewLimit
    }

    /// Whether ⋯ "Summarise Again" shows (M14): this device's provider is available, the recording is eligible (it has
    /// a section and is not too short), nothing is making its summary now, and the stored summary is neither from a
    /// newer build nor unreadable (the engine never replaces either: `SummaryJobs.nextJob` drops a by-hand request for
    /// one, so the item would do nothing; M14 review). `status` nil (the view does not know the recording's status
    /// yet) offers nothing.
    public static func offersSummariseAgain(status: SummaryStatus?, available: Bool) -> Bool {
        guard available, let status else { return false }
        switch status {
        case .none, .tooShort, .newer, .unreadable, .making: return false
        case .ready(_, .updating): return false
        case .ready, .declined, .held, .failed, .elsewhere, .notHere, .off: return true
        }
    }

    /// A wait's slug.
    public static func slug(_ wait: SummaryWait) -> String {
        switch wait {
        case .here: "hold.inLine"
        case .needsSync: "needsSync"
        case .elsewhere: "making"
        case .working: "working"
        case .waitingHigher: "waitingHigher"
        case .notOpen: "waiting"
        case .preparingElsewhere: "preparingElsewhere"
        case .aiOffElsewhere: "aiOffElsewhere"
        case .offElsewhere: "offElsewhere"
        case .noModel: "noModel"
        }
    }

    /// The overview a ready summary gives, trimmed, or nil (none, declined, newer, unreadable, or empty). The section's
    /// collapsed text and, with O1, a Library row's line 2 (`SummaryPreviewCache` reads stored bytes through it, so a
    /// row and the section never disagree).
    public static func overview(_ stored: StoredSummary) -> String? {
        guard case .ready(let summary) = stored else { return nil }
        let text = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

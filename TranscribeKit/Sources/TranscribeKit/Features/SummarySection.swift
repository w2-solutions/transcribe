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
    /// The summary has a list to show (a key point, a decision or an action item): collapsed, Show more opens it. The
    /// view also expands when the overview is cut at three lines, as measured at its width (until then it draws the
    /// overview at three lines with no Show more, so the text never jumps).
    public var canExpand: Bool
    /// The provenance as a sentence, "Made by qwen3:14b on this Mac." (VoiceOver's label of the provenance line).
    public var madeOn: String?
    /// The provenance line, shown with every ready summary, collapsed too: "qwen3:14b · this Mac" (Liam, 2026-12-11).
    public var provenance: String?
    /// "Part of this conversation couldn't be summarised." (in the footer, collapsed too).
    public var showsPartialNote: Bool
    /// Try Again on the status line asks for this row again: the line says the model chosen with "Summarise again
    /// with" was not ready (`SummaryPinMiss`). nil: Try Again uses the list, as before.
    public var retryRow: RowRef?

    public init(summary: RecordingSummary? = nil, slug: String, status: Status? = nil, canExpand: Bool = false,
                madeOn: String? = nil, provenance: String? = nil, showsPartialNote: Bool = false,
                retryRow: RowRef? = nil) {
        self.summary = summary; self.slug = slug; self.status = status; self.canExpand = canExpand
        self.madeOn = madeOn; self.provenance = provenance; self.showsPartialNote = showsPartialNote
        self.retryRow = retryRow
    }

    /// Whether the summary shows whole (the overview with no line limit, the lists and the footer's "Check important
    /// details" line): when it is expanded, or when there is nothing to expand (no list, and the overview fits in its
    /// three lines), so an overview is never cut with no way to read the rest (M14 review) and no Show more shows
    /// that would open nothing.
    public func showsWhole(expanded: Bool, overviewCut: Bool = false) -> Bool {
        expanded || !(canExpand || overviewCut)
    }

    /// What Show more opens, beside it: "4 key points · 1 decision · 2 action items" (nil: only the overview).
    public var hiddenParts: String? {
        guard let summary else { return nil }
        let c = Self.counts(summary)
        return SummaryCopy.hiddenParts(keyPoints: c.keyPoints, decisions: c.decisions, actionItems: c.actionItems)
    }

    /// The same for VoiceOver: "Shows 4 key points, 1 decision and 2 action items."
    public var hiddenPartsSpoken: String? {
        guard let summary else { return nil }
        let c = Self.counts(summary)
        return SummaryCopy.hiddenPartsSpoken(keyPoints: c.keyPoints, decisions: c.decisions, actionItems: c.actionItems)
    }

    /// The items the section draws: blank ones are left out, as the view leaves them out.
    static func counts(_ s: RecordingSummary) -> (keyPoints: Int, decisions: Int, actionItems: Int) {
        func shown(_ items: [String]) -> Int { items.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count }
        return (shown(s.keyPoints), shown(s.decisions), shown(s.actionItems.map(\.text)))
    }

    /// - Parameters:
    ///   - status: `SummaryJobs.status(of:)` (or `viewStatus(of:)`).
    ///   - copy: this device's wording (its platform names the device).
    ///   - selfDeviceID: this device's derived device id (`LibraryStore.deviceRecordID`), for "Made on this Mac".
    ///   - askedDeclined: Summarise Again by hand that this device's model declined over a ready summary
    ///     (`SummaryJobs.askedDeclined`): the summary stays and the declined line shows under it, only while the ready
    ///     summary shown is the one it was declined over (same provenance); under any later summary it is ignored.
    ///   - pinMiss: "Summarise again with" a model that was not ready (`SummaryJobs.pinMissed`): the line names the
    ///     model, with Try Again for that model (`retryRow`), only while the summary on screen is the one it was asked
    ///     over (none, or the same provenance) and nothing is making it now.
    ///   - lastPin: the model the last request by hand chose (`SummaryJobs.lastPinned`): Try again on a failure or a
    ///     decline asks for it again (`retryRow`), so a chosen model that failed is never swapped for the list's top.
    ///   - now: the app's clock, for "last active 2 hours ago".
    public static func make(status: SummaryStatus, copy: DeviceCopy, selfDeviceID: UUID?, now: Date,
                            askedDeclined: SummaryAskedDecline? = nil, pinMiss: SummaryPinMiss? = nil,
                            lastPin: RowRef? = nil, locale: Locale = .current) -> SummarySectionModel? {
        guard var model = base(status: status, copy: copy, selfDeviceID: selfDeviceID, now: now,
                               askedDeclined: askedDeclined, locale: locale) else { return nil }
        if let lastPin, model.status?.action == .tryAgain {
            switch status {
            case .failed, .declined: model.retryRow = lastPin
            default: break
            }
        }
        guard let pinMiss else { return model }
        let line = Status(text: SummaryCopy.pinNotReady(pinMiss.model), slug: "pinNotReady", action: .tryAgain)
        switch status {
        case .ready(let summary, let update):
            if case .updating = update { return model }
            guard pinMiss.over == summary.by else { return model }
        case .declined, .held, .failed, .elsewhere, .notHere, .off:
            guard pinMiss.over == nil else { return model }
        case .none, .tooShort, .newer, .unreadable, .making:
            return model
        }
        model.status = line
        model.slug = line.slug
        model.retryRow = pinMiss.row
        return model
    }

    /// `make` without the pin's line.
    private static func base(status: SummaryStatus, copy: DeviceCopy, selfDeviceID: UUID?, now: Date,
                             askedDeclined: SummaryAskedDecline?, locale: Locale) -> SummarySectionModel? {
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
            let by = summary.by, made = DeviceCopy.madeByModel(by)
            var model = SummarySectionModel(
                summary: summary, slug: "ready", canExpand: Self.canExpand(summary),
                madeOn: copy.summaryMadeBy(device: by.device, channel: by.channel, selfDeviceID: selfDeviceID, model: made),
                provenance: copy.summaryProvenance(device: by.device, channel: by.channel, selfDeviceID: selfDeviceID,
                                                   model: made),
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

    /// Any key point, decision or action item that is not blank. The partial note shows collapsed too (in the
    /// footer), so it no longer makes a summary expand; a long overview expands through the view's measure.
    public static func canExpand(_ summary: RecordingSummary) -> Bool {
        let c = counts(summary)
        return c.keyPoints + c.decisions + c.actionItems > 0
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

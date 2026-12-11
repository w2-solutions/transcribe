import Foundation
import TranscribeCore

/// What a shared transcript's summary section shows (`sharing-ui.md` "Kit types"): the recipient's own summary first
/// and open, the sender's below and collapsed under "Sam's summary"; one quiet notice when there is no summary to read;
/// and whether Summarise (or Summarise Again) is offered. Pure; the view draws it.
///
/// Making one's own summary of a copy is always by hand, so neither offer depends on the automatic-summaries switch
/// (Liam, 2026-12-03, as Summarise on the user's own recordings). Both need the copy's transcript (transcript level or
/// higher), an eligible recording, an on-device provider that is available now (no other model gets another
/// person's transcript; only Claude access reads it besides), no pending delete of the same `ReceivedSummary` id (`sharing.md` rule 1) and nothing being made.
public struct SharedSummaryPresentation: Equatable, Sendable {
    public enum Block: Equatable, Sendable {
        /// The recipient's own summary, open.
        case own(RecordingSummary)
        /// The sender's summary, collapsed when the recipient's own shows above it.
        case sender(RecordingSummary, collapsed: Bool)
    }

    /// A quiet line, and the accessibility value UI tests read.
    public struct Notice: Equatable, Sendable {
        public var text: String
        /// "pending", "noSummary", "senderDeclined", "newer", "ownDeclined", "ownNewer", "summarising", "tooShort",
        /// "cannot", "notReady", "syncPaused", "summaryOnly".
        public var slug: String
        public init(text: String, slug: String) { self.text = text; self.slug = slug }
    }

    public var blocks: [Block]
    public var notice: Notice?
    public var canSummarise: Bool
    public var canSummariseAgain: Bool
    /// The section's title over the sender's summary: "Sam's summary" with the recipient's own above it, else
    /// "Summary from Sam".
    public var senderTitle: String

    public init(blocks: [Block], notice: Notice?, canSummarise: Bool, canSummariseAgain: Bool, senderTitle: String) {
        self.blocks = blocks; self.notice = notice; self.canSummarise = canSummarise
        self.canSummariseAgain = canSummariseAgain; self.senderTitle = senderTitle
    }

    /// - Parameters:
    ///   - level: the copy's level (nil: one this build does not know, read as summary only).
    ///   - sender: the owner's summary as the copy carries it.
    ///   - own: the recipient's own summary (`ReceivedSummary`), `.none` when there is none.
    ///   - eligibility: from the copy's summary inputs (`SummaryEligibility.check`); ignored below the transcript level.
    ///   - local: the on-device provider's availability now.
    ///   - providerOnDevice: the provider this device would use is on-device (never a remote or a stub one).
    ///   - deletePending: the `ReceivedSummary` of (owner, recording) waits for its delete to be acknowledged.
    ///   - syncPaused: sync is paused for the mass-delete hold, which keeps that delete waiting until the user deals
    ///     with it in Settings → iCloud: the notice says so rather than "Try again later" (the lead's default,
    ///     2026-12-04, for Liam to confirm).
    ///   - isMaking: an own summary of this copy is being made now.
    public static func make(level: ShareLevel?, sender: StoredSummary, own: StoredSummary, eligibility: SummaryEligibility,
                            local: LanguageAvailability, providerOnDevice: Bool, deletePending: Bool,
                            syncPaused: Bool = false, senderName: String, isMaking: Bool,
                            platform: DevicePlatform = .current) -> SharedSummaryPresentation {
        let copy = SharingCopy(platform: platform)
        let hasTranscript = level?.includesTranscript ?? false
        let ownReady: RecordingSummary? = { if case .ready(let s) = own { s } else { nil } }()
        let senderReady: RecordingSummary? = { if case .ready(let s) = sender { s } else { nil } }()

        var blocks: [Block] = []
        if let ownReady { blocks.append(.own(ownReady)) }
        if let senderReady { blocks.append(.sender(senderReady, collapsed: ownReady != nil)) }

        // The common gates of both offers.
        let senderAllows: Bool = { switch sender { case .none, .declined: true; default: false } }()
        let gates = hasTranscript && eligibility == .eligible && local == .available && providerOnDevice
            && !deletePending && !isMaking
        let canSummarise = gates && senderAllows && !own.isPresent
        let canSummariseAgain = gates && own.isPresent && own != .newer

        func notice(_ text: String, _ slug: String) -> Notice { Notice(text: text, slug: slug) }
        var line: Notice?
        if isMaking {
            line = notice(SharingCopy.summarising, "summarising")
        } else if ownReady == nil, senderReady == nil {
            switch own {
            case .declined: line = notice(SharingCopy.ownDeclined, "ownDeclined")
            case .newer, .unreadable: line = notice(SharingCopy.summaryNewer, "ownNewer")
            case .none, .ready:
                switch sender {
                case .none:
                    line = hasTranscript ? notice(SharingCopy.noSenderSummary(senderName), "noSummary")
                        : notice(SharingCopy.summaryPending(senderName), "pending")
                case .declined: line = notice(SharingCopy.senderDeclined(senderName), "senderDeclined")
                case .newer, .unreadable: line = notice(SharingCopy.summaryNewer, "newer")
                case .ready: break
                }
            }
            // Why Summarise is not offered, where the user could expect it (a transcript, no summary from anyone). A
            // summary-only copy is never offered it, whatever this device can do, so its sender line stays.
            if hasTranscript, line?.slug == "noSummary" || line?.slug == "senderDeclined", !canSummarise, !isMaking {
                if eligibility == .tooShort || eligibility == .noSpeech {
                    line = notice(SharingCopy.tooShort, "tooShort")
                } else if deletePending, syncPaused {
                    line = notice(SharingCopy.summarySyncPaused, "syncPaused")
                } else if deletePending || local == .unavailable(.modelNotReady) {
                    line = notice(copy.notReadyYet, "notReady")
                } else if local != .available || !providerOnDevice {
                    line = notice(copy.cannotSummarise, "cannot")
                }
            }
        }
        let senderTitle = ownReady != nil ? SharingCopy.sendersSummary(senderName) : SharingCopy.summaryFrom(senderName)
        return SharedSummaryPresentation(blocks: blocks, notice: line, canSummarise: canSummarise,
                                         canSummariseAgain: canSummariseAgain, senderTitle: senderTitle)
    }
}

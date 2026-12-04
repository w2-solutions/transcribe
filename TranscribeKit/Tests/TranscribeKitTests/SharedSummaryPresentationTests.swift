import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The shared transcript's summary section (`sharing-ui.md` "Kit types"): the recipient's own summary first and open,
/// the sender's below and collapsed; the notices; and when Summarise and Summarise Again are offered. Neither depends
/// on the automatic-summaries switch (making one's own summary of a copy is always by hand).
@Suite("Sharing UI: shared summary presentation")
struct SharedSummaryPresentationTests {
    static func summary(_ title: String, how: RecordingSummary.How = .auto) -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.mac, provider: "fake", model: "fake",
                                             inputs: "h", promptVersion: 1, madeAt: Date(timeIntervalSince1970: 0), how: how)
        return RecordingSummary.ready(title: title, overview: "\(title) overview.", keyPoints: [], actionItems: [],
                                      method: .structured, by: by)
    }

    static func declined() -> RecordingSummary {
        let by = RecordingSummary.Provenance(device: UUID(), channel: CaptureChannel.mac, provider: "fake", model: "fake",
                                             inputs: "h", promptVersion: 1, madeAt: Date(timeIntervalSince1970: 0), how: .auto)
        return RecordingSummary.declined(.refused, method: .structured, by: by)
    }

    /// The defaults allow Summarise: transcript level, eligible, the model available on-device, nothing pending.
    func make(level: ShareLevel? = .transcript, sender: StoredSummary = .none, own: StoredSummary = .none,
              eligibility: SummaryEligibility = .eligible, local: LanguageAvailability = .available,
              onDevice: Bool = true, deletePending: Bool = false, syncPaused: Bool = false, making: Bool = false,
              platform: DevicePlatform = .iPhone) -> SharedSummaryPresentation {
        SharedSummaryPresentation.make(level: level, sender: sender, own: own, eligibility: eligibility, local: local,
                                       providerOnDevice: onDevice, deletePending: deletePending, syncPaused: syncPaused,
                                       senderName: "Sam", isMaking: making, platform: platform)
    }

    @Test func yoursFirstAndOpenTheSendersCollapsed() {
        let mine = Self.summary("Mine", how: .asked), theirs = Self.summary("Theirs")
        let both = make(sender: .ready(theirs), own: .ready(mine))
        #expect(both.blocks == [.own(mine), .sender(theirs, collapsed: true)])
        #expect(both.senderTitle == "Sam's summary" && both.notice == nil)
        #expect(!both.canSummarise, "an own summary is there")
        #expect(both.canSummariseAgain)
        let senderOnly = make(sender: .ready(theirs))
        #expect(senderOnly.blocks == [.sender(theirs, collapsed: false)] && senderOnly.senderTitle == "Summary from Sam")
        #expect(!senderOnly.canSummarise && !senderOnly.canSummariseAgain, "the sender made one: nothing to make")
    }

    @Test func noticesWithoutASummary() {
        #expect(make(level: .summary).notice?.text == "Summary pending. It appears here when Sam's devices make it.")
        #expect(make(level: .summary).canSummarise == false, "no transcript at the summary level")
        #expect(make().notice?.slug == "noSummary")
        #expect(make().notice?.text == "Sam hasn't made a summary of this recording.")
        #expect(make(sender: .declined(Self.declined())).notice?.text == "Sam's devices couldn't summarise this recording.")
        #expect(make(sender: .declined(Self.declined())).canSummarise, "a declined summary lets the recipient make one")
        #expect(make(sender: .newer).notice?.text == "Update Transcribe to read this summary.")
        #expect(make(own: .declined(Self.declined())).notice?.text == "Transcribe couldn't summarise this recording.")
        #expect(make(making: true).notice?.text == "Summarising…" && !make(making: true).canSummarise)
        #expect(make(eligibility: .tooShort).notice?.text == "Too short to summarise.")
        #expect(make(local: .unavailable(.deviceNotEligible)).notice?.text == "This iPhone can't make summaries.")
        #expect(make(local: .unavailable(.modelNotReady), platform: .mac).notice?.text
                == "Summaries aren't ready on this Mac yet. Try again later.")
    }

    /// A summary-only copy is never offered Summarise, so the device's model state is no reason to give: the sender's
    /// line stays, on every device.
    @Test func aSummaryOnlyCopyKeepsTheSendersLine() {
        let declined = StoredSummary.declined(Self.declined())
        for local in [LanguageAvailability.available, .unavailable(.deviceNotEligible), .unavailable(.modelNotReady)] {
            for level in [ShareLevel.summary, nil] {
                let p = make(level: level, sender: declined, local: local)
                #expect(p.notice?.slug == "senderDeclined", "\(local) \(String(describing: level))")
                #expect(!p.canSummarise)
                #expect(make(level: level, local: local).notice?.slug == "pending")
                #expect(make(level: level, sender: declined, eligibility: .noSpeech, local: local).notice?.slug
                        == "senderDeclined", "too short is no reason either")
            }
        }
    }

    /// The presentation takes no automatic-summaries switch at all, and with the switch off the recipient's device
    /// makes the summary when asked: the offer and the core agree.
    @MainActor @Test func summariseWorksWithAutomaticSummariesOff() async throws {
        #expect(make().canSummarise)
        let f = try await RecipientFixture.make()
        defer { f.cleanup() }
        f.r.settings.autoSummaries = false
        f.r.startSummaries()
        let copy = try #require(f.copy(f.r, f.o.r1))
        let source = try #require(f.r.shared.summarySource(copyKey: copy.key))
        let input = ShareCopyContent.summaryInput(transcriptData: copy.transcriptData, language: copy.language,
                                                  speakers: copy.speakers ?? [])
        func present() -> SharedSummaryPresentation {
            SharedSummaryPresentation.make(
                level: copy.level, sender: source.sender,
                own: RecordingSummary.read(f.r.shared.ownSummary(of: copy)?.summaryData),
                eligibility: SummaryEligibility.check(noSpeech: false, input: input),
                local: f.r.jobs.providers.onDevice.availability(), providerOnDevice: true,
                deletePending: f.r.store.receivedSummaryDeletePending(ownerKey: copy.ownerKey, recordingID: copy.recordingID),
                senderName: "Sam", isMaking: f.r.jobs.isMakingOwnSummary(copyKey: copy.key))
        }
        #expect(present().canSummarise, "offered with the switch off")
        #expect(f.r.jobs.makeOwnSummary(copyKey: copy.key) == nil)
        await f.r.jobs.drain()
        let after = present()
        guard case .own? = after.blocks.first else {
            Issue.record("no own summary after Summarise")
            return
        }
        #expect(!after.canSummarise && after.canSummariseAgain)
    }

    @Test func noSummariseWhileItsDeleteIsPending() {
        let p = make(deletePending: true)
        #expect(!p.canSummarise && !p.canSummariseAgain)
        #expect(p.notice?.text == "Summaries aren't ready on this iPhone yet. Try again later.")
        #expect(!make(own: .ready(Self.summary("Mine")), deletePending: true).canSummariseAgain)
    }

    /// The delete waits because sync is paused for the mass-delete hold (the lead's default, 2026-12-04, for Liam to
    /// confirm): the notice says so and points to Settings → iCloud, not "Try again later".
    @Test func aDeleteHeldBySyncPausedSaysSo() {
        let p = make(deletePending: true, syncPaused: true)
        #expect(!p.canSummarise && !p.canSummariseAgain)
        #expect(p.notice?.slug == "syncPaused")
        #expect(p.notice?.text == "Sync with iCloud is paused, so your summary can't be made yet. Check Settings → iCloud.")
        #expect(make(syncPaused: true).canSummarise, "a pause with no delete waiting holds nothing")
        #expect(make(sender: .declined(Self.summary("x")), deletePending: true, syncPaused: true).notice?.slug == "syncPaused")
    }

    @Test func noSummariseWithARemoteProvider() {
        let p = make(onDevice: false)
        #expect(!p.canSummarise && p.notice?.slug == "cannot")
        #expect(!make(own: .ready(Self.summary("Mine")), onDevice: false).canSummariseAgain)
    }

    @Test func eachGateHoldsBothOffers() {
        let mine = StoredSummary.ready(Self.summary("Mine"))
        for p in [make(level: .summary), make(level: nil), make(eligibility: .noSpeech), make(local: .unavailable(.modelNotReady)),
                  make(onDevice: false), make(deletePending: true), make(making: true)] {
            #expect(!p.canSummarise)
        }
        for p in [make(level: .summary, own: mine), make(own: mine, eligibility: .tooShort),
                  make(own: mine, local: .unavailable(.appleIntelligenceOff)), make(own: mine, making: true),
                  make(own: .newer)] {
            #expect(!p.canSummariseAgain)
        }
        #expect(make(level: .audio).canSummarise && make(level: .audio, own: mine).canSummariseAgain)
    }
}

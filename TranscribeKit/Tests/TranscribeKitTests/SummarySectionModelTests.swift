import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Summary section's pure model (`SummarySectionModel.make`, `summaries-ui.md` "Mapping"): one case per row of the
/// mapping, the waits, the provenance line and the expand rule.
@Suite struct SummarySectionModelTests {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let en = Locale(identifier: "en_US")
    static let me = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
    static let macID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AC")!
    static let phone = DeviceCopy(platform: .iPhone)
    static let mac = DeviceCopy(platform: .mac)

    static func summary(overview: String = "Karan and Liam tested the app.", keyPoints: [String] = [],
                        decisions: [String] = [], actions: [RecordingSummary.ActionItem] = [], partial: Bool? = nil,
                        device: UUID = macID, channel: String = "mac") -> RecordingSummary {
        RecordingSummary.ready(
            title: "Testing", overview: overview, keyPoints: keyPoints, decisions: decisions, actionItems: actions,
            partial: partial, method: .structured,
            by: .init(device: device, channel: channel, provider: "apple", model: "apple.core3", inputs: "h",
                      promptVersion: 1, madeAt: now, how: .auto))
    }

    static func make(_ status: SummaryStatus, copy: DeviceCopy = phone, selfID: UUID? = me,
                     askedDeclined: SummaryAskedDecline? = nil) -> SummarySectionModel? {
        SummarySectionModel.make(status: status, copy: copy, selfDeviceID: selfID, now: now, askedDeclined: askedDeclined,
                                 locale: en)
    }

    /// The status line of a model without a summary: text, slug, progress and action.
    static func line(_ status: SummaryStatus, copy: DeviceCopy = phone) -> SummarySectionModel.Status? {
        guard let m = make(status, copy: copy) else { return nil }
        #expect(m.summary == nil && m.madeOn == nil && !m.canExpand && !m.showsPartialNote)
        #expect(m.status?.inHeader == false)
        #expect(m.slug == m.status?.slug)
        return m.status
    }

    static func info(_ platform: DevicePlatform, ago: TimeInterval) -> DeviceInfo {
        DeviceInfo(id: macID, platform: platform, activeAt: now.addingTimeInterval(-ago))
    }

    // MARK: Mapping rows

    @Test func noneHasNoSection() {
        #expect(Self.make(.none) == nil)
    }

    @Test func tooShortNewerUnreadable() {
        #expect(Self.line(.tooShort) == .init(text: "Too short to summarise.", slug: "tooShort"))
        #expect(Self.line(.newer) == .init(text: "Update Transcribe to read this summary.", slug: "newer"))
        #expect(Self.line(.unreadable) == .init(text: "This summary can't be read.", slug: "unreadable"))
    }

    @Test func readyShowsTheSummary() throws {
        let s = Self.summary()
        let m = try #require(Self.make(.ready(s, update: nil)))
        #expect(m.summary == s && m.slug == "ready" && m.status == nil)
        #expect(m.madeOn == "Made by Apple's model on your Mac.")
        #expect(m.provenance == "Apple's model · your Mac")
        #expect(!m.showsPartialNote && !m.canExpand && m.retryRow == nil)
    }

    @Test func readyUpdatingShowsProgressInTheHeader() throws {
        let m = try #require(Self.make(.ready(Self.summary(), update: .updating(.reading(part: 1, of: 3)))))
        #expect(m.summary != nil && m.slug == "updating")
        #expect(m.status == .init(text: "Updating…", slug: "updating", progress: true, inHeader: true))
    }

    @Test func readyStaleSaysWillUpdate() throws {
        let m = try #require(Self.make(.ready(Self.summary(), update: .willUpdate)))
        #expect(m.summary != nil && m.slug == "stale")
        #expect(m.status == .init(text: "Will update", slug: "stale", inHeader: true))
    }

    @Test func declinedOffersTryAgainOnlyWhenItCan() {
        let refused = RecordingSummary.declined(.refused, method: .structured, by: Self.summary().by)
        #expect(Self.line(.declined(refused, canRetry: true))
                == .init(text: "The model wouldn't summarise this conversation.", slug: "declined", action: .tryAgain))
        #expect(Self.line(.declined(refused, canRetry: false))
                == .init(text: "The model wouldn't summarise this conversation.", slug: "declined"))
        let language = RecordingSummary.declined(.language, method: .structured, by: Self.summary().by)
        #expect(Self.line(.declined(language, canRetry: false))?.text == "Summaries aren't available in this recording's language.")
    }

    /// Final review: Try Again on a declined summary shows progress and offers neither Try Again nor Summarise Again
    /// while it runs (the resolved status, then the section).
    @Test func aDeclinedSummaryBeingTriedAgainShowsProgressAndNoButtons() {
        let refused = RecordingSummary.declined(.refused, method: .structured, by: Self.summary().by)
        let status = SummaryStatus.resolve(.init(stored: .declined(refused), running: .reading(part: 1, of: 2)))
        #expect(Self.line(status) == .init(text: "Summarising… part 1 of 2", slug: "summarising", progress: true))
        #expect(!SummarySectionModel.offersSummariseAgain(status: status, available: true))
    }

    @Test func makingShowsTheParts() {
        #expect(Self.line(.making(.preparing)) == .init(text: "Summarising…", slug: "summarising", progress: true))
        #expect(Self.line(.making(.reading(part: 2, of: 5)))
                == .init(text: "Summarising… part 2 of 5", slug: "summarising", progress: true))
    }

    @Test func heldShowsTheHoldsLine() {
        #expect(Self.line(.held(.busy)) == .init(text: "The summary will be made in a moment.", slug: "hold.busy"))
        #expect(Self.line(.held(.inLine)) == .init(text: "The summary will be made in a moment.", slug: "hold.inLine"))
        #expect(Self.line(.held(.lowPower)) == .init(text: "The summary waits while Low Power Mode is on.", slug: "hold.lowPower"))
        #expect(Self.line(.held(.hot)) == .init(text: "The summary waits until your iPhone cools down.", slug: "hold.hot"))
        #expect(Self.line(.held(.hot), copy: Self.mac)?.text == "The summary waits until your Mac cools down.")
        #expect(Self.line(.held(.namesChanging))
                == .init(text: "The summary will update in a moment.", slug: "hold.namesChanging"))
        #expect(Self.line(.held(.inFrontOnly))
                == .init(text: "The summary is made while Transcribe is open.", slug: "hold.inFrontOnly"))
        for hold in SummaryHold.allCases { #expect(Self.line(.held(hold))?.action == nil) }
    }

    @Test func failedOffersTryAgainOnlyWhenItCan() {
        #expect(Self.line(.failed(.model, canRetry: true))
                == .init(text: "Couldn't make a summary.", slug: "failed.model", action: .tryAgain))
        #expect(Self.line(.failed(.unknown, canRetry: false))
                == .init(text: "Couldn't make a summary.", slug: "failed.unknown"))
        #expect(SummarySectionModel.Action.tryAgain.title(SummaryCopy(platform: .iPhone)) == "Try again")
        #expect(SummarySectionModel.Action.tryAgain.title(SummaryCopy(platform: .mac)) == "Try Again")
        #expect(SummarySectionModel.Action.summarise.title(SummaryCopy(platform: .mac)) == "Summarise")
    }

    @Test func notHereSaysWhatToDoHere() {
        #expect(Self.line(.notHere(.appleIntelligenceOff))
                == .init(text: "Turn on Apple Intelligence in Settings to make summaries on this iPhone.",
                         slug: "noModel.appleIntelligenceOff"))
        #expect(Self.line(.notHere(.appleIntelligenceOff), copy: Self.mac)?.text
                == "Turn on Apple Intelligence in System Settings to make summaries on this Mac.")
        #expect(Self.line(.notHere(.modelNotReady))
                == .init(text: "Apple Intelligence is still getting ready on this iPhone. Summaries start when it's done.",
                         slug: "noModel.modelNotReady"))
    }

    @Test func offOffersSummariseOnlyWhenThisDeviceCan() {
        #expect(Self.line(.off(canSummarise: true))
                == .init(text: "Automatic summaries are off.", slug: "off", action: .summarise))
        #expect(Self.line(.off(canSummarise: false)) == .init(text: "Automatic summaries are off.", slug: "off"))
    }

    // MARK: Waits

    @Test func everyWaitHasItsSlugAndLine() {
        let mac = Self.info(.mac, ago: 300)
        let cases: [(SummaryWait, String, String)] = [
            (.elsewhere(mac, model: "qwen3:14b", until: Self.now), "making", "qwen3:14b on your Mac will make this summary soon."),
            (.working(mac, model: "qwen3:14b"), "working", "Your Mac is making this summary."),
            (.waitingHigher(mac, model: "qwen3:14b", until: Self.now.addingTimeInterval(300)), "waitingHigher",
             "Waiting up to 5 minutes for qwen3:14b on your Mac before using the next model that's ready."),
            (.offElsewhere(mac), "offElsewhere", "Summaries are off on your Mac. Turn them on in Transcribe's Settings there."),
            (.aiOffElsewhere(mac), "aiOffElsewhere", "Your Mac can make the summary once Apple Intelligence is turned on there."),
            (.preparingElsewhere(mac), "preparingElsewhere",
             "Apple Intelligence is still getting ready on your Mac. The summary is made when it's done."),
            (.needsSync, "needsSync",
             "This iPhone can't make summaries. Turn on Sync with iCloud to get them from a Mac or iPhone that can."),
            (.noModel, "noModel", "No model is ready to make this summary. Summaries start when one is."),
        ]
        for (wait, slug, text) in cases {
            #expect(Self.line(.elsewhere(wait)) == .init(text: text, slug: slug), "\(slug)")
        }
    }

    @Test func waitingWithAndWithoutALastActiveTime() {
        #expect(Self.line(.elsewhere(.notOpen(Self.info(.mac, ago: 2 * 3600), model: "Apple's model")))
                == .init(text: "Apple's model on your Mac will make this summary when Transcribe is open there; last active 2 hours ago.",
                         slug: "waiting"))
        // The other device's clock runs ahead of this one's: no "last active".
        #expect(Self.line(.elsewhere(.notOpen(Self.info(.mac, ago: -60), model: "Apple's model")))
                == .init(text: "Apple's model on your Mac will make this summary when Transcribe is open there.", slug: "waiting"))
    }

    @Test func nounsForIPhoneIPadAndMac() {
        for (platform, noun) in [(DevicePlatform.iPhone, "iPhone"), (.iPad, "iPad"), (.mac, "Mac")] {
            let copy = DeviceCopy(platform: platform)
            #expect(Self.line(.elsewhere(.needsSync), copy: copy)?.text
                    == "This \(noun) can't make summaries. Turn on Sync with iCloud to get them from a Mac or iPhone that can.")
            #expect(Self.line(.held(.hot), copy: copy)?.text == "The summary waits until your \(noun) cools down.")
            // The other device is "your other {device}" when it is of this kind.
            for other in DevicePlatform.allCases {
                let name = other == platform ? "your other \(other.noun)" : "your \(other.noun)"
                #expect(Self.line(.elsewhere(.elsewhere(Self.info(other, ago: 60), model: "Apple's model", until: Self.now)),
                                  copy: copy)?.text
                        == "Apple's model on \(name) will make this summary soon.")
            }
        }
    }

    /// This device's switch is off but another device is making it: the resolved status is the wait, never "off".
    @Test func offButAnotherDeviceWillMakeItShowsTheWait() {
        let wait = SummaryWait.elsewhere(Self.info(.mac, ago: 60), model: "Apple's model", until: Self.now)
        let status = SummaryStatus.resolve(.init(here: .off, available: true, wait: wait))
        #expect(status == .elsewhere(wait))
        #expect(Self.line(status)?.slug == "making")
        // With no other device it is off, with Summarise.
        let alone = SummaryStatus.resolve(.init(here: .off, available: true, wait: .noModel))
        #expect(Self.line(alone) == .init(text: "Automatic summaries are off.", slug: "off", action: .summarise))
    }

    // MARK: Provenance, expand, partial

    @Test func madeOnThisVersusYourOtherMac() throws {
        let mine = Self.summary(device: Self.me, channel: "mac")
        #expect(try #require(Self.make(.ready(mine, update: nil), copy: Self.mac)).madeOn
                == "Made by Apple's model on this Mac.")
        #expect(try #require(Self.make(.ready(mine, update: nil), copy: Self.mac)).provenance
                == "Apple's model · this Mac")
        let other = Self.summary(device: Self.macID, channel: "mac")
        #expect(try #require(Self.make(.ready(other, update: nil), copy: Self.mac)).madeOn
                == "Made by Apple's model on your other Mac.")
        #expect(try #require(Self.make(.ready(other, update: nil), copy: Self.mac)).provenance
                == "Apple's model · your other Mac")
        #expect(try #require(Self.make(.ready(other, update: nil), copy: Self.phone)).madeOn
                == "Made by Apple's model on your Mac.")
        let phoneMade = Self.summary(device: Self.macID, channel: "iphone")
        #expect(try #require(Self.make(.ready(phoneMade, update: nil), copy: Self.mac)).madeOn
                == "Made by Apple's model on your iPhone.")
        #expect(try #require(Self.make(.ready(phoneMade, update: nil), copy: Self.mac)).provenance
                == "Apple's model · your iPhone")
    }

    /// The redesign (2026-12-11): only a list makes a summary expand in the model; a long overview expands through
    /// the view's measure, and the partial note shows collapsed too.
    @Test func canExpandRule() {
        #expect(!SummarySectionModel.canExpand(Self.summary()))
        #expect(SummarySectionModel.canExpand(Self.summary(keyPoints: ["a"])))
        #expect(SummarySectionModel.canExpand(Self.summary(decisions: ["a"])))
        #expect(SummarySectionModel.canExpand(Self.summary(actions: [.init(text: "a")])))
        // Blank items are not drawn, so they open nothing.
        #expect(!SummarySectionModel.canExpand(Self.summary(keyPoints: ["  "], actions: [.init(text: "\n")])))
        #expect(!SummarySectionModel.canExpand(Self.summary(overview: String(repeating: "a", count: 241))))
        #expect(Self.make(.ready(Self.summary(keyPoints: ["a"]), update: nil))?.canExpand == true)
        #expect(!SummarySectionModel.canExpand(Self.summary(partial: true)))
    }

    /// A list-less summary with a mid-length overview (over three iPhone lines, under the limit) cannot expand, so it
    /// shows whole from the start: the overview uncut and where it was made. One that can expand shows whole only
    /// when expanded. A short partial summary expands to its note and provenance (M14 review).
    @Test func aSummaryThatCannotExpandShowsWhole() throws {
        let mid = "Karan and Liam went over the supplier quote and the drawing revisions for the north wing, and agreed "
            + "to meet again once the quote arrives on Friday to confirm the order."
        #expect(mid.count > 135 && mid.count <= 240)
        let plain = try #require(Self.make(.ready(Self.summary(overview: mid), update: nil)))
        #expect(!plain.canExpand)
        #expect(plain.showsWhole(expanded: false))
        #expect(plain.madeOn != nil && plain.provenance != nil)
        // The view measured the overview cut at three lines: Show more, collapsed until expanded.
        #expect(!plain.showsWhole(expanded: false, overviewCut: true))
        #expect(plain.showsWhole(expanded: true, overviewCut: true))
        // A partial summary with nothing else shows whole, its note in the footer (collapsed too).
        let partial = try #require(Self.make(.ready(Self.summary(overview: mid, partial: true), update: nil)))
        #expect(!partial.canExpand && partial.showsPartialNote && partial.provenance != nil)
        #expect(partial.showsWhole(expanded: false))
        let listed = try #require(Self.make(.ready(Self.summary(keyPoints: ["a"]), update: nil)))
        #expect(!listed.showsWhole(expanded: false) && listed.showsWhole(expanded: true))
    }

    @Test func partialNoteOnlyForAPartialSummary() {
        #expect(Self.make(.ready(Self.summary(partial: true), update: nil))?.showsPartialNote == true)
        #expect(Self.make(.ready(Self.summary(partial: false), update: nil))?.showsPartialNote == false)
        #expect(Self.make(.ready(Self.summary(), update: nil))?.showsPartialNote == false)
    }

    /// Summarise Again by hand that the model declined over a ready summary: the summary stays, with the declined line.
    @Test func aDeclinedRemakeByHandKeepsTheSummaryAndSaysSo() throws {
        let s = Self.summary()
        let decline = SummaryAskedDecline(reason: .refused, over: s.by)
        let m = try #require(Self.make(.ready(s, update: nil), askedDeclined: decline))
        #expect(m.summary == s && m.slug == "declined")
        #expect(m.status == .init(text: "The model wouldn't summarise this conversation.", slug: "declined"))
        // A new run making it again wins.
        let updating = try #require(Self.make(.ready(s, update: .updating(.preparing)), askedDeclined: decline))
        #expect(updating.slug == "updating")
    }

    /// The decline is about the summary it was declined over: under a later one (a remake, or one from another device
    /// through sync) it is ignored, so that summary reads ready, or "Will update" when it goes stale.
    @Test func aDeclineByHandIsIgnoredUnderALaterSummary() throws {
        let old = Self.summary()
        let decline = SummaryAskedDecline(reason: .refused, over: old.by)
        let later = Self.summary(overview: "Made again.", device: UUID())
        #expect(later.by != old.by)
        let m = try #require(Self.make(.ready(later, update: nil), askedDeclined: decline))
        #expect(m.summary == later && m.slug == "ready" && m.status == nil)
        let stale = try #require(Self.make(.ready(later, update: .willUpdate), askedDeclined: decline))
        #expect(stale.slug == "stale" && stale.status?.inHeader == true)
    }

    /// The overview a row (O1) and the collapsed section read: a ready summary's, trimmed; nothing else gives one.
    @Test func overviewOnlyFromAReadySummary() {
        #expect(SummarySectionModel.overview(.ready(Self.summary(overview: "  Hello.\n"))) == "Hello.")
        #expect(SummarySectionModel.overview(.ready(Self.summary(overview: "  "))) == nil)
        let declined = RecordingSummary.declined(.refused, method: .structured, by: Self.summary().by)
        #expect(SummarySectionModel.overview(.declined(declined)) == nil)
        #expect(SummarySectionModel.overview(.newer) == nil)
        #expect(SummarySectionModel.overview(.unreadable) == nil)
        #expect(SummarySectionModel.overview(.none) == nil)
    }

    /// ⋯ Summarise Again (M14): only while this device's provider is available, for an eligible recording whose
    /// summary is not being made now and is not from a newer build; an unknown status offers nothing.
    @Test func summariseAgainOnlyWhenThisDeviceCanMakeIt() {
        let s = Self.summary()
        let declined = RecordingSummary.declined(.refused, method: .structured, by: s.by)
        let offered: [SummaryStatus] = [
            .ready(s, update: nil), .ready(s, update: .willUpdate), .declined(declined, canRetry: true),
            .held(.lowPower), .failed(.model, canRetry: true), .elsewhere(.needsSync), .notHere(.modelNotReady),
            .off(canSummarise: true),
        ]
        for status in offered {
            #expect(SummarySectionModel.offersSummariseAgain(status: status, available: true), "\(status)")
            #expect(!SummarySectionModel.offersSummariseAgain(status: status, available: false), "\(status)")
        }
        let never: [SummaryStatus?] = [
            // An unreadable summary is never replaced (`SummaryJobs.nextJob` drops a by-hand request for it).
            nil, SummaryStatus.none, .tooShort, .newer, .unreadable, .making(.preparing),
            .ready(s, update: .updating(.reading(part: 1, of: 2))),
        ]
        for status in never {
            #expect(!SummarySectionModel.offersSummariseAgain(status: status, available: true), "\(String(describing: status))")
        }
    }
}

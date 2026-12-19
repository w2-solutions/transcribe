import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A shared transcript's summaries (`sharing-ui.md` "The shared transcript", `SharedSummaryPresentation`): the
/// recipient's own summary first and open ("Your summary"), the sender's below it, collapsed under "Sam's summary" (or
/// open alone under "Summary from Sam"); one quiet line when there is none to read ("Summary pending…", "Sam hasn't made
/// a summary of this recording.") or why Summarise is not offered; and Summarise when this device may make the
/// recipient's own (by hand only, on-device only, whatever the automatic switch says; Liam, 2026-12-03). The sender's
/// later summary never replaces the recipient's own: both show, the own one first.
///
/// Drawn as the user's own Summary section is (`SummarySection`, redesigned 2026-12-11): a soft card, the lists with
/// their symbols, and under each summary its provenance line ("Apple's model · this iPhone", or "qwen3:14b · Sam's
/// Mac" for the sender's). Summarise Again here stays one item in ⋯ with no choice of model: another person's
/// transcript is only ever given to Apple's model (`model-providers.md` §4 "Shared copies").
///
/// The own summary is read through a query on its `ReceivedSummary` row, so one made here or synced from another of
/// the user's devices shows at once. Whether the copy is long enough to summarise is worked out off the main actor
/// (the transcript is decoded there), once per copy content.
struct SharedSummarySection: View {
    let copy: SharedCopy
    let senderName: String
    /// The iPhone's "Chat about this recording", only while chat can run for this copy.
    var onChat: (() -> Void)? = nil
    /// The Mac inspector's Summary tab: the tab pads its content itself, so the section starts where the user's own
    /// Summary does (`SummarySection.fillsTab`).
    var fillsTab = false

    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var own: [ReceivedSummary]
    @State private var eligibility: SummaryEligibility?
    @State private var senderOpen = false
    @State private var refusal: String?

    init(copy: SharedCopy, senderName: String, onChat: (() -> Void)? = nil, fillsTab: Bool = false) {
        self.copy = copy
        self.senderName = senderName
        self.onChat = onChat
        self.fillsTab = fillsTab
        let id = ReceivedSummaryID.id(ownerKey: copy.ownerKey, recordingID: copy.recordingID)
        _own = Query(filter: #Predicate<ReceivedSummary> { $0.id == id })
    }

    var body: some View {
        let p = presentation
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(p.blocks.enumerated()), id: \.offset) { i, block in
                switch block {
                case .own(let summary):
                    blockTitle(SharingCopy.yourSummary, first: i == 0)
                    SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summaryOwn,
                                      provenance: provenance(summary, sender: nil),
                                      provenanceID: AX.SharedTranscript.summaryOwnMadeBy)
                case .sender(let summary, let collapsed):
                    if collapsed {
                        if i > 0 { SummaryFooterDivider() }
                        senderToggle(p.senderTitle)
                        if senderOpen {
                            SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summarySender,
                                              provenance: provenance(summary, sender: senderName),
                                              provenanceID: AX.SharedTranscript.summarySenderMadeBy)
                                .transition(.opacity)
                        }
                    } else {
                        blockTitle(p.senderTitle, first: i == 0)
                        SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summarySender,
                                          provenance: provenance(summary, sender: senderName),
                                          provenanceID: AX.SharedTranscript.summarySenderMadeBy)
                    }
                }
            }
            if p.blocks.isEmpty {
                blockTitle(SummaryCopy.sectionTitle, first: true)
            } else {
                SummaryMetaLine(text: SummaryCopy.checkDetailsLine, id: AX.SharedTranscript.summaryCheckDetails)
            }
            if let notice = p.notice {
                noticeLine(notice)
            }
            if let refusal {
                Text(refusal)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .staticTextOnMac()
            }
            if p.canSummarise {
                SummaryPillButton(title: SharingCopy.summarise, systemImage: nil) { summarise() }
                    .accessibilityIdentifier(AX.SharedTranscript.summarise)
            }
            if let onChat {
                SummaryPillButton(title: SummaryCopy().chatAboutThisRecording,
                                  systemImage: "bubble.left.and.text.bubble.right", action: onChat)
                    .accessibilityIdentifier(AX.Transcript.Summary.chat)
            }
        }
        .summaryCard()
        .padding(.top, fillsTab ? 0 : 10)
        .padding(.bottom, 6)
        .overlay(alignment: .topLeading) {
            // UI tests: the eligibility check has finished, so Summarise shows now if it ever will.
            if env.config.uiTesting, eligibility != nil {
                Color.clear
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("Summary checked")
                    .accessibilityIdentifier(AX.SharedTranscript.summaryChecked)
            }
        }
        .macStateProbe(AX.SharedTranscript.summaryState, value: slug(p))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SummaryCopy.sectionTitle)
        .accessibilityValue(slug(p))
        .accessibilityIdentifier(AX.SharedTranscript.summarySection)
        .task(id: copy.contentHash) { await checkEligibility() }
    }

    // MARK: State

    private var presentation: SharedSummaryPresentation {
        Self.presentation(env: env, copy: copy, senderName: senderName, ownData: own.first?.summaryData,
                          eligibility: eligibility)
    }

    /// What the section shows and offers for `copy` now (also read by ⋯ Summarise Again). `eligibility` nil: not
    /// worked out yet, so read as eligible with nothing offered (Summarise never flashes on a copy too short).
    static func presentation(env: AppEnvironment, copy: SharedCopy, senderName: String, ownData: Data?,
                             eligibility: SummaryEligibility?) -> SharedSummaryPresentation {
        let jobs = env.summaries
        _ = jobs?.revision
        _ = env.providers?.availabilityRevision
        _ = env.ranking?.effective
        // Apple's model on this device, or one of the user's Claude models, summarises another person's transcript,
        // only while its row is in this device's list (`claude-summaries.md` "Shared copies"); never a model server.
        let ready = jobs?.sharedModelReady == true
        let local: LanguageAvailability = ready ? .available
            : (env.providers?.onDevice.availability() ?? .unavailable(.notSetUp))
        let onDevice = ready || (env.providers != nil && env.ranking?.hasOwnAppleRow == true)
        return SharedSummaryPresentation.make(
            level: copy.level,
            sender: ShareCopyContent.readSentSummary(copy.summaryData),
            own: RecordingSummary.read(ownData),
            eligibility: eligibility ?? .eligible,
            local: local, providerOnDevice: onDevice,
            deletePending: env.sharedWithMe?.ownSummaryDeletePending(copy) ?? false,
            syncPaused: env.sync?.status == .paused(.massDelete),
            senderName: senderName,
            isMaking: jobs?.isMakingOwnSummary(copyKey: copy.key) ?? false)
            .offeringNothingUntilChecked(eligibility == nil)
    }

    /// The section's value for UI tests: the notice's slug, else "summaries" when one shows, else "none".
    private func slug(_ p: SharedSummaryPresentation) -> String {
        p.notice?.slug ?? (p.blocks.isEmpty ? "none" : "summaries")
    }

    /// The copy's summary inputs, off the main actor: too short or no speech means no Summarise (and says so).
    private func checkEligibility() async {
        guard copy.level?.includesTranscript == true else { eligibility = .noSpeech; return }
        let data = copy.transcriptData, language = copy.language, speakers = copy.speakers ?? []
        let checked = await Task.detached {
            SummaryEligibility.check(noSpeech: false,
                                     input: ShareCopyContent.summaryInput(transcriptData: data, language: language,
                                                                          speakers: speakers))
        }.value
        guard !Task.isCancelled else { return }
        eligibility = checked
    }

    private func summarise() {
        refusal = Self.summarise(env, copy: copy)
    }

    /// Summarise and Summarise Again: asks for the recipient's own summary; the words of a refusal, else nil.
    static func summarise(_ env: AppEnvironment, copy: SharedCopy) -> String? {
        guard let jobs = env.summaries else { return nil }
        return jobs.makeOwnSummary(copyKey: copy.key).map(text)
    }

    /// Why Summarise was refused when asked (the section's own notice usually says so first).
    static func text(_ refusal: OwnSummaryRefusal) -> String {
        let copy = SharingCopy(platform: .current)
        switch refusal {
        case .noCopy, .noTranscript, .senderHasSummary: return copy.cannotSummarise
        case .notOnDevice, .unavailable: return copy.cannotSummarise
        case .deletePending: return copy.notReadyYet
        }
    }

    // MARK: Pieces

    /// The provenance line under a summary: the recipient's own names this device or their other one; the sender's
    /// names the sender's device kind.
    private func provenance(_ summary: RecordingSummary, sender: String?) -> (line: String, spoken: String) {
        env.copy.sharedSummaryProvenance(summary.by, sender: sender, selfDeviceID: env.summaries?.deviceID)
    }

    /// A block's title: the card's header for the first (with the section's symbol), a title under a hairline after.
    @ViewBuilder
    private func blockTitle(_ text: String, first: Bool) -> some View {
        if first {
            SummaryCardHeader(title: text) { EmptyView() }
        } else {
            SummaryFooterDivider()
            Text(text)
                .font(DS.Typo.subheadline.weight(.semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(minHeight: 22)
                .accessibilityAddTraits(.isHeader)
                .staticTextOnMac()
        }
    }

    /// "Sam's summary" under the recipient's own: the same full-width control as Show more, which opens and closes it.
    private func senderToggle(_ title: String) -> some View {
        SummaryDisclosureButton(title: title, expanded: senderOpen) {
            withAnimation(reduceMotion ? nil : .snappy) { senderOpen.toggle() }
        }
        .accessibilityValue(senderOpen ? SummaryCopy.expanded : SummaryCopy.collapsed)
        .accessibilityIdentifier(AX.SharedTranscript.summarySenderToggle)
    }

    private func noticeLine(_ notice: SharedSummaryPresentation.Notice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if notice.slug == "summarising" {
                MetaLineSpinner()
                    .accessibilityIdentifier(AX.SharedTranscript.summarising)
            }
            Text(notice.text)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(notice.text)
                .accessibilityValue(notice.slug)
                .accessibilityIdentifier(AX.SharedTranscript.summariseNote)
                .staticTextOnMac()
        }
    }
}

private extension SharedSummaryPresentation {
    /// Before the copy's length is known (worked out off the main actor): Summarise is not offered yet, so it never
    /// flashes on a copy too short to summarise.
    func offeringNothingUntilChecked(_ unchecked: Bool) -> SharedSummaryPresentation {
        guard unchecked else { return self }
        var p = self
        p.canSummarise = false
        p.canSummariseAgain = false
        return p
    }
}

/// One summary: the overview as the lead paragraph, then its labelled lists, as the user's own Summary section draws
/// them (`SummaryLists`), the overview under `id` (its label is the overview), then its provenance line under
/// `provenanceID` (label "Made by Apple's model on this iPhone.").
struct SharedSummaryBody: View {
    let summary: RecordingSummary
    let id: String
    var provenance: (line: String, spoken: String)?
    var provenanceID: String?
    @State private var closed: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
            if !overview.isEmpty {
                SummaryOverviewText(text: overview, lineLimit: nil, fades: false)
                    .textSelection(.enabled)
                    .accessibilityLabel(overview)
                    .accessibilityIdentifier(id)
                    .staticTextOnMac()
            }
            SummaryLists(summary: summary, closed: $closed)
            #if os(macOS)
            // One line, as the user's own summary's heading row: what made it at the left, Collapse All at the lists'
            // right edge (under the lists on a line of its own it began 4 pt in from them, by its own padding).
            if provenance != nil || SummaryLists.hasLists(summary) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    provenanceLine
                    Spacer(minLength: 0)
                    if SummaryLists.hasLists(summary) {
                        SummaryCollapseAll(keys: SummaryLists.allKeys(summary), closed: $closed)
                            .padding(.trailing, -4)
                    }
                }
            }
            #else
            if SummaryLists.hasLists(summary) {
                SummaryCollapseAll(keys: SummaryLists.allKeys(summary), closed: $closed)
            }
            provenanceLine
            #endif
        }
    }

    @ViewBuilder private var provenanceLine: some View {
        if let provenance {
            SummaryProvenanceLabel(text: provenance.line, isMenu: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(provenance.spoken)
                .optionalAccessibilityIdentifier(provenanceID)
                .staticTextOnMac()
        }
    }
}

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
/// The own summary is read through a query on its `ReceivedSummary` row, so one made here or synced from another of
/// the user's devices shows at once. Whether the copy is long enough to summarise is worked out off the main actor
/// (the transcript is decoded there), once per copy content.
struct SharedSummarySection: View {
    let copy: SharedCopy
    let senderName: String
    /// The iPhone's "Chat about this recording", only while chat can run for this copy.
    var onChat: (() -> Void)? = nil

    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var own: [ReceivedSummary]
    @State private var eligibility: SummaryEligibility?
    @State private var senderOpen = false
    @State private var refusal: String?

    init(copy: SharedCopy, senderName: String, onChat: (() -> Void)? = nil) {
        self.copy = copy
        self.senderName = senderName
        self.onChat = onChat
        let id = ReceivedSummaryID.id(ownerKey: copy.ownerKey, recordingID: copy.recordingID)
        _own = Query(filter: #Predicate<ReceivedSummary> { $0.id == id })
    }

    var body: some View {
        let p = presentation
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(p.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .own(let summary):
                    blockTitle(SharingCopy.yourSummary)
                    SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summaryOwn)
                case .sender(let summary, let collapsed):
                    if collapsed {
                        senderToggle(p.senderTitle)
                        if senderOpen {
                            SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summarySender)
                                .transition(.opacity)
                        }
                    } else {
                        blockTitle(p.senderTitle)
                        SharedSummaryBody(summary: summary, id: AX.SharedTranscript.summarySender)
                    }
                }
            }
            if p.blocks.isEmpty {
                blockTitle(SummaryCopy.sectionTitle)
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
                textButton(SharingCopy.summarise, id: AX.SharedTranscript.summarise) { summarise() }
            }
            if let onChat {
                textButton(SummaryCopy().chatAboutThisRecording, id: AX.Transcript.Summary.chat,
                           systemImage: "bubble.left.and.text.bubble.right", action: onChat)
            }
            Rectangle()
                .fill(DS.Colour.divider)
                .frame(height: 1)
                .padding(.top, 6)
                .accessibilityHidden(true)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        let local = env.providers?.onDevice.availability() ?? .unavailable(.notSetUp)
        // Another person's transcript only ever goes to Apple's model on this device, and only while this device's
        // Apple row is in its list (`model-providers.md` §4 "Shared copies").
        _ = env.ranking?.effective
        let onDevice = env.providers != nil && env.ranking?.hasOwnAppleRow == true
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

    private func blockTitle(_ text: String) -> some View {
        Text(text)
            .font(DS.Typo.subheadline.weight(.semibold))
            .foregroundStyle(DS.Colour.ink)
            .frame(minHeight: 28)
            .accessibilityAddTraits(.isHeader)
            .staticTextOnMac()
    }

    /// "Sam's summary" under the recipient's own: a button that opens and closes it.
    private func senderToggle(_ title: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { senderOpen.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                    .font(DS.Typo.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .rotationEffect(.degrees(senderOpen ? 180 : 0))
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 28)
            .phoneHitHeight(drawn: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
        .accessibilityLabel(title)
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

    private func textButton(_ title: String, id: String, systemImage: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
            .font(DS.Typo.meta.weight(.semibold))
            .foregroundStyle(DS.Colour.ink)
            .phoneHitHeight(drawn: 20)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityIdentifier(id)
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

/// One summary as text: the overview, then key points, decisions and action items, as the user's own Summary section
/// draws them (`SummarySection`), the overview under `id` (its label is the overview).
struct SharedSummaryBody: View {
    let summary: RecordingSummary
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
            if !overview.isEmpty {
                Text(overview)
                    .font(DS.Typo.cardBody)
                    .lineSpacing(3)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityLabel(overview)
                    .accessibilityIdentifier(id)
                    .staticTextOnMac()
            }
            list(SummaryCopy.keyPoints, items: summary.keyPoints.map { AttributedString($0) })
            list(SummaryCopy.decisions, items: summary.decisions.map { AttributedString($0) })
            list(SummaryCopy.actionItems, items: summary.actionItems.map(Self.actionItem))
        }
    }

    private static func actionItem(_ item: RecordingSummary.ActionItem) -> AttributedString {
        var text = AttributedString(item.text)
        let owner = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !owner.isEmpty {
            var who = AttributedString(SummaryCopy.owner(owner))
            who.foregroundColor = DS.Colour.secondary
            text += who
        }
        return text
    }

    @ViewBuilder
    private func list(_ heading: String, items: [AttributedString]) -> some View {
        let shown = items.filter { !String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .font(DS.Typo.meta.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "•")
                            .foregroundStyle(DS.Colour.secondary)
                            .accessibilityHidden(true)
                        Text(item)
                            .foregroundStyle(DS.Colour.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .font(DS.Typo.cardBody)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(item))
                }
            }
            .padding(.top, 4)
        }
    }
}

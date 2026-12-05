import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's Summary section (`summaries-ui.md` "Decisions: the Summary section"), in the header after the tags
/// line on the ready layout. No card: a "Summary" header row, the content on the plain ground, one hairline under it.
/// What it shows is `SummarySectionModel.make` over `SummaryJobs.viewStatus(of:)` (which never hashes a transcript on
/// the main actor); nil from either means no section. Collapsed each time a transcript opens (the overview in three
/// lines); a summary with a list, a partial one, or a long overview, expands from its header. A summary with nothing
/// to expand shows whole from the start (`SummarySectionModel.showsWhole`), its provenance included. Without a summary
/// the content is one quiet secondary line and at most one text button in ink (Try Again, Summarise); never amber.
///
/// On the iPhone the section ends with a quiet "Chat about this recording" (`onChat`), given only while chat can run
/// for this transcript.
struct SummarySection: View {
    let recording: Recording
    /// Opens the chat (iPhone only, and only while chat is available). Nil: no button.
    var onChat: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Not remembered: the transcript view is made again for every recording (and every opening).
    @State private var expanded = false

    private let copy = SummaryCopy()

    var body: some View {
        if let jobs = env.summaries, let status = jobs.viewStatus(of: recording),
           let model = SummarySectionModel.make(status: status, copy: env.copy, selfDeviceID: jobs.deviceID,
                                                now: env.clock.now, askedDeclined: jobs.askedDeclined[recording.id]) {
            content(model)
                .padding(.top, 8)
                .transition(.opacity)
        }
    }

    // MARK: Layout

    private func content(_ model: SummarySectionModel) -> some View {
        let isExpanded = expanded && model.canExpand
        return VStack(alignment: .leading, spacing: 8) {
            header(model, isExpanded: isExpanded)
            if let summary = model.summary {
                summaryBody(summary, model: model, whole: model.showsWhole(expanded: isExpanded))
                if let status = model.status, !status.inHeader {
                    statusLine(status)
                }
            } else if let status = model.status {
                statusLine(status)
            }
            if let onChat {
                chatButton(onChat)
            }
            Rectangle()
                .fill(DS.Colour.divider)
                .frame(height: 1)
                .padding(.top, 6)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .macStateProbe(AX.Transcript.Summary.state, value: model.slug)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SummaryCopy.sectionTitle)
        // Read by the iPhone UI tests; on the Mac a group publishes no value, so they read `Summary.state`.
        .accessibilityValue(model.slug)
        .accessibilityIdentifier(AX.Transcript.Summary.section)
    }

    /// "Summary", the header's status ("Updating…", "Will update") and, when it can expand, the chevron: then the
    /// whole row is a button.
    @ViewBuilder
    private func header(_ model: SummarySectionModel, isExpanded: Bool) -> some View {
        let row = HStack(spacing: 8) {
            Text(SummaryCopy.sectionTitle)
                .font(DS.Typo.subheadline.weight(.semibold))
                .foregroundStyle(DS.Colour.ink)
            if model.canExpand {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            if let status = model.status, status.inHeader {
                headerStatus(status)
            }
        }
        if model.canExpand {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
            } label: {
                row
                    .frame(minHeight: 28)
                    .phoneHitHeight(drawn: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(SummaryCopy.sectionTitle)
            .accessibilityValue(isExpanded ? SummaryCopy.expanded : SummaryCopy.collapsed)
            .accessibilityIdentifier(AX.Transcript.Summary.toggle)
        } else {
            row
                .frame(minHeight: 28)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func headerStatus(_ status: SummarySectionModel.Status) -> some View {
        HStack(spacing: 6) {
            if status.progress {
                ProgressView().controlSize(.mini)
            }
            Text(status.text)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.text)
        .accessibilityValue(status.slug)
        .accessibilityIdentifier(AX.Transcript.Summary.status)
    }

    // MARK: The summary

    @ViewBuilder
    private func summaryBody(_ summary: RecordingSummary, model: SummarySectionModel, whole: Bool) -> some View {
        let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty {
            Text(overview)
                .font(DS.Typo.cardBody)
                .lineSpacing(3)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(whole ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier(AX.Transcript.Summary.overview)
        }
        if whole {
            list(SummaryCopy.keyPoints, items: summary.keyPoints.map { AttributedString($0) }, id: AX.Transcript.Summary.point)
            list(SummaryCopy.decisions, items: summary.decisions.map { AttributedString($0) },
                 id: AX.Transcript.Summary.decision)
            list(SummaryCopy.actionItems, items: summary.actionItems.map(Self.actionItem), id: AX.Transcript.Summary.actionItem)
            if model.showsPartialNote {
                meta(SummaryCopy.partialNote, id: AX.Transcript.Summary.partial)
            }
            if let madeOn = model.madeOn {
                meta(madeOn, id: AX.Transcript.Summary.madeOn)
            }
        }
    }

    /// An action item's text, then " — Karan" in secondary when it has an owner.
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

    /// A heading ("Key points") and its items, each a bullet line; nothing when the list is empty.
    @ViewBuilder
    private func list(_ heading: String, items: [AttributedString], id: @escaping (Int) -> String) -> some View {
        let shown = items.filter { !String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .font(DS.Typo.meta.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(shown.enumerated()), id: \.offset) { i, item in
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
                    // Said outright: on the Mac a combined row of selectable text had an empty label (F2).
                    .accessibilityLabel(Text(item))
                    .accessibilityIdentifier(id(i))
                }
            }
            .padding(.top, 4)
        }
    }

    private func meta(_ text: String, id: String) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    /// "Chat about this recording": one quiet text button in ink, drawn as "Add tag" and the status actions are.
    private func chatButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(copy.chatAboutThisRecording, systemImage: "bubble.left.and.text.bubble.right")
                .font(DS.Typo.meta.weight(.semibold))
                .foregroundStyle(DS.Colour.ink)
                .phoneHitHeight(drawn: 20)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityIdentifier(AX.Transcript.Summary.chat)
    }

    // MARK: Status without a summary

    /// One quiet secondary line (a small spinner when it is being made) and at most one text button in ink.
    private func statusLine(_ status: SummarySectionModel.Status) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if status.progress {
                    MetaLineSpinner()
                }
                Text(status.text)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.text)
            .accessibilityValue(status.slug)
            .accessibilityIdentifier(AX.Transcript.Summary.status)
            if let action = status.action {
                Button {
                    env.summaries?.summariseNow(recording.id)
                } label: {
                    Text(action.title(copy))
                        .font(DS.Typo.meta.weight(.semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .padding(.horizontal, 4)
                        .phoneHitHeight(drawn: 20)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Transcript.Summary.action)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The small spinner beside a line of `DS.Typo.meta` text in a `.firstTextBaseline` stack ("Summarising…"). A
/// `ProgressView` has no text baseline, so its bottom edge would sit on the text's baseline and the spinner hang below
/// the words; this centres it on the text's capitals instead (about half the footnote's cap height above the baseline).
/// Drawn in the line's secondary colour, not the accent (`ui-redesign.md`: accent only for playing, selected, links and
/// the unseen dot).
struct MetaLineSpinner: View {
    @ScaledMetric(relativeTo: .footnote) private var lift: CGFloat = 4.5

    var body: some View {
        ProgressView()
            .controlSize(.mini)
            .tint(DS.Colour.secondary)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + lift }
    }
}

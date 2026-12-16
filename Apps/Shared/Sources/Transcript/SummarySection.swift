import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's Summary section (`summaries-ui.md` "Decisions: the Summary section", redesigned at Liam's request
/// on 2026-12-11), in the header after the tags line on the ready layout. A soft plain card (no glass) with a clear
/// start and end: a header ("Summary" and its status), the overview as the lead paragraph, the labelled lists, the
/// Show more / Show less control, then a footer with the provenance line (which is also the "Summarise again with"
/// menu), the partial note, "Check important details in the transcript." and, on the iPhone, Chat about this recording.
///
/// What it shows is `SummarySectionModel.make` over `SummaryJobs.viewStatus(of:)` (which never hashes a transcript on
/// the main actor); nil from either means no section. Collapsed each time a transcript opens: the overview in three
/// lines, its last line fading when it is cut, and under it Show more saying what it hides ("3 key points · 1 decision
/// · 2 action items"); tapping the overview expands it too. A summary with nothing to expand shows whole with no
/// control. Without a summary the card holds one quiet status line and at most one button (Try again, Summarise).
///
/// Drawn to the redesign of 2026-12-16 (boards T-iPhone-Transcript, T-Mac-Transcript; `transcript-redesign.md`
/// "Header"): the iPhone's white card (radius 20, soft shadow), the Mac's soft grey one (radius 14); a quiet "Summary"
/// heading with a chevron that turns when open (the heading row toggles too); sentence-case list headings; an action
/// item's owner in their person's colour (`SummaryOwnerColours`); Show more / Show less as a link-styled control.
/// Collapsed when it opens, except on the Mac under the new home with a wide card (`SummaryCardLayout`), decided once
/// at the first width it is drawn at.
struct SummarySection: View {
    let recording: Recording
    /// Opens the chat (iPhone only, and only while chat is available). Nil: no button.
    var onChat: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Not remembered: the transcript view is made again for every recording (and every opening).
    @State private var expanded = false
    /// Set once the card opened expanded by itself or the user toggled it; after that the width never changes it.
    /// (G4: a decision at the first measured width left a wide Mac card collapsed, since the pane is first laid out
    /// narrower than the window it ends up in.)
    @State private var startDecided = false
    /// The overview's height whole and at three lines, measured at the width it is drawn at (nil until measured).
    @State private var wholeHeight: CGFloat?
    @State private var cutHeight: CGFloat?

    private let copy = SummaryCopy()

    var body: some View {
        if let jobs = env.summaries, let status = jobs.viewStatus(of: recording),
           let model = SummarySectionModel.make(status: status, copy: env.copy, selfDeviceID: jobs.deviceID,
                                                now: env.clock.now, askedDeclined: jobs.askedDeclined[recording.id],
                                                pinMiss: jobs.pinMissed[recording.id],
                                                lastPin: jobs.lastPinned[recording.id]) {
            content(model, menu: jobs.modelMenu(status: status))
                .summaryCard()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { decideStart(cardWidth: $0) }
                .macStateProbe(AX.Transcript.Summary.state, value: model.slug)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(SummaryCopy.sectionTitle)
                // Read by the iPhone UI tests; on the Mac a group publishes no value, so they read `Summary.state`.
                .accessibilityValue(model.slug)
                .accessibilityIdentifier(AX.Transcript.Summary.section)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .transition(.opacity)
        }
    }

    // MARK: Layout

    /// What the card shows of a summary, worked out once per draw: whether the overview is cut, whether the card can
    /// open, whether it is open, whether the lists show, and whether the overview is held to three lines.
    private struct BodyLayout {
        let cut: Bool
        let expandable: Bool
        let isExpanded: Bool
        let whole: Bool
        let limited: Bool
    }

    private func content(_ model: SummarySectionModel, menu: SummaryModelMenu) -> some View {
        let layout = model.summary.map { _ in bodyLayout(model) }
        return VStack(alignment: .leading, spacing: 12) {
            header(model, layout: layout)
            if let summary = model.summary, let layout {
                summaryBody(summary, model: model, menu: menu, layout: layout)
            } else if let status = model.status {
                statusBlock(status, retryRow: model.retryRow)
                if let onChat {
                    SummaryFooterDivider()
                    chatButton(onChat)
                }
            }
        }
    }

    /// The heading row: "Summary", its status ("Updating…"), and while the card can open a chevron that turns when it
    /// is open. A tap anywhere on the row opens or closes the card; the chevron is the row's accessible button.
    @ViewBuilder
    private func header(_ model: SummarySectionModel, layout: BodyLayout?) -> some View {
        let canToggle = layout?.expandable ?? false
        let row = SummaryCardHeader(title: SummaryCopy.sectionTitle) {
            HStack(spacing: 6) {
                if let status = model.status, status.inHeader {
                    headerStatus(status)
                }
                if let layout, layout.expandable {
                    headerChevron(expanded: layout.isExpanded, hint: model.hiddenPartsSpoken)
                }
            }
        }
        if canToggle {
            row
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
        } else {
            row
        }
    }

    private func headerChevron(expanded isExpanded: Bool, hint: String?) -> some View {
        Button(action: toggle) {
            Image(systemName: "chevron.down")
                .font(DS.Typo.caption.weight(.bold))
                .foregroundStyle(DS.Colour.secondary)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .frame(minWidth: 24, minHeight: 20)
                .phoneHitHeight(drawn: 20)
        }
        .buttonStyle(.plain)
        .help(isExpanded ? copy.showLess : copy.showMore)
        .accessibilityLabel(SummaryCopy.sectionTitle)
        .accessibilityValue(isExpanded ? SummaryCopy.expanded : SummaryCopy.collapsed)
        .accessibilityHint(isExpanded ? "" : (hint ?? ""))
        .accessibilityIdentifier(AX.Transcript.Summary.header)
    }

    /// The Mac opens a wide card expanded, as its board draws it: the first time the card is measured wide, before the
    /// user's own toggle. A narrower window later never closes it, and the user's own toggle wins.
    private func decideStart(cardWidth: CGFloat) {
        guard !startDecided, cardWidth > 0 else { return }
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        if SummaryCardLayout.startsExpanded(isMac: isMac, newHome: true, cardWidth: Double(cardWidth)) {
            startDecided = true
            expanded = true
        }
    }

    /// Whether the overview is cut at three lines, once measured at its width (nil before).
    private var measuredCut: Bool? {
        guard let wholeHeight, let cutHeight else { return nil }
        return wholeHeight > cutHeight + 1
    }

    private func bodyLayout(_ model: SummarySectionModel) -> BodyLayout {
        // Until the overview is measured it is drawn at three lines with no Show more (unless there are lists): an
        // overview that fits looks the same either way, and one that is cut never shows whole for a frame, so the text
        // itself never jumps; Show more and the fade appear once the measure says it is cut.
        let cut = measuredCut ?? false
        let expandable = model.canExpand || cut
        let isExpanded = expanded && expandable
        return BodyLayout(cut: cut, expandable: expandable, isExpanded: isExpanded,
                          whole: model.showsWhole(expanded: isExpanded, overviewCut: cut),
                          limited: !isExpanded && (measuredCut ?? true))
    }

    @ViewBuilder
    private func summaryBody(_ summary: RecordingSummary, model: SummarySectionModel, menu: SummaryModelMenu,
                             layout: BodyLayout) -> some View {
        let overview = summary.overview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !overview.isEmpty {
            overviewText(overview, limited: layout.limited, fades: layout.limited && layout.cut,
                         tapExpands: layout.limited && layout.expandable)
        }
        if layout.whole {
            SummaryLists(summary: summary, ids: .transcript, ownerSlots: ownerSlots)
        }
        if layout.expandable {
            disclosure(model, expanded: layout.isExpanded)
        }
        footer(model, menu: menu, whole: layout.whole)
    }

    /// Each named or auto-labelled speaker's colour slot by name, for the action items' owner chips.
    private var ownerSlots: [String: Int] {
        let slots = recording.displaySlots
        let named = recording.sortedSpeakers.filter { $0.label == .named || $0.label == .autoLabelled }
        return SummaryOwnerColours.table(named.map { (name: $0.displayName, slot: slots[$0.key] ?? $0.colourSlot) })
    }

    /// The lead paragraph. Limited: three lines, the last fading when the overview goes on, no text selection, and
    /// (with more to show) a tap expands it. Otherwise every line, selectable. Its heights whole and at three lines are
    /// measured behind it.
    @ViewBuilder
    private func overviewText(_ overview: String, limited: Bool, fades: Bool, tapExpands: Bool) -> some View {
        let text = SummaryOverviewText(text: overview, lineLimit: limited ? 3 : nil, fades: fades)
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    SummaryOverviewText(text: overview, lineLimit: nil, fades: false)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wholeHeight = $0 }
                    SummaryOverviewText(text: overview, lineLimit: 3, fades: false)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cutHeight = $0 }
                }
                .hidden()
                .accessibilityHidden(true)
            }
            .accessibilityIdentifier(AX.Transcript.Summary.overview)
        if tapExpands {
            text
                .textSelection(.disabled)
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
                .accessibilityAction(named: Text(copy.showMore)) { toggle() }
        } else if limited {
            text.textSelection(.disabled)
        } else {
            text.textSelection(.enabled)
        }
    }

    private func toggle() {
        startDecided = true
        withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
    }

    /// Show more (with what it hides) under a collapsed summary; Show less at the end of an expanded one.
    private func disclosure(_ model: SummarySectionModel, expanded isExpanded: Bool) -> some View {
        SummaryDisclosureLink(title: isExpanded ? copy.showLess : copy.showMore, expanded: isExpanded,
                                hint: isExpanded ? nil : model.hiddenParts, action: toggle)
            .accessibilityValue(isExpanded ? SummaryCopy.expanded : SummaryCopy.collapsed)
            .accessibilityHint(isExpanded ? "" : (model.hiddenPartsSpoken ?? ""))
            .accessibilityIdentifier(AX.Transcript.Summary.toggle)
    }

    /// Inside the card, under a hairline: a status line about the summary (a by-hand remake declined, a chosen model
    /// not ready), the provenance line, the partial note, "Check important details…" with the whole summary, and
    /// Chat on the iPhone.
    private func footer(_ model: SummarySectionModel, menu: SummaryModelMenu, whole: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SummaryFooterDivider()
            if let status = model.status, !status.inHeader {
                statusBlock(status, retryRow: model.retryRow)
            }
            provenance(model, menu: menu)
            if model.showsPartialNote {
                SummaryMetaLine(text: SummaryCopy.partialNote, id: AX.Transcript.Summary.partial)
            }
            if whole {
                SummaryMetaLine(text: SummaryCopy.checkDetailsLine, id: AX.Transcript.Summary.checkDetails)
            }
            if let onChat {
                chatButton(onChat)
                    .padding(.top, 4)
            }
        }
    }

    /// "qwen3:14b · this Mac": a menu "Summarise again with" while this device has a ready model and the summary
    /// can be made again; plain text otherwise.
    @ViewBuilder
    private func provenance(_ model: SummarySectionModel, menu: SummaryModelMenu) -> some View {
        if let line = model.provenance {
            let spoken = model.madeOn ?? line
            if menu.showsMenu {
                Menu {
                    Section(copy.summariseAgainWith) {
                        ForEach(Array(menu.items.enumerated()), id: \.element.id) { i, item in
                            Button {
                                env.summaries?.summariseNow(recording.id, with: item.row)
                            } label: {
                                if item.isCurrent {
                                    Label(item.title, systemImage: "checkmark")
                                } else {
                                    Text(item.title)
                                }
                            }
                            .accessibilityIdentifier(AX.Transcript.Summary.model(i))
                        }
                    }
                } label: {
                    SummaryProvenanceLabel(text: line, isMenu: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .help(copy.summariseAgainWith)
                .accessibilityLabel(spoken)
                .accessibilityHint(SummaryCopy.provenanceMenuHint)
                .accessibilityIdentifier(AX.Transcript.Summary.madeOn)
            } else {
                SummaryProvenanceLabel(text: line, isMenu: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken)
                    .accessibilityIdentifier(AX.Transcript.Summary.madeOn)
                    .staticTextOnMac()
            }
        }
    }

    private func headerStatus(_ status: SummarySectionModel.Status) -> some View {
        HStack(spacing: 6) {
            if status.progress {
                ProgressView()
                    .controlSize(.mini)
                    .tint(DS.Colour.secondary)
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

    /// "Chat about this recording", a quiet pill: an action of the section.
    private func chatButton(_ action: @escaping () -> Void) -> some View {
        SummaryPillButton(title: copy.chatAboutThisRecording, systemImage: "bubble.left.and.text.bubble.right",
                          action: action)
            .accessibilityIdentifier(AX.Transcript.Summary.chat)
    }

    // MARK: Status

    /// One quiet secondary line (a small spinner while it is being made) and at most one button under it. Try again
    /// after "Summarise again with" a model that was not ready asks for that model again (`retryRow`).
    private func statusBlock(_ status: SummarySectionModel.Status, retryRow: RowRef?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
                SummaryPillButton(title: action.title(copy), systemImage: nil) {
                    env.summaries?.summariseNow(recording.id, with: retryRow)
                }
                .accessibilityIdentifier(AX.Transcript.Summary.action)
            }
        }
    }
}

// MARK: - Pieces shared with the shared transcript's summaries

extension View {
    /// `accessibilityIdentifier` when there is one (the shared transcript's lists have none).
    @ViewBuilder func optionalAccessibilityIdentifier(_ id: String?) -> some View {
        if let id { accessibilityIdentifier(id) } else { self }
    }

    /// The Summary card's boundary (redesign of 2026-12-16): on the iPhone the plain white card (`surfaceCard`,
    /// radius 20, the boards' soft shadow); on the Mac a soft grey card (radius 14) on the transcript pane. Never glass.
    func summaryCard() -> some View {
        #if os(macOS)
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SummaryStyle.macCardFill))
        #else
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
            .surfaceCard(radius: DS.Radius.list)
        #endif
    }
}

/// The Summary card's type and colours from the boards (iPhone T-iPhone-Transcript, Mac T-Mac-Transcript): the iPhone's
/// text scales with Dynamic Type; the Mac's is fixed, as its other panes are.
enum SummaryStyle {
    #if os(macOS)
    /// The overview and list items (14/21).
    static let body = Font.system(size: 14)
    static let lineSpacing: CGFloat = 4
    /// A key point's details.
    static let detail = Font.system(size: 13)
    /// "Summary" and the list headings (12 semibold, secondary).
    static let heading = Font.system(size: 12, weight: .semibold)
    #else
    /// The overview and list items (15/21).
    static let body = DS.Typo.subheadline
    static let lineSpacing: CGFloat = 3
    static var detail: Font { DS.Typo.callout14 }
    /// "Summary" and the list headings (13 semibold, secondary).
    static let heading = DS.Typo.meta.weight(.semibold)
    #endif
    /// The Mac card: #F4F6F9 on the white pane; a lifted grey in dark mode.
    static let macCardFill = Color.adaptive(light: Color(hex: 0xF4F6F9), dark: Color.white.opacity(0.06))
}

/// The card's header: a small symbol, the title, and on the trailing side what `trailing` gives (the status).
struct SummaryCardHeader<Trailing: View>: View {
    let title: String
    var systemImage: String = "text.alignleft"
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: systemImage)
                    .font(SummaryStyle.heading)
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(SummaryStyle.heading)
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .staticTextOnMac()
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 22)
    }
}

/// The overview as the lead paragraph. `fades`: its last line fades out (collapsed with more to read).
struct SummaryOverviewText: View {
    let text: String
    var lineLimit: Int?
    var fades: Bool
    /// About one line of `SummaryStyle.body` with its spacing.
    @ScaledMetric(relativeTo: .subheadline) private var fadeHeight: CGFloat = 20

    var body: some View {
        Text(text)
            .font(SummaryStyle.body)
            .lineSpacing(SummaryStyle.lineSpacing)
            .foregroundStyle(DS.Colour.ink)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mask {
                if fades {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                            .frame(height: fadeHeight)
                    }
                } else {
                    Rectangle()
                }
            }
    }
}

/// Show more / Show less: a full-width, quiet, generously sized control (44 pt on the iPhone, a hover state on the
/// Mac) with its chevron, and beside or under the title what it hides.
struct SummaryDisclosureButton: View {
    let title: String
    let expanded: Bool
    var hint: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleRow
                    if let hint {
                        Text(verbatim: "·").foregroundStyle(DS.Colour.tertiary)
                        hintText(hint)
                    }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    titleRow
                    if let hint { hintText(hint) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: DS.Space.hit, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                shape.fill(DS.Colour.neutralFill)
                if hovering { shape.fill(DS.Colour.neutralFill) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
        .accessibilityLabel(title)
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(DS.Typo.subheadline.weight(.semibold))
                .foregroundStyle(DS.Colour.ink)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(DS.Typo.caption.weight(.bold))
                .foregroundStyle(DS.Colour.secondary)
        }
        .fixedSize()
    }

    private func hintText(_ hint: String) -> some View {
        Text(hint)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The transcript card's Show more / Show less (redesign of 2026-12-16): a link-styled control in the accent's text
/// shade with its chevron, and beside it or under it what it hides, at the card's leading edge; 44 pt to touch on the
/// iPhone. The shared transcript keeps `SummaryDisclosureButton` for its sender toggle.
struct SummaryDisclosureLink: View {
    let title: String
    let expanded: Bool
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleRow
                    if let hint {
                        Text(verbatim: "·").foregroundStyle(DS.Colour.tertiary)
                        hintText(hint)
                    }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 2) {
                    titleRow
                    if let hint { hintText(hint) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .phoneHitHeight(drawn: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
                .font(SummaryStyle.body.weight(.semibold))
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(DS.Typo.caption.weight(.bold))
        }
        .foregroundStyle(DS.Colour.accentText)
        .fixedSize()
    }

    private func hintText(_ hint: String) -> some View {
        Text(hint)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The hairline that opens the card's footer.
struct SummaryFooterDivider: View {
    var body: some View {
        Rectangle()
            .fill(DS.Colour.divider)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// The provenance line's look: secondary meta text, with an up/down chevron when it is a menu.
struct SummaryProvenanceLabel: View {
    let text: String
    let isMenu: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
            if isMenu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(DS.Typo.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(DS.Typo.meta)
        .foregroundStyle(DS.Colour.secondary)
        .multilineTextAlignment(.leading)
        .phoneHitHeight(drawn: 20)
    }
}

/// A quiet line of the footer (the partial note, "Check important details…").
struct SummaryMetaLine: View {
    let text: String
    let id: String

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
            .staticTextOnMac()
    }
}

/// The section's buttons (Summarise, Try again, Chat about this recording): a quiet neutral pill in ink, never the
/// accent; 44 pt to touch on the iPhone.
struct SummaryPillButton: View {
    let title: String
    let systemImage: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(DS.Typo.meta.weight(.semibold))
            .foregroundStyle(DS.Colour.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                Capsule(style: .continuous).fill(DS.Colour.neutralFill)
                if hovering { Capsule(style: .continuous).fill(DS.Colour.neutralFill) }
            }
            .phoneHitHeight(drawn: 28)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
    }
}

/// A summary's labelled lists, as both transcripts draw them: Key points (bullets), Decisions (checkmarks) and Action
/// items (open circles, read as tasks, the owner as a quiet chip), each with a small symbol, each only when it has an
/// item; hanging glyphs so wrapped lines align with the text. A key point with details under it (grouped summaries,
/// 2026-12-11) is a headline that opens and closes them: a chevron and the number of details after it, closed each
/// time the summary is shown. Action items grouped by topic open and close the same way, each task keeping its circle
/// and owner chip.
struct SummaryLists: View {
    /// Which identifiers the rows carry: the transcript's (`AX.Transcript.Summary.point(i)`, …) or none.
    enum IDs {
        case none, transcript

        func point(_ i: Int) -> String? { self == .transcript ? AX.Transcript.Summary.point(i) : nil }
        func pointDetail(_ i: Int, _ j: Int) -> String? {
            self == .transcript ? AX.Transcript.Summary.pointDetail(i, j) : nil
        }
        func actionTopic(_ i: Int) -> String? { self == .transcript ? AX.Transcript.Summary.actionTopic(i) : nil }
        func decision(_ i: Int) -> String? { self == .transcript ? AX.Transcript.Summary.decision(i) : nil }
        func actionItem(_ i: Int) -> String? { self == .transcript ? AX.Transcript.Summary.actionItem(i) : nil }
    }

    let summary: RecordingSummary
    var ids: IDs = .none
    /// An owner's colour slot by folded name (`SummaryOwnerColours.table`); an owner not in it is a neutral chip.
    var ownerSlots: [String: Int] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The groups that are open: "p<i>" for key point i, "a<i>" for action topic i.
    @State private var openGroups: Set<String> = []

    var body: some View {
        let points = Self.shownGroups(summary)
        let decisions = Self.shown(summary.decisions)
        let actionGroups = Self.shownActionGroups(summary)
        VStack(alignment: .leading, spacing: 16) {
            if !points.isEmpty {
                group(SummaryCopy.keyPoints, systemImage: "list.bullet") {
                    ForEach(Array(points.enumerated()), id: \.offset) { i, group in
                        if group.details.isEmpty {
                            row(glyph: bullet, text: Text(group.point))
                                .accessibilityElement(children: .combine)
                                // Said outright: on the Mac a combined row of selectable text had an empty label (F2).
                                .accessibilityLabel(Text(group.point))
                                .optionalAccessibilityIdentifier(ids.point(i))
                        } else {
                            expandable(key: "p\(i)", title: group.point, count: group.details.count, id: ids.point(i),
                                       glyph: bullet) {
                                details(group.details, point: i)
                            }
                        }
                    }
                }
            }
            if !decisions.isEmpty {
                group(SummaryCopy.decisions, systemImage: "checkmark.seal") {
                    ForEach(Array(decisions.enumerated()), id: \.offset) { i, decision in
                        row(glyph: Text(Image(systemName: "checkmark")).font(DS.Typo.meta.weight(.bold)),
                            text: Text(decision))
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(Text(decision))
                            .optionalAccessibilityIdentifier(ids.decision(i))
                    }
                }
            }
            if !actionGroups.isEmpty {
                group(SummaryCopy.actionItems, systemImage: "checklist") {
                    ForEach(Array(actionGroups.enumerated()), id: \.offset) { g, group in
                        if let title = group.group.title {
                            expandable(key: "a\(g)", title: title, count: group.group.items.count,
                                       id: ids.actionTopic(g), glyph: bullet) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(Array(group.group.items.enumerated()), id: \.offset) { j, item in
                                        task(item, index: group.first + j, under: title)
                                    }
                                }
                            }
                        } else {
                            ForEach(Array(group.group.items.enumerated()), id: \.offset) { j, item in
                                task(item, index: group.first + j)
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    static func shown(_ items: [String]) -> [String] {
        items.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The key points that are not blank, each with its details that are not blank.
    static func shownGroups(_ summary: RecordingSummary) -> [RecordingSummary.KeyPointGroup] {
        summary.keyPointGroups.compactMap { g in
            g.point.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil
                : .init(point: g.point, details: shown(g.details))
        }
    }

    private var bullet: Text { Text(verbatim: "•").font(SummaryStyle.body.weight(.bold)) }

    /// The action topics that have a task that is not blank, each with those tasks and the index of its first task in
    /// the whole list (so a task's id is the same grouped or not).
    static func shownActionGroups(_ summary: RecordingSummary)
        -> [(group: RecordingSummary.ActionItemGroup, first: Int)] {
        var first = 0
        return summary.actionItemGroups.compactMap { g in
            let items = g.items.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            defer { first += items.count }
            guard !items.isEmpty else { return nil }
            let title = g.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (RecordingSummary.ActionItemGroup(title: title?.isEmpty == true ? nil : title, items: items), first)
        }
    }

    /// One action item: its circle, text and owner chip, read as "Try a longer recording — Karan". Under a topic that
    /// is its owner's name (tasks grouped by person) the chip is left out: the headline already says who.
    private func task(_ item: RecordingSummary.ActionItem, index: Int, under topic: String? = nil) -> some View {
        var shown = item
        if let topic, item.owner == topic { shown.owner = nil }
        return actionRow(shown)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(Self.spoken(item)))
            .optionalAccessibilityIdentifier(ids.actionItem(index))
    }

    /// A group that opens and closes: the headline as a button (glyph, text, then the count and a chevron that turns
    /// when open), and while open its content under it, indented to the headline's text.
    @ViewBuilder
    private func expandable<Content: View>(key: String, title: String, count: Int, id: String?, glyph: Text,
                                           @ViewBuilder content: () -> Content) -> some View {
        let open = openGroups.contains(key)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) {
                    if open { openGroups.remove(key) } else { openGroups.insert(key) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    glyph
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: 14, alignment: .center)
                    Text(title)
                        .font(SummaryStyle.body.weight(.medium))
                        .lineSpacing(2)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 3) {
                        Text(verbatim: "\(count)")
                            .font(DS.Typo.caption.weight(.semibold).monospacedDigit())
                        Image(systemName: "chevron.right")
                            .font(DS.Typo.caption.weight(.bold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(DS.Colour.neutralFill))
                    .fixedSize()
                }
                .contentShape(Rectangle())
                .phoneHitHeight(drawn: 23)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(open ? SummaryCopy.expanded : SummaryCopy.collapsed)
            .accessibilityHint(open ? "" : SummaryCopy.groupHint(count, actions: key.hasPrefix("a")))
            .accessibilityAddTraits(.isButton)
            .optionalAccessibilityIdentifier(id)
            if open {
                content()
                    .padding(.leading, 22)
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// A key point's details: a quieter dash and slightly smaller text, selectable.
    private func details(_ details: [String], point i: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(details.enumerated()), id: \.offset) { j, detail in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "–")
                        .font(SummaryStyle.detail)
                        .foregroundStyle(DS.Colour.tertiary)
                        .frame(width: 10, alignment: .leading)
                        .accessibilityHidden(true)
                    Text(detail)
                        .font(SummaryStyle.detail)
                        .lineSpacing(2)
                        .foregroundStyle(DS.Colour.ink.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(detail))
                .optionalAccessibilityIdentifier(ids.pointDetail(i, j))
            }
        }
    }

    /// "Try a longer recording — Karan" (VoiceOver, and the UI tests), as Copy summary writes it.
    static func spoken(_ item: RecordingSummary.ActionItem) -> String {
        let owner = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return owner.isEmpty ? item.text : item.text + SummaryCopy.owner(owner)
    }

    private func group<Rows: View>(_ title: String, systemImage: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Sentence case since the redesign of 2026-12-16 (the boards' "Key points"), no longer uppercase.
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
            }
            .labelStyle(SummaryGroupLabelStyle())
            .font(SummaryStyle.heading)
            .foregroundStyle(DS.Colour.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                rows()
            }
        }
    }

    /// A hanging glyph in a fixed column, then the text, which wraps under itself.
    private func row(glyph: Text, text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            glyph
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: 14, alignment: .center)
                .accessibilityHidden(true)
            text
                .font(SummaryStyle.body)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    /// A task: an open circle, the text, and the owner as a quiet chip (under the text at accessibility sizes).
    @ViewBuilder
    private func actionRow(_ item: RecordingSummary.ActionItem) -> some View {
        let owner = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let glyph = Text(Image(systemName: "circle")).font(DS.Typo.meta.weight(.semibold))
        if owner.isEmpty {
            row(glyph: glyph, text: Text(item.text))
        } else if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                row(glyph: glyph, text: Text(item.text))
                ownerChip(owner)
                    .padding(.leading, 22)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                row(glyph: glyph, text: Text(item.text))
                ownerChip(owner)
            }
        }
    }

    /// The owner as a chip: in their person's tint and its text shade when they are a named speaker of the recording
    /// (the Mac board's owner chip), else quiet and neutral.
    private func ownerChip(_ owner: String) -> some View {
        let colour = SummaryOwnerColours.slot(owner: owner, in: ownerSlots).map { SpeakerPalette.colour(slot: $0) }
        return Text(owner)
            .font(DS.Typo.caption.weight(.semibold))
            .foregroundStyle(colour?.text ?? DS.Colour.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(colour?.fill ?? DS.Colour.neutralFill))
            .fixedSize()
    }
}

/// A list's heading: the symbol in a fixed column over the items' glyphs, then the label.
private struct SummaryGroupLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .frame(width: 14, alignment: .center)
            configuration.title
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

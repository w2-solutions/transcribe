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
    /// The Mac inspector's Summary tab (board Main): it has the tab to itself, so it opens whole, and its heading says
    /// what made it instead of "Summary" again.
    var fillsTab = false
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

    /// The cards and groups the user closed inside the open summary (`SummaryLists`). Not remembered.
    @State private var closed: Set<String> = []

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
                .padding(.top, fillsTab ? 0 : 10)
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
            header(model, menu: menu, layout: layout)
            AIPassView(recordingID: recording.id)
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
    private func header(_ model: SummarySectionModel, menu: SummaryModelMenu, layout: BodyLayout?) -> some View {
        let canToggle = layout?.expandable ?? false
        let row = SummaryCardHeader(title: fillsTab ? "" : SummaryCopy.sectionTitle) {
            // In the inspector's tab "qwen3:14b · your other Mac", Collapse All and the chevron were 2 pt wider than
            // the tab at 6 pt apart, and the model's line broke in two; Collapse All pads itself 4 pt a side.
            HStack(spacing: fillsTab ? 2 : 6) {
                if let status = model.status, status.inHeader {
                    headerStatus(status)
                }
                #if os(macOS)
                // What made it, and "Summarise again with", at the top rather than in a footer.
                if model.summary != nil { provenance(model, menu: menu) }
                #endif
                if fillsTab { Spacer(minLength: 0) }
                if let summary = model.summary, let layout, layout.isExpanded, SummaryLists.hasLists(summary) {
                    SummaryCollapseAll(keys: SummaryLists.allKeys(summary), closed: $closed)
                        .accessibilityIdentifier(AX.Transcript.Summary.collapseAll)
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
                .frame(minWidth: 24, minHeight: 20, alignment: Self.chevronAlignment)
                .phoneHitHeight(drawn: 20)
        }
        .buttonStyle(.plain)
        .help(isExpanded ? copy.showLess : copy.showMore)
        .accessibilityLabel(SummaryCopy.sectionTitle)
        .accessibilityValue(isExpanded ? SummaryCopy.expanded : SummaryCopy.collapsed)
        .accessibilityHint(isExpanded ? "" : (hint ?? ""))
        .accessibilityIdentifier(AX.Transcript.Summary.header)
    }

    /// The Mac draws the chevron at its target's trailing edge, on the right edge of the overview and the lists' cards
    /// under it (centred it sat 7 pt inside them); the iPhone keeps it centred in its touch target.
    private static var chevronAlignment: Alignment {
        #if os(macOS)
        .trailing
        #else
        .center
        #endif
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
        if fillsTab || SummaryCardLayout.startsExpanded(isMac: isMac, newHome: true, cardWidth: Double(cardWidth)) {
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
            SummaryLists(summary: summary, ids: .transcript, ownerSlots: ownerSlots, closed: $closed)
        }
        #if os(macOS)
        // Open, the heading's chevron closes it; a second control at the end only added clutter (2026-12-18).
        if layout.expandable, !layout.isExpanded { disclosure(model, expanded: false) }
        #else
        if layout.expandable { disclosure(model, expanded: layout.isExpanded) }
        #endif
        footer(model, menu: menu, whole: layout.whole)
    }

    /// Each named or auto-labelled speaker's colour slot by name, for the action items' owner chips.
    private var ownerSlots: [String: Int] {
        let slots = recording.displaySlots
        let named = recording.sortedSpeakers.filter { $0.label == .named || $0.label == .autoLabelled }
        return SummaryOwnerColours.table(named.map { (name: $0.displayName, slot: slots[$0.key] ?? $0.colourSlot) })
    }

    /// The collapsed overview's lines: two on the iPhone (glass build of 2026-12-19, board P-Transcript), three on
    /// the Mac.
    #if os(iOS)
    static let collapsedLines = 2
    #else
    static let collapsedLines = 3
    #endif

    /// The lead paragraph. Limited: `collapsedLines` lines, the last fading when the overview goes on, no text selection, and
    /// (with more to show) a tap expands it. Otherwise every line, selectable. Its heights whole and at three lines are
    /// measured behind it.
    @ViewBuilder
    private func overviewText(_ overview: String, limited: Bool, fades: Bool, tapExpands: Bool) -> some View {
        let text = SummaryOverviewText(text: overview, lineLimit: limited ? Self.collapsedLines : nil, fades: fades)
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    SummaryOverviewText(text: overview, lineLimit: nil, fades: false)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wholeHeight = $0 }
                    SummaryOverviewText(text: overview, lineLimit: Self.collapsedLines, fades: false)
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
            #if os(iOS)
            SummaryFooterDivider()
            #endif
            if let status = model.status, !status.inHeader {
                statusBlock(status, retryRow: model.retryRow)
            }
            #if os(iOS)
            provenance(model, menu: menu)
            #endif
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
    /// radius 20, the boards' soft shadow); on the Mac none (2026-12-18, Liam found the grey card "old and clunky"): the
    /// overview is plain text on the pane and the lists sit on cards of their own (`SummaryLists`). Never glass.
    func summaryCard() -> some View {
        #if os(macOS)
        frame(maxWidth: .infinity, alignment: .leading)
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
    /// The overview, the first thing read.
    static let overview = Font.system(size: 15)
    /// The list items.
    static let body = Font.system(size: 14)
    static let lineSpacing: CGFloat = 5
    /// A key point's details.
    static let detail = Font.system(size: 13)
    /// "Summary" and the list headings.
    static let heading = Font.system(size: 13, weight: .semibold)
    static let headingColour = DS.Colour.ink
    #else
    /// The overview and list items (15/21).
    static let overview = DS.Typo.subheadline
    static let body = DS.Typo.subheadline
    static let lineSpacing: CGFloat = 3
    static var detail: Font { DS.Typo.callout14 }
    /// "Summary" and the list headings (13 semibold, secondary).
    static let heading = DS.Typo.meta.weight(.semibold)
    static let headingColour = DS.Colour.secondary
    #endif
}

/// The card's header: a small symbol, the title, and on the trailing side what `trailing` gives (the status).
struct SummaryCardHeader<Trailing: View>: View {
    let title: String
    var systemImage: String = "text.alignleft"
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !title.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: systemImage)
                        .font(SummaryStyle.heading)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(SummaryStyle.heading)
                        .foregroundStyle(SummaryStyle.headingColour)
                        .accessibilityAddTraits(.isHeader)
                        .staticTextOnMac()
                }
                Spacer(minLength: 8)
            }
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
            .font(SummaryStyle.overview)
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

/// A summary's labelled lists, as both transcripts draw them: Key points (each with its details under it), Decisions
/// and Action items, each only when it has an item. **Everything starts open** (2026-12-18, Liam: "i get annoyed at
/// expanding action items individually"). Each list, each person's or topic's tasks and each key point with details
/// closes and opens from its own heading, and `SummaryCollapseAll` does one list's
/// groups, or everything, at once.
///
/// Action items are grouped by who does them: a person's disc and name, then their tasks, with tasks no one owns last
/// under "Unassigned". A summary that grouped its tasks by topic keeps its topics, each task led by its owner's name.
///
/// On the Mac the lists sit on white cards, key points and decisions beside the action items when there is room
/// (`columnsWidth`); on the iPhone they follow each other in the section's card.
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

    /// The width from which the Mac puts the action items beside the rest.
    static let columnsWidth: CGFloat = 680

    let summary: RecordingSummary
    var ids: IDs = .none
    /// An owner's colour slot by folded name (`SummaryOwnerColours.table`); an owner not in it is drawn neutral.
    var ownerSlots: [String: Int] = [:]
    /// What is closed: "points", "decisions", "actions", "p<i>" (key point i's details), "a<b>" (action block b).
    @Binding var closed: Set<String>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0

    var body: some View {
        let points = Self.shownGroups(summary)
        let decisions = Self.shown(summary.decisions)
        let actions = Self.actionBlocks(summary)
        let hasNotes = !points.isEmpty || !decisions.isEmpty
        Group {
            if width >= Self.columnsWidth, hasNotes, !actions.isEmpty, Self.drawsCards {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 12) {
                        pointsGroup(points)
                        decisionsGroup(decisions)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    actionsGroup(actions)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: Self.drawsCards ? 12 : 18) {
                    pointsGroup(points)
                    decisionsGroup(decisions)
                    actionsGroup(actions)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.top, 2)
    }

    private static var drawsCards: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    // MARK: What shows

    /// The lists that have an item, by their keys in `closed`.
    static func listKeys(_ summary: RecordingSummary) -> [String] {
        (shownGroups(summary).isEmpty ? [] : ["points"]) + (shown(summary.decisions).isEmpty ? [] : ["decisions"])
            + (actionBlocks(summary).isEmpty ? [] : ["actions"])
    }

    static func hasLists(_ summary: RecordingSummary) -> Bool { !listKeys(summary).isEmpty }

    /// What opens and closes inside the key points (those with details) and inside the action items (each heading).
    static func pointKeys(_ points: [RecordingSummary.KeyPointGroup]) -> Set<String> {
        Set(points.indices.filter { !points[$0].details.isEmpty }.map { "p\($0)" })
    }

    static func blockKeys(_ blocks: [ActionBlock]) -> Set<String> {
        Set(blocks.indices.filter { blocks[$0].heading != .none }.map { "a\($0)" })
    }

    /// Everything that closes: the lists and all that is inside them.
    static func allKeys(_ summary: RecordingSummary) -> Set<String> {
        Set(listKeys(summary)).union(pointKeys(shownGroups(summary))).union(blockKeys(actionBlocks(summary)))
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

    /// Tasks under one heading. `index` is a task's place in the whole list, so its id is the same however it is
    /// grouped.
    struct ActionBlock {
        enum Heading: Equatable {
            case none, topic(String, Int), person(String), unassigned

            var title: String? {
                switch self {
                case .none: nil
                case .topic(let title, _): title
                case .person(let name): name
                case .unassigned: SummaryCopy.unassigned
                }
            }

            /// The topic's place among the summary's groups, for its id.
            var topic: Int? { if case .topic(_, let g) = self { g } else { nil } }
        }
        var heading: Heading
        var tasks: [(index: Int, item: RecordingSummary.ActionItem)]
    }

    /// A topic's tasks stay together under it; tasks with no topic are gathered by owner, in the order the owners first
    /// appear, then those with none. With no owner at all there is no heading.
    static func actionBlocks(_ summary: RecordingSummary) -> [ActionBlock] {
        var blocks: [ActionBlock] = []
        var flat: [(index: Int, item: RecordingSummary.ActionItem)] = []
        var index = 0
        for (g, group) in summary.actionItemGroups.enumerated() {
            let items = group.items.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let tasks = items.enumerated().map { (index: index + $0.offset, item: $0.element) }
            index += items.count
            guard !tasks.isEmpty else { continue }
            if let title = group.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                blocks.append(ActionBlock(heading: .topic(title, g), tasks: tasks))
            } else {
                flat += tasks
            }
        }
        var owners: [String] = []
        for task in flat {
            if let owner = owner(task.item), !owners.contains(owner) { owners.append(owner) }
        }
        for name in owners {
            blocks.append(ActionBlock(heading: .person(name), tasks: flat.filter { owner($0.item) == name }))
        }
        let rest = flat.filter { owner($0.item) == nil }
        if !rest.isEmpty {
            blocks.append(ActionBlock(heading: blocks.isEmpty ? .none : .unassigned, tasks: rest))
        }
        return blocks
    }

    private static func owner(_ item: RecordingSummary.ActionItem) -> String? {
        let name = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? nil : name
    }

    /// "Try a longer recording — Karan" (VoiceOver, and the UI tests), as Copy summary writes it.
    static func spoken(_ item: RecordingSummary.ActionItem) -> String {
        owner(item).map { item.text + SummaryCopy.owner($0) } ?? item.text
    }

    // MARK: The lists

    @ViewBuilder
    private func pointsGroup(_ points: [RecordingSummary.KeyPointGroup]) -> some View {
        if !points.isEmpty {
            group(SummaryCopy.keyPoints, key: "points", count: points.count, inner: Self.pointKeys(points)) {
                ForEach(Array(points.enumerated()), id: \.offset) { i, point in
                    VStack(alignment: .leading, spacing: 5) {
                        if point.details.isEmpty {
                            row(Text(point.point))
                                .accessibilityElement(children: .combine)
                                // Said outright: on the Mac a combined row of selectable text had an empty label (F2).
                                .accessibilityLabel(Text(point.point))
                                .optionalAccessibilityIdentifier(ids.point(i))
                        } else {
                            toggle("p\(i)", label: point.point, id: ids.point(i), count: point.details.count) {
                                row(Text(point.point).fontWeight(.medium), selectable: false)
                            }
                        }
                        ForEach(Array((isOpen("p\(i)") ? point.details : []).enumerated()), id: \.offset) { j, detail in
                            Text(detail)
                                .font(SummaryStyle.detail)
                                .lineSpacing(2)
                                .foregroundStyle(DS.Colour.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(.leading, 14)
                                // Combined first, as the rows are: a label put straight on selectable text made SwiftUI
                                // resolve it for ever, and crash, when the text came back under an accessibility client.
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(Text(detail))
                                .optionalAccessibilityIdentifier(ids.pointDetail(i, j))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func decisionsGroup(_ decisions: [String]) -> some View {
        if !decisions.isEmpty {
            group(SummaryCopy.decisions, key: "decisions", count: decisions.count) {
                ForEach(Array(decisions.enumerated()), id: \.offset) { i, decision in
                    row(Text(decision))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(decision))
                        .optionalAccessibilityIdentifier(ids.decision(i))
                }
            }
        }
    }

    @ViewBuilder
    private func actionsGroup(_ blocks: [ActionBlock]) -> some View {
        if !blocks.isEmpty {
            group(SummaryCopy.actionItems, key: "actions", count: blocks.reduce(0) { $0 + $1.tasks.count },
                  inner: Self.blockKeys(blocks), spacing: 14) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { b, block in
                    VStack(alignment: .leading, spacing: 7) {
                        if let title = block.heading.title {
                            toggle("a\(b)", label: title, id: block.heading.topic.flatMap { ids.actionTopic($0) },
                                   count: block.tasks.count) {
                                blockHeading(block.heading)
                            }
                        }
                        ForEach(isOpen("a\(b)") ? block.tasks : [], id: \.index) { task in
                            row(taskText(task.item, under: block.heading))
                                .padding(.leading, isPerson(block.heading) ? 26 : 0)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(Text(Self.spoken(task.item)))
                                .optionalAccessibilityIdentifier(ids.actionItem(task.index))
                        }
                    }
                }
            }
        }
    }

    private func isPerson(_ heading: ActionBlock.Heading) -> Bool {
        if case .person = heading { true } else { false }
    }

    @ViewBuilder
    private func blockHeading(_ heading: ActionBlock.Heading) -> some View {
        switch heading {
        case .none:
            EmptyView()
        case .person(let name):
            HStack(spacing: 8) {
                PersonDisc(initial: TimelinePeople.initial(name), slot: slot(name), diameter: 18)
                    .accessibilityHidden(true)
                headingText(name)
            }
        case .topic(let title, _):
            headingText(title)
        case .unassigned:
            headingText(SummaryCopy.unassigned)
        }
    }

    private func headingText(_ text: String) -> some View {
        Text(text)
            .font(SummaryStyle.body.weight(.semibold))
            .foregroundStyle(DS.Colour.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Opening and closing

    private func isOpen(_ key: String) -> Bool { !closed.contains(key) }

    /// A heading that opens and closes what is under it: the whole line, with a small chevron at its end and, while
    /// closed, how many items it hides.
    private func toggle<Label: View>(_ key: String, label: String, id: String?, count: Int? = nil,
                                     @ViewBuilder _ content: () -> Label) -> some View {
        let open = isOpen(key)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy) {
                if open { closed.insert(key) } else { closed.remove(key) }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                content()
                if !open, let count {
                    Text("\(count)")
                        .font(DS.Typo.caption.monospacedDigit())
                        .foregroundStyle(DS.Colour.secondary)
                }
                Image(systemName: "chevron.down")
                    .font(DS.Typo.caption.weight(.semibold))
                    .foregroundStyle(DS.Colour.tertiary)
                    .rotationEffect(.degrees(open ? 0 : -90))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .phoneHitHeight(drawn: 22)
        }
        .buttonStyle(.plain)
        // No `accessibilityElement(children: .ignore)`: it dropped the button's own press for VoiceOver.
        .accessibilityLabel(Text(label))
        .accessibilityValue(open ? SummaryCopy.expanded : SummaryCopy.collapsed)
        .accessibilityAddTraits(.isHeader)
        .optionalAccessibilityIdentifier(id)
    }

    /// Under a topic a task starts with its owner's name in their colour ("Karan  Chase the surveyor"), unless the
    /// topic is that name; under a person it is only the task.
    private func taskText(_ item: RecordingSummary.ActionItem, under heading: ActionBlock.Heading) -> Text {
        guard case .topic(let title, _) = heading, let owner = Self.owner(item), owner != title else {
            return Text(item.text)
        }
        let colour = slot(owner).map { SpeakerPalette.colour(slot: $0).text } ?? DS.Colour.secondary
        let name = Text(owner).fontWeight(.semibold).foregroundStyle(colour)
        return Text("\(name)  \(item.text)")
    }

    private func slot(_ owner: String) -> Int? { SummaryOwnerColours.slot(owner: owner, in: ownerSlots) }

    /// A list under its heading: on a white card on the Mac, in the section's own card on the iPhone.
    @ViewBuilder
    private func group<Rows: View>(_ title: String, key: String, count: Int, inner: Set<String> = [],
                                   spacing: CGFloat = 8,
                                   @ViewBuilder rows: () -> Rows) -> some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                toggle(key, label: title, id: nil, count: count) {
                    Text(title)
                        .font(SummaryStyle.heading)
                        .foregroundStyle(DS.Colour.secondary)
                }
                // This list's own: its headlines stay, what is under them opens or closes. One group has its chevron.
                if isOpen(key), inner.count > 1 {
                    SummaryCollapseAll(keys: inner, closed: $closed, section: title)
                        .accessibilityIdentifier(AX.Transcript.Summary.collapseAll + "." + key)
                }
            }
            if isOpen(key) {
                VStack(alignment: .leading, spacing: spacing) { rows() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if Self.drawsCards {
            content
                .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.Colour.surface))
        } else {
            content
        }
    }

    /// A small dot in a fixed column, then the text, which wraps under itself.
    @ViewBuilder
    private func row(_ text: Text, selectable: Bool = true) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(DS.Colour.tertiary)
                .frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                .accessibilityHidden(true)
            text
                .font(SummaryStyle.body)
                .lineSpacing(3)
                .foregroundStyle(DS.Colour.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: selectable ? .infinity : nil, alignment: .leading)
        }
        if selectable { line.textSelection(.enabled) } else { line }
    }
}

/// "Collapse All" while everything in `keys` is open, else "Expand All": the whole summary's beside its heading
/// (`SummaryLists.allKeys`), and one list's at the right of that list's heading.
struct SummaryCollapseAll: View {
    let keys: Set<String>
    @Binding var closed: Set<String>
    /// The list it works on, for VoiceOver ("Collapse All, Key points"); nil for the whole summary.
    var section: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let allOpen = closed.isDisjoint(with: keys)
        let title = allOpen ? SummaryCopy.collapseAll : SummaryCopy.expandAll
        Button(title) {
            withAnimation(reduceMotion ? nil : .snappy) {
                if allOpen { closed.formUnion(keys) } else { closed.subtract(keys) }
            }
        }
        .buttonStyle(.plain)
        .font(DS.Typo.meta)
        .foregroundStyle(DS.Colour.accentText)
        .padding(.horizontal, 4)
        .phoneHitHeight(drawn: 20)
        .fixedSize()
        .accessibilityLabel(section.map { "\(title), \($0)" } ?? title)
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

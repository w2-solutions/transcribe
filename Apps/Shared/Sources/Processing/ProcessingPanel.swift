import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The "Working out who said what" card (§6.3; restyled to board R-iPhone-Processing in the redesign of 2026-12-16,
/// tranche 2.8; a floating glass panel since the glass build of 2026-12-19, `recording-in-place.md`): a card at the
/// foot of the processing transcript. `TranscriptView` places it, collapses it
/// into `CollapsedProgressPill` on "Show transcript now" and removes it once the recording is ready (the card shows
/// three ticks when the stage reaches `.ready`).
///
/// Its test ids are the redesign's (`processing.card`, `processing.step.<i>` with value running,
/// `processing.showTranscript`); the old root's (`processing.panel`, `processing.step.<slug>`,
/// `processing.showTranscriptNow`) went with it at the swap (2026-12-16). What the card shows and which buttons it has
/// is `ProcessingCard`'s, always with its new layout (`newLayout: true`).
///
/// The card never grows past `maxHeight` (the space under the navigation bar): at large text sizes the heading, steps
/// and progress scroll inside it while the buttons stay pinned at its foot.
struct ProcessingPanel: View {
    let recordingID: UUID
    var maxHeight: CGFloat = .infinity
    let onContinueInBackground: () -> Void
    let onShowTranscriptNow: () -> Void
    @Environment(AppEnvironment.self) private var env
    @Query private var matches: [Recording]
    @Query(sort: \VoiceProfile.namedAt) private var profiles: [VoiceProfile]
    @State private var infoHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0

    /// The card's padding (18 + 12) around the scrolling part and the buttons, and on the Mac the gap under the card.
    private static let chrome: CGFloat = 30 + bottomGap

    #if os(macOS)
    /// Board M-Processing: the card keeps one width in a wide pane (centred by its host) and floats 20 pt clear of
    /// the pane's foot, as far as it is from the sides in a pane just wide enough for it.
    private static let maxWidth: CGFloat = 520
    private static let bottomGap: CGFloat = 20
    #else
    private static let maxWidth: CGFloat = .infinity
    private static let bottomGap: CGFloat = 0
    #endif

    init(recordingID: UUID, maxHeight: CGFloat = .infinity,
         onContinueInBackground: @escaping () -> Void, onShowTranscriptNow: @escaping () -> Void) {
        self.recordingID = recordingID
        self.maxHeight = maxHeight
        self.onContinueInBackground = onContinueInBackground
        self.onShowTranscriptNow = onShowTranscriptNow
        _matches = Query(filter: #Predicate<Recording> { $0.id == recordingID })
    }

    var body: some View {
        let state = ProcessingPanelData.state(for: recordingID, recording: matches.first, profiles: profiles, env: env)
        let scrollLimit = Swift.max(120, maxHeight - Self.chrome - buttonsHeight)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                info(state)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(infoHeight > scrollLimit ? .automatic : .hidden)
            .frame(height: infoHeight > 0 ? Swift.min(infoHeight, scrollLimit) : nil)

            buttons(state)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 12, trailing: 18))
        // A floating glass panel over the transcript (glass build of 2026-12-19, boards M-Processing and
        // P-Processing): the kit's `glassPanel` over the same plain underlay the sidebar and the inspector have, so
        // the words stay on a surface.
        .background { ProcessingCardUnderlay() }
        .glassPanel(radius: DS.Radius.nowCard)
        .frame(maxWidth: Self.maxWidth)
        .padding(.horizontal, 12)
        .padding(.bottom, Self.bottomGap)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Processing.card)
    }

    private func info(_ state: ProcessingViewState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.heading)
                    .scaledFont(size: 18, weight: .bold, relativeTo: .headline)
                    .tracking(-0.2)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.Processing.heading)
                Text(state.message)
                    .scaledFont(size: 14, relativeTo: .subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if ProcessingCard.showsSteps(state.mode, newLayout: true) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(state.steps.enumerated()), id: \.element.id) { i, status in
                        ProcessingStepLine(title: ProcessingViewState.rowTitle(status), subtitle: status.subtitle,
                                           state: status.state)
                            .accessibilityValue(ProcessingCard.value(status.state))
                            .accessibilityIdentifier(AX.Processing.cardStep(i))
                    }
                }
                .padding(.top, 2)
                .animation(.snappy, value: state.steps)
            }

            footer(state)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func footer(_ state: ProcessingViewState) -> some View {
        if state.isWaitingForModels, env.models.isSettingUp {
            // Waiting for setup: the setup's own bar, step and time instead of this recording's.
            VStack(alignment: .leading, spacing: 8) {
                SetupStatusView(style: .compact, prefix: AX.Setup.processing)
                privacyLine
                    .scaledFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(DS.Colour.secondary)
            }
        } else if state.isWaitingForFailedSetup {
            // Setup failed: nothing moves until Try again (below), so no bar and no step counter.
            privacyLine
                .scaledFont(size: 12, relativeTo: .caption)
                .foregroundStyle(DS.Colour.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                CardProgressBar(fraction: state.overall)
                    .accessibilityElement()
                    .accessibilityLabel("Processing progress")
                    .accessibilityValue(state.progressValueText)
                    .accessibilityIdentifier(AX.Processing.progressBar)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        stepCounter(state)
                        Spacer(minLength: 8)
                        privacyLine
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        stepCounter(state)
                        privacyLine
                    }
                }
                .scaledFont(size: 12, relativeTo: .caption)
                .foregroundStyle(DS.Colour.secondary)
            }
        }
    }

    private func stepCounter(_ state: ProcessingViewState) -> some View {
        Text(state.stepCounterText)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(AX.Processing.stepCounter)
    }

    private var privacyLine: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.fill").imageScale(.small)
            Text(env.copy.nothingLeaves).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// `ProcessingCard.buttons`: Try again while setup has failed (it is the only way on), else the leave button
    /// ("Continue in background", or "Back to Home" on the iPhone while the recording waits for setup; none on
    /// the Mac, whose window stays), then the quiet collapse button.
    @ViewBuilder
    private func buttons(_ state: ProcessingViewState) -> some View {
        let spec = ProcessingCard.buttons(platform: env.copy.platform, newLayout: true,
                                          waitingForSetup: state.isWaitingForModels,
                                          setupFailed: state.isWaitingForFailedSetup)
        VStack(spacing: 2) {
            if spec.retry {
                FilledCardButton(title: ProcessingCard.tryAgain, systemImage: "arrow.clockwise") { retrySetup() }
                    .accessibilityIdentifier(AX.Processing.retrySetup)
            } else if let leave = spec.leave {
                FilledCardButton(title: leave, systemImage: nil, action: onContinueInBackground)
                    .accessibilityIdentifier(AX.Processing.continueInBackground)
            }
            LinkButton(spec.collapse, font: .subheadline.weight(.semibold), action: onShowTranscriptNow)
                .frame(maxWidth: .infinity, minHeight: 40)
                .accessibilityIdentifier(AX.Processing.showTranscript)
        }
        .padding(.top, 14)
    }

    private func retrySetup() {
        let models = env.models
        Task { await models.retry() }
    }
}

/// The plain surface inside the card's glass: the app's surface at the glass underlay's strength, radius
/// `DS.Radius.nowCard`. The glass itself is the kit's `glassPanel` (`ProcessingPanel.body`).
private struct ProcessingCardUnderlay: View {
    var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.nowCard, style: .continuous)
            .fill(DS.Colour.glassUnderlay)
            .accessibilityHidden(true)
    }
}

/// One step of the card: a 22 pt indicator (`ProcessingCard.indicator`), the title (15 semibold ink once started,
/// regular secondary before) and the subtitle (13 secondary). VoiceOver reads "Separating speakers, in progress" and
/// the subtitle as the hint; the caller sets the value and id per root.
private struct ProcessingStepLine: View {
    let title: String
    let subtitle: String
    let state: StepState

    var body: some View {
        let strong = ProcessingCard.titleIsStrong(state)
        HStack(alignment: .top, spacing: 12) {
            StepDot(indicator: ProcessingCard.indicator(state))
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(size: 15, weight: strong ? .semibold : .regular, relativeTo: .subheadline)
                    .foregroundStyle(strong ? DS.Colour.ink : DS.Colour.secondary)
                Text(subtitle)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(DS.Colour.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(ProcessingCard.spokenState(state))")
        .accessibilityHint(subtitle)
    }
}

/// done: a green disc with a check (the board's #247246; #6BB98B with an ink check in dark mode, where white on the
/// lighter green is too faint). running: the system spinner. waiting: a 2 pt ring at 18 % ink. skipped: the ring with
/// a minus.
private struct StepDot: View {
    let indicator: ProcessingCard.Indicator
    @Environment(\.colorScheme) private var scheme

    private var doneFill: Color {
        scheme == .dark ? Color(red: 107.0 / 255, green: 185.0 / 255, blue: 139.0 / 255)
                        : Color(red: 36.0 / 255, green: 114.0 / 255, blue: 70.0 / 255)
    }

    var body: some View {
        switch indicator {
        case .done:
            Circle().fill(doneFill)
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(scheme == .dark ? DS.Colour.ink : Color.white)
                }
        case .running:
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 22)
        case .waiting:
            Circle().strokeBorder(DS.Colour.ink.opacity(0.18), lineWidth: 2)
        case .skipped:
            Circle().strokeBorder(DS.Colour.ink.opacity(0.18), lineWidth: 2)
                .overlay {
                    Image(systemName: "minus").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.Colour.tertiary)
                }
        }
    }
}

/// The card's 5 pt progress bar: an 8 % ink track with an accent fill.
private struct CardProgressBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(DS.Colour.ink.opacity(0.08))
            .frame(height: 5)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule()
                        .fill(DS.Colour.accent)
                        .frame(width: Swift.max(5, geo.size.width * Swift.min(1, Swift.max(0, fraction))))
                        .animation(.snappy, value: fraction)
                }
            }
            .clipShape(Capsule())
    }
}

/// The card's prominent button: accent fill, 50 high, a capsule, 16 semibold text in `onAccent` (board
/// R-iPhone-Processing's "Continue in background").
private struct FilledCardButton: View {
    let title: String
    let systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .scaledFont(size: 16, weight: .semibold, relativeTo: .body)
            .foregroundStyle(DS.Colour.onAccent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(DS.Colour.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Builds the panel's view state from the persisted row, the live monitor snapshot and the saved voices.
@MainActor
enum ProcessingPanelData {
    static func state(for id: UUID, recording: Recording?, profiles: [VoiceProfile], env: AppEnvironment) -> ProcessingViewState {
        let modelKey = env.engine.info.embeddingModel.key
        let names = profiles
            .filter { $0.embeddingModelKey == modelKey && !$0.needsResample && !$0.samples.isEmpty }
            .sorted { ($0.isMe ? 0 : 1, $0.namedAt) < ($1.isMe ? 0 : 1, $1.namedAt) }
            .map(\.name)
        return ProcessingViewState(stage: recording?.stage ?? .queued, queueReason: recording?.queueReason,
                                   snapshot: env.monitor.snapshot(for: id), savedVoiceNames: names,
                                   identifySpeakers: env.settings.identifySpeakers,
                                   recogniseVoices: env.settings.recogniseVoices,
                                   setupFailed: env.models.hasFailed)
    }
}

import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The "Working out who said what" card (§6.3; restyled to board R-iPhone-Processing in the redesign of 2026-12-16,
/// tranche 2.8): a plain white card at the foot of the processing transcript. `TranscriptView` places it, collapses it
/// into `CollapsedProgressPill` on "Show transcript now" and removes it once the recording is ready (the card shows
/// three ticks when the stage reaches `.ready`).
///
/// Both roots get the card. Its test ids follow the root (`AppEnvironment.usesNewHome`): the old root keeps the old
/// panel's (`processing.panel`, `processing.step.<slug>` with value inProgress, `processing.showTranscriptNow`), which
/// its UI tests read, and the new root uses the redesign's (`processing.card`, `processing.step.<i>` with value
/// running, `processing.showTranscript`). What the card shows and which buttons it has is `ProcessingCard`'s.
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

    /// The card's padding (18 + 12) around the scrolling part and the buttons.
    private static let chrome: CGFloat = 30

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
        let newLayout = env.usesNewHome
        let scrollLimit = Swift.max(120, maxHeight - Self.chrome - buttonsHeight)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                info(state, newLayout: newLayout)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(infoHeight > scrollLimit ? .automatic : .hidden)
            .frame(height: infoHeight > 0 ? Swift.min(infoHeight, scrollLimit) : nil)

            buttons(state, newLayout: newLayout)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 12, trailing: 18))
        .background { ProcessingCardBackground() }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(newLayout ? AX.Processing.card : AX.Processing.panel)
    }

    private func info(_ state: ProcessingViewState, newLayout: Bool) -> some View {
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

            if ProcessingCard.showsSteps(state.mode, newLayout: newLayout) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(state.steps.enumerated()), id: \.element.id) { i, status in
                        ProcessingStepLine(title: ProcessingViewState.rowTitle(status), subtitle: status.subtitle,
                                           state: status.state)
                            .accessibilityValue(newLayout ? ProcessingCard.value(status.state) : status.axValue)
                            .accessibilityIdentifier(newLayout ? AX.Processing.cardStep(i)
                                                               : AX.Processing.step(ProcessingViewState.slug(status.step)))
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
    /// ("Continue in background", or "Back to Recordings" on the iPhone while the recording waits for setup; none on
    /// the Mac's new layout, whose window stays), then the quiet collapse button.
    @ViewBuilder
    private func buttons(_ state: ProcessingViewState, newLayout: Bool) -> some View {
        let spec = ProcessingCard.buttons(platform: env.copy.platform, newLayout: newLayout,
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
                .accessibilityIdentifier(newLayout ? AX.Processing.showTranscript : AX.Processing.showTranscriptNow)
        }
        .padding(.top, 14)
    }

    private func retrySetup() {
        let models = env.models
        Task { await models.retry() }
    }
}

/// The card's plain surface: white (the dark card in dark mode), radius `DS.Radius.nowCard`, the board's soft shadow
/// (0, 10, blur 30, 16 %) on the iPhone, a hairline on the Mac. Not glass: it is content laid over the transcript,
/// not a control.
private struct ProcessingCardBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.nowCard, style: .continuous)
        #if os(macOS)
        shape.fill(DS.Colour.surface)
            .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
            .shadow(color: DS.Colour.shadow.opacity(0.10), radius: 10, x: 0, y: 4)
        #else
        shape.fill(DS.Colour.surface)
            .shadow(color: DS.Colour.shadow.opacity(0.16), radius: 15, x: 0, y: 10)
        #endif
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

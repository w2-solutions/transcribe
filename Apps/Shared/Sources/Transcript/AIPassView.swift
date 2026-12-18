import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The AI pass on the Summary card (`AIPass`, `redo-pass.md`, Liam 2026-12-18: "be easy to see that it is processing").
/// While a pass runs: a row of steps (Summary, Tags, Space, Tag descriptions, Sections), each with a spinner while it
/// runs, a tick when done, a dash when skipped and a cross when it didn't work, and the running step named in words
/// above them ("Picking tags…"). After a Redo: one line saying what changed ("Tagged Work, Ideas · Moved to Clients")
/// with Undo (while it changed tags or a space) and Done.
struct AIPassView: View {
    let recordingID: UUID
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if let jobs = env.summaries {
            if let pass = jobs.passes[recordingID], pass.isShown {
                steps(pass)
                    .transition(.opacity)
            } else if let result = jobs.redoResults[recordingID] {
                resultLine(result, jobs: jobs)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Steps

    private func steps(_ pass: AIPass) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current = pass.current {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DS.Colour.accent)
                    Text(AIPassCopy.running(current))
                        .font(DS.Typo.meta.weight(.semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { stepItems(pass) }
                VStack(alignment: .leading, spacing: 6) { stepItems(pass) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colour.accentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pass.current.map(AIPassCopy.running) ?? AIPassCopy.redo)
        .accessibilityIdentifier(AX.Transcript.Pass.steps)
    }

    @ViewBuilder private func stepItems(_ pass: AIPass) -> some View {
        ForEach(pass.shownSteps, id: \.self) { step in
            let state = pass[step]
            HStack(spacing: 5) {
                glyph(state)
                    .frame(width: 14, height: 14)
                Text(AIPassCopy.title(step))
                    .font(DS.Typo.meta)
                    .foregroundStyle(state == .waiting || state == .skipped ? DS.Colour.tertiary : DS.Colour.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AIPassCopy.title(step))
            .accessibilityValue(AIPassCopy.state(state))
            .accessibilityIdentifier(AX.Transcript.Pass.step(step.rawValue))
        }
    }

    @ViewBuilder private func glyph(_ state: AIPass.State) -> some View {
        switch state {
        case .waiting:
            Circle().strokeBorder(DS.Colour.tertiary, lineWidth: 1.5)
        case .running:
            ProgressView().controlSize(.mini).tint(DS.Colour.accent)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Colour.accent)
        case .skipped:
            Image(systemName: "minus.circle")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Colour.tertiary)
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Colour.warning)
        }
    }

    // MARK: Result

    private func resultLine(_ result: RedoResult, jobs: SummaryJobs) -> some View {
        HStack(spacing: 10) {
            Image(systemName: result.summaryMade ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(DS.Typo.meta)
                .foregroundStyle(result.summaryMade ? DS.Colour.accent : DS.Colour.warning)
            Text(AIPassCopy.result(result))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(AX.Transcript.Pass.result)
            if result.canUndo {
                Button(AIPassCopy.undo) {
                    withAnimation(.snappy) { _ = jobs.undoRedo(recordingID) }
                    AccessibilityNotification.Announcement(AIPassCopy.undone).post()
                }
                .buttonStyle(.plain)
                .font(DS.Typo.meta.weight(.semibold))
                .foregroundStyle(DS.Colour.accentText)
                .accessibilityIdentifier(AX.Transcript.Pass.undo)
            }
            Button(AIPassCopy.dismiss) {
                withAnimation(.snappy) { jobs.dismissRedoResult(recordingID) }
            }
            .buttonStyle(.plain)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .accessibilityIdentifier(AX.Transcript.Pass.dismiss)
        }
        .padding(12)
        .background(DS.Colour.neutralFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

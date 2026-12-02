import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Shown before the first recording that captures Mac audio started from inside Transcribe (`settings.macAudioExplained`
/// still false), and from the sidebar's "Mac audio needs a one-time OK" (redesign §3.5.4). macOS is about to ask for
/// "Screen & System Audio Recording", and Transcribe records sound only. macOS has no API that says whether that access
/// was given, so this sheet is the explanation and the recording window's silent note is the follow-up.
///
/// Buttons, trailing: Cancel (Esc; nothing recorded or remembered), Microphone Only (the microphone becomes the
/// default and is recorded, Mac audio stays unexplained), Continue (Return; explained for good, records). The starter
/// (`MacRecordingStarter`) does what each means, recording or not (save-only mode).
struct MacAudioExplainerSheet: View {
    let onContinue: () -> Void
    let onMicrophoneOnly: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: 52, height: 52)
                .background(Circle().fill(DS.Colour.neutralFill))
                .accessibilityHidden(true)
            Text(RecordingSourceCopy.explainerTitle)
                .font(DS.Typo.panelTitle)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text(RecordingSourceCopy.explainerBody)
                .font(DS.Typo.subheadline)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(RecordingSourceCopy.explainerFootnote)
                .font(DS.Typo.meta)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Spacer(minLength: 24)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(RecordingSourceCopy.explainerCancel, role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.MacAudioExplainer.cancel)
                Button(RecordingSourceCopy.explainerMicrophoneOnly, action: onMicrophoneOnly)
                    .accessibilityIdentifier(AX.MacAudioExplainer.microphoneOnly)
                Button(RecordingSourceCopy.explainerContinue, action: onContinue)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AX.MacAudioExplainer.continueButton)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacAudioExplainer.sheet)
    }
}

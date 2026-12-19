import SwiftUI
import TranscribeCore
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
            // Board M-AudioExplainer (glass build of 2026-12-19): the symbol on an accent tile beside the title, the
            // two sources on a plain card, pill buttons. The sheet keeps the system's own material.
            HStack(spacing: 12) {
                Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colour.onAccent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(DS.Colour.accent))
                    .accessibilityHidden(true)
                Text(RecordingSourceCopy.explainerTitle)
                    .font(DS.Typo.panelTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(RecordingSourceCopy.explainerBody)
                .font(DS.Typo.subheadline)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            ListCard {
                sourceRow(RecordingSourceCopy.title(.microphone), symbol: RecordingSourceCopy.symbol(.microphone),
                          detail: "You, and people in the room")
                sourceRow(RecordingSourceCopy.title(.macAudio), symbol: RecordingSourceCopy.symbol(.macAudio),
                          detail: "The other side of a call, and other apps")
            }
            .padding(.top, 14)
            Text(RecordingSourceCopy.explainerFootnote)
                .font(DS.Typo.meta)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Spacer(minLength: 20)
            HStack(spacing: 10) {
                Button(RecordingSourceCopy.explainerCancel, role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier(AX.MacAudioExplainer.cancel)
                Spacer(minLength: 0)
                Button(RecordingSourceCopy.explainerMicrophoneOnly, action: onMicrophoneOnly)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier(AX.MacAudioExplainer.microphoneOnly)
                Button(RecordingSourceCopy.explainerContinue, action: onContinue)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(.primary))
                    .accessibilityIdentifier(AX.MacAudioExplainer.continueButton)
            }
        }
        .padding(24)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.MacAudioExplainer.sheet)
    }

    /// A source and who it carries, one line of the card.
    private func sourceRow(_ title: String, symbol: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colour.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colour.ink)
            Spacer(minLength: 8)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
    }
}

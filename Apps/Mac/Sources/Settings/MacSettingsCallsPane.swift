import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Calls on the Mac (board S-Mac-Calls of the glass build, 2026-12-19; `settings-glass.md`,
/// `call-prompt.md`): the one switch with the source a call records from (`CallPromptSettingsSection`), "What you’ll
/// see" with the two panels drawn as pictures (asking to record, and asking to stop 30 seconds after the call ends),
/// and how Transcribe knows there is a call.
///
/// The pictures are not controls: one VoiceOver image, nothing to click. The board's second switch ("Ask to stop when
/// the call ends") is not built: the one switch covers both prompts (decision 6).
struct MacSettingsCallsPane: View {
    /// Opens another pane ("Change in Recording").
    let open: (MacSettingsPane) -> Void

    static let examplesHeading = "What you’ll see"
    static let startsCaption = "When a call starts"
    static let endsCaption = "30 seconds after it ends"
    static let exampleApp = "Microsoft Teams"
    static let examplesFootnote = "The panel never takes focus from the call app, and goes away when the call ends. This Mac only."
    static let examplesLabel = "Two example panels. When a call starts: a panel with Not Now and Record. 30 seconds after a recorded call ends: a panel with Keep Recording and Stop Recording."
    static let howHeading = "How it knows there’s a call"
    static let howPoints = [
        "It knows a call only from which apps use the microphone and speakers at once.",
        "It never listens to the call, and never reads your screen, windows or calendar.",
        "A call you answered isn’t asked about again unless it drops for more than 30 seconds.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            CallPromptSettingsSection(onOpenRecording: { open(.recording) })
            SectionHeading(Self.examplesHeading, style: .list)
            examples
            ListFootnote(Self.examplesFootnote)
            SectionHeading(Self.howHeading, style: .list)
            how
        }
    }

    // MARK: The two pictures

    private var examples: some View {
        HStack(alignment: .top, spacing: 12) {
            example(caption: Self.startsCaption, symbol: "phone.fill", tile: DS.Colour.accent,
                    title: CallPromptCopy.title(appName: Self.exampleApp), detail: nil,
                    showsField: true, quiet: CallPromptCopy.notNow, loud: CallPromptCopy.record,
                    loudFill: DS.Colour.recordStrong)
            example(caption: Self.endsCaption, symbol: "record.circle.fill", tile: DS.Colour.recordStrong,
                    title: CallPromptCopy.endedTitle(appName: Self.exampleApp), detail: CallPromptCopy.endedBody,
                    showsField: false, quiet: CallPromptCopy.keepRecording, loud: CallPromptCopy.stopRecording,
                    loudFill: DS.Colour.accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.neutralFill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.examplesLabel)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier(AX.MacSettings.callsExamples)
    }

    /// One panel as a picture: its caption, then a plain card with the icon, the words and two drawn buttons.
    private func example(caption: String, symbol: String, tile: Color, title: String, detail: String?,
                         showsField: Bool, quiet: String, loud: String, loudFill: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tile)
                        .frame(width: 28, height: 28)
                        .overlay {
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DS.Colour.onAccent)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colour.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail {
                            Text(detail)
                                .font(.system(size: 12))
                                .foregroundStyle(DS.Colour.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if showsField {
                    Text(CallPromptCopy.namePlaceholder)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colour.tertiary)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        .overlay {
                            Capsule(style: .continuous).strokeBorder(DS.Colour.divider, lineWidth: 1)
                        }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    drawnButton(quiet, text: DS.Colour.ink, fill: DS.Colour.neutralFill)
                    drawnButton(loud, text: DS.Colour.onAccent, fill: loudFill)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(radius: 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func drawnButton(_ title: String, text: Color, fill: Color) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(text)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background { Capsule(style: .continuous).fill(fill) }
    }

    // MARK: How it knows

    private var how: some View {
        ListCard {
            ForEach(Self.howPoints, id: \.self) { point in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Colour.statusOn)
                        .accessibilityHidden(true)
                    Text(point)
                        .modifier(SettingsListTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, SettingsListMetrics.verticalPadding + 2)
                // As tall as every other card's rows (40), the text on the row's middle.
                .frame(minHeight: SettingsListMetrics.minHeight)
            }
        }
    }
}

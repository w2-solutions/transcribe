import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Recording → "Record From" (Mac only; board S-Mac-Recording of the glass build, 2026-12-19): three
/// choice cards, one per source, where this Mac can record Mac audio, and the footnote saying what new recordings
/// capture. The source is this Mac's (`settings.recordingSource`, default Microphone and Mac audio), never synced; the
/// Record button's menu and File → Record From change the same setting. Disabled while a recording runs: a running
/// recording keeps what it started with.
///
/// It was a menu row until the glass build; the ids are the same: `AX.RecordingSource.picker` on the group of cards
/// (its value the chosen source's title) and `.option(raw)` on each card. The Language row that shared its card is in
/// "Language and speakers" now (`MacSettingsRecordingPane`). Where this Mac cannot record Mac audio the section draws
/// nothing, as the menu row did.
struct RecordingSourceSection: View {
    @Environment(AppEnvironment.self) private var env

    /// What each card says under its title (board S-Mac-Recording).
    static func detail(_ source: CaptureSources) -> String {
        if source == .microphone { return "Only what this Mac’s microphone hears" }
        if source == .macAudio { return "Calls and other apps, without you" }
        return "You, plus calls and other apps"
    }

    var body: some View {
        if env.macAudioAvailable {
            let current = env.settings.recordingSource
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                SectionHeading(RecordingSourceCopy.pickerTitle, style: .list)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(RecordSourceOrder.all, id: \.self) { source in
                        card(source, isOn: source == current)
                    }
                }
                // As tall as the tallest card, which the others fill, at any window width.
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(radius: 12)
                .disabled(env.recorder.isActive)
                .opacity(env.recorder.isActive ? 0.6 : 1)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(RecordingSourceCopy.pickerTitle)
                .accessibilityValue(RecordingSourceCopy.title(current))
                .accessibilityIdentifier(AX.RecordingSource.picker)
                SettingsListFootnote(RecordingSourceCopy.footnote(current), id: AX.RecordingSource.footnote)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.RecordingSource.section)
        }
    }

    /// One source: its symbol and title, what it captures, and a tick while it is the chosen one (accent outline).
    private func card(_ source: CaptureSources, isOn: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { env.settings.recordingSource = source } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: RecordingSourceCopy.symbol(source))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityHidden(true)
                    Text(RecordingSourceCopy.title(source))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isOn ? DS.Colour.accent : DS.Colour.tertiary)
                        .accessibilityHidden(true)
                }
                Text(Self.detail(source))
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .topLeading)
            .background { shape.fill(isOn ? DS.Colour.accentFill : DS.Colour.surface) }
            .overlay { shape.strokeBorder(isOn ? DS.Colour.accent : DS.Colour.divider, lineWidth: isOn ? 2 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RecordingSourceCopy.title(source))
        .accessibilityValue(isOn ? "selected" : "")
        .accessibilityHint(Self.detail(source))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AX.RecordingSource.option(source.rawValue))
    }
}

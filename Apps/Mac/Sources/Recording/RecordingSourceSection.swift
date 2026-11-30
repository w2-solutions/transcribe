import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Recording (Mac only): the default source (where this Mac can record Mac audio) and the language. The
/// source is this Mac's (`settings.recordingSource`, default Microphone and Mac audio), never synced; the record
/// control's menu and File → Record From change the same setting. Disabled while a recording runs: a running recording
/// keeps what it started with.
struct RecordingSourceSection: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var settings = env.settings
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Recording").padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                if env.macAudioAvailable {
                    Menu {
                        Picker(RecordingSourceCopy.pickerTitle, selection: $settings.recordingSource) {
                            ForEach(RecordSourceOrder.all, id: \.self) { source in
                                Label(RecordingSourceCopy.title(source), systemImage: RecordingSourceCopy.symbol(source))
                                    .tag(source)
                                    .accessibilityIdentifier(AX.RecordingSource.option(source.rawValue))
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        ValueRow(systemImage: RecordingSourceCopy.symbol(settings.recordingSource), tint: .neutral,
                                 title: RecordingSourceCopy.pickerTitle, value: RecordingSourceCopy.title(settings.recordingSource),
                                 accessory: .menu)
                    }
                    .buttonStyle(.plain)
                    .disabled(env.recorder.isActive)
                    .accessibilityValue(RecordingSourceCopy.title(settings.recordingSource))
                    .accessibilityIdentifier(AX.RecordingSource.picker)
                }
                LanguageSettingsRow()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.RecordingSource.section)
            if env.macAudioAvailable {
                SettingsFootnote(RecordingSourceCopy.footnote)
                    .accessibilityIdentifier(AX.RecordingSource.footnote)
            }
        }
    }
}

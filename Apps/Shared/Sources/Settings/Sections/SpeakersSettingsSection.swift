import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Speakers: Identify speakers, Recognise saved voices (off and disabled while Identify is off) and the
/// footnote.
///
/// The Voices row, the Run row and Copy voice matching log still sit in this card, where they have always been, so
/// the split out of `SettingsView` changed nothing on screen. The redesign deletes the first two (spec 2.6) and moves
/// the log to `TroubleshootingSettingsSection`.
struct SpeakersSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var profiles: [VoiceProfile]
    /// Shows a toast on the hosting screen: (text, SF Symbol name).
    let showToast: (String, String) -> Void

    var body: some View {
        @Bindable var settings = env.settings
        let saved = VoicesListModel.sortedProfiles(profiles)
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Speakers", badge: "New").padding(.top, 12).padding(.bottom, 6)
            SettingsCard {
                ToggleRow(systemImage: "person.2.wave.2", tint: .accent, title: "Identify speakers",
                          isOn: $settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.identifySpeakers)
                ToggleRow(systemImage: "person.crop.circle.badge.checkmark", tint: .accent, title: "Recognise saved voices",
                          isOn: Binding(get: { settings.identifySpeakers && settings.recogniseVoices },
                                        set: { settings.recogniseVoices = $0 }),
                          isEnabled: settings.identifySpeakers)
                    .accessibilityIdentifier(AX.Settings.recogniseVoices)
                Button { openVoices() } label: {
                    ValueRow(systemImage: "person.2", tint: .accent, title: "Voices", value: "\(saved.count) saved",
                             accessory: .dots(saved.prefix(2).map(\.colourSlot)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.voicesRow)
                ValueRow(systemImage: "clock", tint: .accent, title: "Run", value: "After recording", accessory: .none)
                    .accessibilityIdentifier(AX.Settings.runRow)
                CopyMatchLogRow(showToast: showToast)
            }
            SettingsFootnote("Speaker separation runs on-device once a recording ends.")
        }
    }

    /// Back to Voices when the user came from there; otherwise push it.
    private func openVoices() {
        if let i = router.path.lastIndex(of: .voices) {
            router.path.removeSubrange((i + 1)...)
        } else {
            router.path.append(.voices)
        }
    }
}

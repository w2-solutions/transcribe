import SwiftUI
import TranscribeDesign

/// The small secondary note under a Settings card ("Speaker separation runs on-device once a recording ends."),
/// shared by the section views so the iPhone root and the Mac tabs set it the same way.
struct SettingsFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }
}

/// A Settings section's uppercase header ("RECORDING"), left out where the section is the whole page or tab and its
/// name is already the title above it (the iPhone's iCloud page, the Mac's iCloud tab and the like): a page never
/// names itself twice.
struct SettingsSectionHeader: View {
    let title: String
    @Environment(\.settingsSectionHeaderHidden) private var isHidden

    init(_ title: String) { self.title = title }

    var body: some View {
        if isHidden {
            Color.clear.frame(height: 10).accessibilityHidden(true)
        } else {
            SectionHeader(title).padding(.top, 14).padding(.bottom, 6)
        }
    }
}

extension EnvironmentValues {
    /// Set on a section that is its page's (or tab's) only or first section under the same name.
    @Entry var settingsSectionHeaderHidden = false
}

extension View {
    /// The section's header repeats the page or tab title it sits under: leave it out.
    func settingsSectionHeaderHidden() -> some View { environment(\.settingsSectionHeaderHidden, true) }
}

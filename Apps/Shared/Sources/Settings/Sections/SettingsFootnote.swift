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

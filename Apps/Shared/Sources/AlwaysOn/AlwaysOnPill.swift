import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Always-on's indicator in the Library's bottom bar (iPhone, design §11): an ear in ink, never pulsing, so it never
/// reads as the recording dot, and the status line ("Listening · last 48 min"). It shows while the setting is on and no
/// recording runs, in the recording pill's place; a tap opens the panel (`isPanelPresented`, a sheet the Library
/// presents with a medium detent).
struct AlwaysOnPill: View {
    @Binding var isPanelPresented: Bool
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let line = env.alwaysOn.statusText
        Button {
            isPanelPresented = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "ear")
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityHidden(true)
                Text(line)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(DS.Colour.ink)
            .padding(.leading, 12)
            .padding(.trailing, 14)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(minHeight: DS.Space.hit)
        .accessibilityLabel(line)
        .accessibilityHint("Shows always-on listening")
        .accessibilityIdentifier(AX.AlwaysOn.pill)
    }
}

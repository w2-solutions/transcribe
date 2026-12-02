import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Always-on's indicator in the Library's status slot above the record key (iPhone, redesign §2.1.5): an ear in ink,
/// never pulsing, so it never reads as the recording dot, and the status line ("Listening · last 48 min"). It shows
/// while the setting is on and no recording runs (a running recording shows as the key's live strip); a tap opens
/// the panel (`isPanelPresented`, a sheet the Library presents with a medium detent). It has the look of a
/// `StatusCapsule`: 32 pt glass, 14 pt medium ink text that scales with Dynamic Type.
struct AlwaysOnPill: View {
    @Binding var isPanelPresented: Bool
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let line = env.alwaysOn.statusText
        Button {
            isPanelPresented = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "ear")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                Text(line)
                    .scaledFont(size: 14, weight: .medium, relativeTo: .subheadline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .foregroundStyle(DS.Colour.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            // A 44 pt touch area around the 32 pt pill on the iPhone (the status capsules' outset).
            .contentShape(Capsule().inset(by: -StatusCapsule.hitOutset))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel(line)
        .accessibilityHint("Shows always-on listening")
        .accessibilityIdentifier(AX.AlwaysOn.pill)
    }
}

import SwiftUI

/// A round on/off button for one view option (the chip bar's "Group by tag"): off is a neutral circle with an ink
/// glyph, on is an ink circle with an `onInk` glyph. 44 pt hit on the iPhone whatever its diameter; 40% opacity
/// while disabled.
public struct IconToggleButton: View {
    let systemImage: String
    let label: String
    @Binding var isOn: Bool
    let diameter: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    public init(systemImage: String, label: String, isOn: Binding<Bool>, diameter: CGFloat = 32) {
        self.systemImage = systemImage; self.label = label; self._isOn = isOn; self.diameter = diameter
    }

    static func hitOutset(_ diameter: CGFloat) -> CGFloat {
        #if os(iOS)
        Swift.max(0, DS.Space.hit - diameter) / 2
        #else
        0
        #endif
    }

    public var body: some View {
        Button { isOn.toggle() } label: {
            Circle()
                .fill(isOn ? DS.Colour.ink : DS.Colour.neutralFill)
                .frame(width: diameter, height: diameter)
                .overlay {
                    Image(systemName: systemImage)
                        .font(.system(size: (diameter * 0.44).rounded(), weight: .semibold))
                        .foregroundStyle(isOn ? DS.Colour.onInk : DS.Colour.ink)
                }
                // The circle lays out at its own size; on the iPhone its touch area reaches 44 pt.
                .contentShape(Rectangle().inset(by: -Self.hitOutset(diameter)))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

#Preview("Icon toggle") {
    @Previewable @State var on = false
    @Previewable @State var off = false
    HStack(spacing: 16) {
        IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: $on)
        IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: .constant(true))
        IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: $off).disabled(true)
        IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: .constant(true), diameter: 24)
    }
    .padding()
    .screenBackground()
}

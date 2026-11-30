import SwiftUI
import TranscribeCore
import TranscribeDesign

/// A person's colour (redesign round 2, D4): the 12 palette swatches in two rows, the app icon's six first (the only
/// ones given out by default), then six more. The chosen one is ringed. Setting `slot` is all it does: the caller saves
/// it (`LibraryStoring.setProfileColour`), which applies at once everywhere the person is drawn.
struct SpeakerColourPicker: View {
    @Binding var slot: Int

    init(slot: Binding<Int>) { _slot = slot }

    #if os(macOS)
    private static let swatch: CGFloat = 20
    private static let spacing: CGFloat = 8
    #else
    private static let swatch: CGFloat = 30
    private static let spacing: CGFloat = 10
    #endif

    private var rows: [[Int]] {
        let all = Array(SpeakerPalette.allSlots)
        let split = SpeakerSlots.defaultCount
        return [Array(all.prefix(split)), Array(all.dropFirst(split))]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: Self.spacing) {
                    ForEach(row, id: \.self) { s in swatch(s) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colour")
        .accessibilityIdentifier(AX.SpeakerColours.picker)
    }

    private func swatch(_ s: Int) -> some View {
        let selected = SpeakerSlots.wrapped(slot) == s
        let ring: CGFloat = 3
        return Button {
            slot = s
        } label: {
            Circle()
                .fill(SpeakerPalette.colour(slot: s).dot)
                .frame(width: Self.swatch, height: Self.swatch)
                .padding(ring + 1)
                .overlay(Circle().strokeBorder(selected ? DS.Colour.ink : Color.clear, lineWidth: 2))
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: Self.swatch * 0.42, weight: .bold))
                            // White, or ink on a light dot (dark mode's yellow, mint, lime).
                            .foregroundStyle(SpeakerPalette.mark(slot: s))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SpeakerPalette.name(slot: s))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AX.SpeakerColours.swatch(s))
        #if os(macOS)
        .help(SpeakerPalette.name(slot: s))
        #endif
    }
}

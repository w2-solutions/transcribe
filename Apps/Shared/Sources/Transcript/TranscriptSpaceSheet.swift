import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's space control (`transcript-redesign.md` "Header", `spaces.md`): why the recording is where it is,
/// then one pill per space and "No space" last. A pick moves the recording by hand (`setSpace(_:for:byHand: true)`),
/// so filing never moves it again. iPhone: a sheet at the medium detent; Mac: a popover from the subtitle's space name.
struct TranscriptSpaceSheet: View {
    let recordingID: UUID
    let current: UUID?
    let setByHand: Bool
    let spaces: [SpaceItem]
    /// The reason line, worked out by the caller when the sheet opens.
    let explanation: SpaceFiling.Explanation
    let onPick: (TranscriptSpaceControl.Option) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(TranscriptSpaceControl.title)
                .font(DS.Typo.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Text(explanation.line)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Space.sheetReason)
                .staticTextOnMac()
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(TranscriptSpaceControl.options(spaces: spaces, current: current)) { option in
                    Button {
                        onPick(option)
                        dismiss()
                    } label: {
                        TranscriptSpacePill(title: option.title, isCurrent: option.isCurrent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(option.isCurrent ? .isSelected : [])
                    .accessibilityIdentifier(option.isNone ? AX.Space.sheetNone : AX.Space.sheetItem(AX.slug(option.title)))
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 320, alignment: .leading)
        #else
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Space.sheet)
    }
}

/// A space pill: 44 high (Mac 32), fully round; the current space ink-filled with a checkmark.
private struct TranscriptSpacePill: View {
    let title: String
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
            }
            Text(title)
                .lineLimit(1)
        }
        .scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
        .foregroundStyle(isCurrent ? DS.Colour.onInk : DS.Colour.ink)
        .padding(.horizontal, 16)
        .frame(minHeight: height)
        .background {
            if isCurrent {
                Capsule(style: .continuous).fill(DS.Colour.ink)
            } else {
                Capsule(style: .continuous).fill(DS.Colour.neutralFill)
            }
        }
        .contentShape(Capsule(style: .continuous))
    }

    private var height: CGFloat {
        #if os(macOS)
        32
        #else
        44
        #endif
    }
}

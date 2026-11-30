import SwiftUI

/// A tag on a recording: a quiet neutral capsule with the tag's name. Never dashed, never a speaker colour, no glyph,
/// so a tag never reads as a person. Selected (an active filter or a drop target) is ink with `onInk` text.
/// Replaces `FolderChipLabel`. Not a button: the caller wraps it (a row's chip filters, a header's chip has a menu).
public struct TagChip: View {
    public enum Size: Sendable { case row /*22 iPhone, 18 Mac*/, header /*24 iPhone, 20 Mac*/ }

    /// Names longer than this are cut with a tail ellipsis in rows (the full name stays in the VoiceOver label).
    public static let rowNameLimit = 20

    let name: String
    let size: Size
    let isSelected: Bool
    private let a11y = DesignAccessibility()

    public init(name: String, size: Size = .row, isSelected: Bool = false) {
        self.name = name; self.size = size; self.isSelected = isSelected
    }

    #if os(macOS)
    private var height: CGFloat { size == .row ? 18 : 20 }
    private static let font = Font.system(size: 11, weight: .medium)
    #else
    private var height: CGFloat { size == .row ? 22 : 24 }
    private static let font = DS.Typo.caption.weight(.medium)
    #endif
    /// Grows the capsule with Dynamic Type; the minimum height stays 22 / 24 at the default size.
    @ScaledMetric(relativeTo: .caption) private var verticalPadding: CGFloat = 2

    /// The name as drawn: cut at 20 characters in rows.
    static func displayName(_ name: String, size: Size) -> String {
        guard size == .row, name.count > rowNameLimit else { return name }
        return String(name.prefix(rowNameLimit)).trimmingCharacters(in: .whitespaces) + "…"
    }

    public var body: some View {
        Text(Self.displayName(name, size: size))
            .font(Self.font)
            .foregroundStyle(isSelected ? DS.Colour.onInk : DS.Colour.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: height)
            .background {
                Capsule(style: .continuous).fill(isSelected ? DS.Colour.ink : DS.Colour.neutralFill)
            }
            .overlay {
                if a11y.increaseContrast && !isSelected {
                    Capsule(style: .continuous).strokeBorder(DS.Colour.secondary.opacity(0.55), lineWidth: 1)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tag, \(name)")
    }
}

#Preview("Tag chips") {
    VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 6) {
            TagChip(name: "Work")
            TagChip(name: "Ideas")
            TagChip(name: "A very long client project name")
        }
        HStack(spacing: 6) {
            TagChip(name: "Work", size: .header)
            TagChip(name: "Ideas", size: .header, isSelected: true)
        }
        TagChip(name: "Work").designAccessibility(increaseContrast: true)
    }
    .padding()
    .screenBackground()
}

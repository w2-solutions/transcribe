import SwiftUI

/// A tag on a recording: a quiet neutral capsule with the tag's emoji then its title (redesign round 2, D2: the emoji
/// makes tags distinct; there is no tag glyph). Never dashed, never a speaker colour, so a tag never reads as a person.
/// Selected (an active filter or a drop target) is ink with `onInk` text. Not a button: the caller wraps it (a row's
/// chip filters, a header's chip has a menu). Pass `Folder.displayEmoji` and `Folder.title` (TranscribeKit), so a tag
/// without its own emoji draws its default one. The emoji draws through `TagGlyph`, so Tag icons set to Symbols shows
/// its symbol.
public struct TagChip: View {
    public enum Size: Sendable { case row /*22 iPhone, 18 Mac*/, header /*24 iPhone, 20 Mac*/ }

    /// Names longer than this are cut with a tail ellipsis in rows (the full name stays in the VoiceOver label).
    public static let rowNameLimit = 20

    let emoji: String
    let title: String
    let size: Size
    let isSelected: Bool
    private let a11y = DesignAccessibility()

    /// - Parameters:
    ///   - emoji: the emoji drawn first (`Folder.displayEmoji`; always one).
    ///   - title: the tag's title without its emoji (`Folder.title`); may be empty for a tag named only by an emoji.
    public init(emoji: String, title: String, size: Size = .row, isSelected: Bool = false) {
        self.emoji = emoji; self.title = title; self.size = size; self.isSelected = isSelected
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

    /// What VoiceOver reads: "Tag, Work" (the title; the emoji alone when there is no title).
    static func accessibilityLabel(emoji: String, title: String) -> String { "Tag, \(title.isEmpty ? emoji : title)" }

    public var body: some View {
        HStack(spacing: 4) {
            TagGlyph(emoji)
                .font(Self.font)
            if !title.isEmpty {
                Text(Self.displayName(title, size: size))
                    .font(Self.font)
            }
        }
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
        .accessibilityLabel(Self.accessibilityLabel(emoji: emoji, title: title))
    }
}

#Preview("Tag chips") {
    VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 6) {
            TagChip(emoji: "💼", title: "Work")
            TagChip(emoji: "💡", title: "Ideas")
            TagChip(emoji: "📌", title: "A very long client project name")
        }
        HStack(spacing: 6) {
            TagChip(emoji: "💼", title: "Work", size: .header)
            TagChip(emoji: "💡", title: "Ideas", size: .header, isSelected: true)
        }
        TagChip(emoji: "🙂", title: "Personal").designAccessibility(increaseContrast: true)
    }
    .padding()
    .screenBackground()
}

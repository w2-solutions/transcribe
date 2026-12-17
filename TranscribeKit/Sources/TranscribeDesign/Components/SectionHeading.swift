import SwiftUI

/// A section heading with an optional count or control at its right (redesign of 2026-12-16).
///
/// | Style | Title | Trailing text | Where |
/// |---|---|---|---|
/// | `.timeline` | 20 pt bold ink (Mac 15) | the row count, 13 pt secondary (Mac 12) | the timeline's day, week, month and year headings (board Main: "Yesterday" · "3"); the first heading carries the Group by control instead |
/// | `.list` | 13 pt semibold secondary (Mac 12) | 12 pt secondary (Mac 11) | grouped lists (P-iPhone-People: "Voices" · "5 voices"; SH-iPhone-ShareSheet: "They get", "People") |
///
/// Not the uppercased `SectionHeader` of the old screens. It is a header for VoiceOver, its value the title (so a UI
/// test reads `home.section.<i>`'s heading from its value).
public struct SectionHeading<Accessory: View>: View {
    public typealias Style = SectionHeadingStyle

    let title: String
    let trailing: String?
    let style: Style
    let id: String?
    let accessory: Accessory

    /// A heading with a control at its right (the first timeline heading's Group by).
    public init(_ title: String, style: Style = .timeline, id: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self.trailing = nil; self.style = style; self.id = id; self.accessory = accessory()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .modifier(HeadingFont(style: style, trailing: false))
                .foregroundStyle(style == .timeline ? DS.Colour.ink : DS.Colour.secondary)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(title)
                .modifier(OptionalAccessibilityID(id: id))
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .modifier(HeadingFont(style: style, trailing: true))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
            accessory
        }
        .padding(.horizontal, style == .timeline ? 2 : 4)
        .padding(.top, style == .list ? 8 : 0)
    }
}

public extension SectionHeading where Accessory == EmptyView {
    /// A heading with an optional count or note at its right ("3", "5 voices").
    init(_ title: String, trailing: String? = nil, style: Style = .timeline, id: String? = nil) {
        self.title = title; self.trailing = trailing; self.style = style; self.id = id; self.accessory = EmptyView()
    }
}

private struct HeadingFont: ViewModifier {
    let style: SectionHeadingStyle
    let trailing: Bool

    func body(content: Content) -> some View {
        #if os(macOS)
        switch (style, trailing) {
        case (.timeline, false): content.font(.system(size: 15, weight: .bold))
        case (.timeline, true): content.font(.system(size: 12))
        case (.list, false): content.font(.system(size: 12, weight: .semibold))
        case (.list, true): content.font(.system(size: 11))
        }
        #else
        switch (style, trailing) {
        case (.timeline, false): content.scaledFont(size: 20, weight: .bold, relativeTo: .title3)
        case (.timeline, true): content.scaledFont(size: 13, relativeTo: .footnote)
        case (.list, false): content.scaledFont(size: 13, weight: .semibold, relativeTo: .footnote)
        case (.list, true): content.scaledFont(size: 12, relativeTo: .caption)
        }
        #endif
    }
}

/// `SectionHeading.Style`: the timeline's big headings, or a grouped list's small ones.
public enum SectionHeadingStyle: Sendable, Equatable { case timeline, list }

#Preview("Section headings") {
    VStack(alignment: .leading, spacing: 14) {
        SectionHeading("Today") {
            Text("Day · Week · Month · Year").font(.footnote).foregroundStyle(DS.Colour.secondary)
        }
        SectionHeading("Yesterday", trailing: "3")
        SectionHeading("Voices", trailing: "5 voices", style: .list)
        SectionHeading("They get", style: .list)
    }
    .padding(16)
    .screenBackground()
}

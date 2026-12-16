import SwiftUI

/// The redesign's grouped list (redesign of 2026-12-16; boards S-iPhone-Settings, Spaces-Manage, P-iPhone-People,
/// SH-iPhone-ShareSheet, S-iPhone-iCloud): rows on one plain card, a 1 pt `divider` between them, the rows inset 16 on
/// the leading side and 14 on the trailing side, the dividers running across the rows' width. iPhone: `surface`,
/// radius 20, the soft card shadow. Mac: radius 12, a hairline edge, inset 12 on both sides. Each row sets its own
/// height (52 pt on the iPhone, as `SettingsStateRow` does). Not glass.
///
/// Unlike the older `SettingsCard` (radius 28, dividers inset to the text column), this is what every new screen uses.
public struct ListCard<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    #if os(macOS)
    private static var leading: CGFloat { 12 }
    private static var trailing: CGFloat { 12 }
    #else
    private static var leading: CGFloat { 16 }
    private static var trailing: CGFloat { 14 }
    #endif

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1)
                            .accessibilityHidden(true)
                    }
                    subview
                }
            }
        }
        .padding(.leading, Self.leading)
        .padding(.trailing, Self.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: DS.Radius.list)
    }
}

/// A footnote under a card ("Drag to change the order. …"): 13 pt on an 18 pt line, secondary, inset 4 (Mac 12 pt).
/// For one with "More", use `MoreText`.
public struct ListFootnote: View {
    let text: String
    let id: String?

    public init(_ text: String, id: String? = nil) { self.text = text; self.id = id }

    public var body: some View {
        Text(text)
            .modifier(FootnoteFont())
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .modifier(OptionalAccessibilityID(id: id))
    }
}

/// 13 pt footnote type (`DS.Typo.meta`) with the boards' 18 pt line on the iPhone; 12 pt on the Mac.
struct FootnoteFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12)).lineSpacing(2)
        #else
        content.font(DS.Typo.meta).lineSpacing(1.5)
        #endif
    }
}

#Preview("List card") {
    VStack(alignment: .leading, spacing: 10) {
        ListCard {
            HStack(spacing: 12) {
                PersonDisc(initial: "K", slot: 0, diameter: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Karan").font(.callout.weight(.medium))
                    Text("In 12 recordings").font(.footnote).foregroundStyle(DS.Colour.secondary)
                }
                Spacer()
            }
            .frame(minHeight: 52)
            HStack(spacing: 12) {
                PersonDisc(initial: "D", slot: nil, diameter: 40)
                Text("Dana").font(.callout.weight(.medium))
                Spacer()
            }
            .frame(minHeight: 52)
        }
        ListFootnote("Drag to change the order. Recordings shows your spaces in this order; swipe the row of names to reach the rest.")
    }
    .padding(16)
    .screenBackground()
}

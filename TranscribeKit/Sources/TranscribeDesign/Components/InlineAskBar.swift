import SwiftUI

/// The inline ask at the foot of a timeline row (redesign of 2026-12-16, `home-timeline.md` "A row"; boards Main and
/// A2-Mac): a hairline, then "Is this Priya?" with "No" (a grey pill) and "Yes" (an accent pill). Which speaker is
/// asked, and what Yes and No do, are `RowAsk`'s (TranscribeKit); this only draws it.
///
/// iPhone: the question 15 pt semibold, the pills 44 high, 15 pt semibold, 18 in. Mac: 13 pt, the pills 24 high with
/// radius 7, "No" in medium weight.
public struct InlineAskBar: View {
    let question: String
    let noTitle: String
    let yesTitle: String
    let id: String?
    let noID: String?
    let yesID: String?
    let onNo: () -> Void
    let onYes: () -> Void

    /// - Parameters:
    ///   - question: "Is this Priya?"
    ///   - id, noID, yesID: `AX.Home.rowAsk(i)`, `.rowAskNo(i)`, `.rowAskYes(i)`.
    public init(question: String, noTitle: String = "No", yesTitle: String = "Yes", id: String? = nil,
                noID: String? = nil, yesID: String? = nil, onNo: @escaping () -> Void, onYes: @escaping () -> Void) {
        self.question = question; self.noTitle = noTitle; self.yesTitle = yesTitle
        self.id = id; self.noID = noID; self.yesID = yesID; self.onNo = onNo; self.onYes = onYes
    }

    #if os(macOS)
    private static let gap: CGFloat = 6
    #else
    private static let gap: CGFloat = 8
    private static let top: CGFloat = 8
    #endif

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            #if os(iOS)
            Rectangle().fill(DS.Colour.divider).frame(height: 1)
                .accessibilityHidden(true)
            #endif
            HStack(spacing: Self.gap) {
                Text(question)
                    .modifier(AskFont(size: Self.questionSize, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(OptionalAccessibilityID(id: id))
                AskPill(title: noTitle, prominent: false, id: noID, action: onNo)
                AskPill(title: yesTitle, prominent: true, id: yesID, action: onYes)
            }
            #if os(macOS)
            // Board Main: a soft accent bar of its own.
            .padding(.leading, 10)
            .padding([.vertical, .trailing], 5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.accentFill))
            #else
            .padding(.top, Self.top)
            #endif
        }
        #if os(macOS)
        .padding(.top, 2)
        #endif
        .accessibilityElement(children: .contain)
    }

    #if os(macOS)
    private static let questionSize: CGFloat = 13
    #else
    private static let questionSize: CGFloat = 15
    #endif
}

/// 15 pt following Dynamic Type on the iPhone (`.subheadline`); a fixed size on the Mac.
private struct AskFont: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: size, weight: weight))
        #else
        content.scaledFont(size: size, weight: weight, relativeTo: .subheadline)
        #endif
    }
}

private struct AskPill: View {
    let title: String
    let prominent: Bool
    let id: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .modifier(AskFont(size: Self.fontSize, weight: prominent || !Self.isMac ? .semibold : .medium))
                .foregroundStyle(prominent ? DS.Colour.onAccent : DS.Colour.ink)
                .lineLimit(1)
                .padding(.horizontal, Self.padding)
                .frame(minHeight: Self.height)
                .background {
                    #if os(macOS)
                    Capsule(style: .continuous)
                        .fill(prominent ? DS.Colour.accent : DS.Colour.surface)
                    #else
                    Capsule(style: .continuous)
                        .fill(prominent ? DS.Colour.accent : DS.Colour.neutralFill)
                    #endif
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .modifier(OptionalAccessibilityID(id: id))
    }

    #if os(macOS)
    static let isMac = true
    static let fontSize: CGFloat = 13
    static let height: CGFloat = 24
    static let padding: CGFloat = 11
    #else
    static let isMac = false
    static let fontSize: CGFloat = 15
    static let height: CGFloat = 44
    static let padding: CGFloat = 18
    #endif
}

#Preview("Inline ask") {
    VStack(alignment: .leading, spacing: 8) {
        Text("Physio appointment").font(.headline)
        InlineAskBar(question: "Is this Priya?", onNo: {}, onYes: {})
    }
    .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
    .surfaceCard()
    .padding()
    .screenBackground()
}

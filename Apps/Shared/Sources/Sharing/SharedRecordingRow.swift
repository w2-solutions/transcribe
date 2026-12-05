import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One copy shared with this account (`sharing-ui.md` "Lists"), in the iPhone's Shared with me screen and the Mac's
/// shared list: a plain row like the Library's.
///
/// ```
/// ●  Planning the site visit                         0:20
///    Sam and Karan planned the site visit for next week.
///    Transcript
/// ```
///
/// Line 1: the unseen dot, the title (the sender's, else the date) and the length. Line 2: the preview
/// (`SharedListModel.preview`: the sender's overview, the transcript's start, or "Sam shared the summary only.").
/// Line 3: the level's short form, or "Update needed" for a copy in a newer format. VoiceOver reads the row as one
/// element (`summaryElement`), whose default action opens the copy; the visible lines are hidden from it, as in the
/// Library's `RecordingRow` (final review: each was read again after the summary). Ids: `sharedWithMe.card.<i>`, its
/// `.status` (value `new` or `seen`) and, in Debug builds only, `.level` (a probe whose label is line 3).
struct SharedRecordingRow: View {
    enum Metrics { case phone, mac }

    let item: SharedItem
    let index: Int
    let metrics: Metrics
    var isSelected = false
    /// The row's tap (a click on the Mac) and VoiceOver's default action: open the copy.
    let onOpen: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The phone's title line height, for the unseen dot on a title of two lines (as the Library's `RecordingRow`).
    @ScaledMetric(relativeTo: .headline) private var phoneTitleLine: CGFloat = 22

    private var inset: CGFloat { metrics == .phone ? 20 : 12 }
    /// An accessibility text size on the iPhone: the title may take two lines and the preview three, as in the
    /// Library's rows, instead of the title being cut after a word or two beside the length.
    private var isLarge: Bool { metrics == .phone && dynamicTypeSize.isAccessibilitySize }
    private var title: String { item.title.flatMap { $0.isEmpty ? nil : $0 } ?? DisplayFormat.cardDate(item.createdAt) }
    private var levelText: String {
        if item.newerFormat { return SharingCopy.updateNeeded }
        return item.level.map(SharingCopy.levelShort) ?? SharingCopy.updateNeeded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(isLarge ? 2 : 1)
                    .layoutPriority(1)
                    .overlay(alignment: isLarge ? .topLeading : .leading) { if item.isUnseen { unseenDot } }
                Spacer(minLength: 0)
                Text(DisplayFormat.duration(item.duration))
                    .font(DS.Typo.mono)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize()
            }
            .accessibilityHidden(true)
            if !item.preview.isEmpty {
                Text(item.preview)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(isLarge ? 3 : 2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, metrics == .phone ? 4 : 3)
                    .accessibilityHidden(true)
            }
            Text(levelText)
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .padding(.top, metrics == .phone ? 6 : 5)
                .accessibilityHidden(true)
                .overlay(alignment: .topLeading) { levelProbe }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, metrics == .phone ? 12 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.accentFill) }
        }
        .background { summaryElement }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SharedWithMe.card(index))
    }

    private var unseenDot: some View {
        let size: CGFloat = metrics == .phone ? 8 : 6
        return Circle()
            .fill(DS.Colour.accent)
            .frame(width: size, height: size)
            .frame(height: isLarge ? phoneTitleLine : nil)
            .offset(x: -(inset + size) / 2)
            .accessibilityHidden(true)
    }

    /// Debug builds: line 3 for the UI tests (`sharedWithMe.card.<i>.level`, its label the level), a 1 pt element, since
    /// the visible line is hidden from VoiceOver. Nothing in Release builds.
    @ViewBuilder private var levelProbe: some View {
        #if DEBUG
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(levelText)
            .accessibilityIdentifier(AX.SharedWithMe.cardLevel(index))
            .staticTextOnMac()
        #endif
    }

    /// The row for VoiceOver: title, length, preview and level in one element, its value `new` or `seen`.
    private var summaryElement: some View {
        Color.clear
            .accessibilityElement()
            .accessibilityLabel([title, DisplayFormat.duration(item.duration), item.preview, levelText]
                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityValue(item.isUnseen ? "new" : "seen")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onOpen() }
            .accessibilityIdentifier(AX.SharedWithMe.cardStatus(index))
            .staticTextOnMac()
    }
}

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
/// element, whose default action opens the copy. Ids: `sharedWithMe.card.<i>`, its `.status` (value `new` or `seen`) and `.level`.
struct SharedRecordingRow: View {
    enum Metrics { case phone, mac }

    let item: SharedItem
    let index: Int
    let metrics: Metrics
    var isSelected = false
    /// The row's tap (a click on the Mac) and VoiceOver's default action: open the copy.
    let onOpen: () -> Void

    private var inset: CGFloat { metrics == .phone ? 20 : 12 }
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
                    .lineLimit(1)
                    .layoutPriority(1)
                    .overlay(alignment: .leading) { if item.isUnseen { unseenDot } }
                Spacer(minLength: 0)
                Text(DisplayFormat.duration(item.duration))
                    .font(DS.Typo.mono)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize()
            }
            if !item.preview.isEmpty {
                Text(item.preview)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, metrics == .phone ? 4 : 3)
            }
            Text(levelText)
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .padding(.top, metrics == .phone ? 6 : 5)
                .accessibilityIdentifier(AX.SharedWithMe.cardLevel(index))
                .staticTextOnMac()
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
            .offset(x: -(inset + size) / 2)
            .accessibilityHidden(true)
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

import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One result in Search: a timeline row (`home-timeline.md` "A row") with the keyword marked. The gutter has the time
/// and, for the user's own recording, its space. Own recordings: the unseen dot, the title (its match marked) and the
/// duration; the transcript's excerpt round the keyword (the match marked, "Match: …"), else the preview; the people
/// stack and line and the first tag. A shared copy is outlined, opens with "From Sam", and has no people or tags.
/// Search rows have no swipe actions, ask or menu: the home timeline has those; a tap opens the result.
struct SearchTabResultRow: View {
    let result: SearchTabResult
    let keyword: String
    let excerpt: KeywordExcerpt?
    let tagsByID: [UUID: Folder]
    let onOpen: () -> Void

    private var row: TimelineRow { result.row }
    private var i: Int { result.index }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            TimelineRail(time: row.time, spaceName: row.spaceName)
            TimelineCard(style: result.shared == nil ? .filled : .outlined) {
                if let sender = row.sender {
                    senderLine(sender)
                }
                titleLine
                secondLine
                if result.shared == nil {
                    peopleLine
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(row.kind)
        .accessibilityAction(.default, onOpen)
        .accessibilityIdentifier(AX.Search.result(i))
    }

    // MARK: Lines

    private func senderLine(_ sender: TimelineSender) -> some View {
        HStack(spacing: 7) {
            PersonDisc(initial: sender.initial, slot: sender.slot, diameter: 22)
            Text(sender.marker)
                .scaledFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(SpeakerPalette.colour(slot: sender.slot).text)
                .lineLimit(1)
                .accessibilityIdentifier(AX.Search.resultSender(i))
            Spacer(minLength: 0)
            if row.isUnseen { UnseenDot() }
        }
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 7) {
                if row.isUnseen && row.sender == nil { UnseenDot() }
                MarkedText(text: row.title, range: result.titleMatch(keyword: keyword))
                    .scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .accessibilityIdentifier(AX.Search.resultTitle(i))
            }
            Spacer(minLength: 0)
            if !row.duration.isEmpty {
                Text(row.duration)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var secondLine: some View {
        if let excerpt {
            MarkedText(text: excerpt.text, range: excerpt.matchRange)
                .scaledFont(size: 15, relativeTo: .subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(2)
                .accessibilityLabel("Match: \(excerpt.text)")
                .accessibilityIdentifier(AX.Search.resultExcerpt(i))
        } else if !row.preview.isEmpty {
            Text(row.preview)
                .scaledFont(size: 15, relativeTo: .subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(2)
                .accessibilityIdentifier(AX.Search.resultPreview(i))
        }
    }

    @ViewBuilder private var peopleLine: some View {
        let tag = row.primaryTagID.flatMap { tagsByID[$0] }
        if !row.people.isEmpty || tag != nil {
            HStack(spacing: 8) {
                if !row.people.isEmpty {
                    PeopleStack(discs: row.people.enumerated().map { n, person in
                        PeopleStack.Disc(id: "\(n)", initial: person.isNamed ? person.initial : nil,
                                         slot: person.slot ?? 0)
                    })
                    .accessibilityHidden(true)
                    peopleText
                        .scaledFont(size: 13, relativeTo: .footnote)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let tag {
                    TagChip(emoji: tag.displayEmoji, title: tag.title)
                    if row.moreTagCount > 0 {
                        Text("+\(row.moreTagCount)")
                            .scaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                            .foregroundStyle(DS.Colour.secondary)
                    }
                }
            }
        }
    }

    /// "Karan and Liam", each named person semibold in their colour's text shade.
    private var peopleText: Text {
        row.peopleParts.reduce(Text(verbatim: "")) { line, part in
            switch part {
            case .person(let name, let slot, _):
                let piece = Text(verbatim: name)
                    .fontWeight(.semibold)
                    .foregroundStyle(slot.map { SpeakerPalette.colour(slot: $0).text } ?? DS.Colour.ink)
                return Text("\(line)\(piece)")
            case .text(let text):
                return Text("\(line)\(Text(verbatim: text))")
            }
        }
    }
}

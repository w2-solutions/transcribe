import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The rows of the Mac People list (board P-Mac-People; `people.md` "Mac People"): sizes from the board, the Mac's
// fixed type (no Dynamic Type on the Mac). The rows hold no rules: what they say comes from `PeopleListModel` and
// `MacPeopleModel`.

/// The board's sizes for the left column.
enum MacPeopleMetrics {
    static let columnWidth: CGFloat = 352
    static let disc: CGFloat = 34
    static let rowRadius: CGFloat = 10
    static let cardRadius: CGFloat = 14
    static let detailRadius: CGFloat = 18
    static let pillHeight: CGFloat = 26
}

/// A small pill button: "Name" (accent text on a 10 % accent fill) or "Discard" (red text on the neutral fill), 26 high.
struct MacPeoplePill: View {
    enum Tone { case accent, destructive }
    let title: String
    let tone: Tone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tone == .accent ? DS.Colour.accentText : DS.Colour.destructive)
                .padding(.horizontal, 11)
                .frame(height: MacPeopleMetrics.pillHeight)
                .background(Capsule(style: .continuous)
                    .fill(tone == .accent ? DS.Colour.accentFill : DS.Colour.neutralFill))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// An unnamed or suggested voice: the dashed "?" disc in its colour, "Priya?" or "Speaker 3", "Today · 27 min
/// recording", and "Name"; "Discard" while the pointer is over the row or the row is selected (and always in the
/// context menu). Clicking the row selects it; the pills act at once.
struct MacUnnamedRow: View {
    let voice: PeopleListModel.UnnamedVoice
    let subtitle: String
    let index: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onName: () -> Void
    let onDiscard: () -> Void
    let onOpenRecording: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            PersonDisc(initial: nil, slot: voice.slot, diameter: MacPeopleMetrics.disc)
            VStack(alignment: .leading, spacing: 0) {
                Text(voice.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isHovering || isSelected {
                MacPeoplePill(title: "Discard", tone: .destructive, action: onDiscard)
                    .accessibilityLabel("Discard this voice")
                    .accessibilityIdentifier(AX.People.unnamedRowDiscard(index))
            }
            MacPeoplePill(title: "Name", tone: .accent, action: onName)
                .accessibilityLabel("Name \(voice.title)")
                .accessibilityIdentifier(AX.People.unnamedRowName(index))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: MacPeopleMetrics.rowRadius, style: .continuous)
                .fill(isSelected ? DS.Colour.accentFill : Color.clear)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Name…", action: onName)
            Button("Open Recording", action: onOpenRecording)
            Divider()
            Button("Discard Voice", role: .destructive, action: onDiscard)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(voice.title). \(subtitle)")
        .accessibilityValue(voice.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Discard Voice", onDiscard)
        .accessibilityIdentifier(AX.People.unnamedRow(index))
    }
}

/// A saved voice: the filled disc in their colour, the name ("You" after the user's own), the subtitle (amber when
/// the voice needs a new sample here), a shared-with glyph when the user shares with them, and the voice's bars.
struct MacVoiceRow: View {
    let person: PeopleListModel.Person
    let index: Int
    let isSelected: Bool
    /// The user shares with this person (a `SharePerson` is linked to the voice).
    let isSharedWith: Bool
    let onSelect: () -> Void

    var body: some View {
        let colour = SpeakerPalette.colour(slot: person.slot)
        let subtitle = person.subtitle(platform: .mac)
        Button(action: onSelect) {
            HStack(spacing: 10) {
                PersonDisc(initial: person.initial, slot: person.slot, diameter: MacPeopleMetrics.disc)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(person.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(1)
                        if person.isMe { StatusPill("You", compact: true) }
                        if isSharedWith {
                            Image(systemName: "person.2")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(DS.Colour.secondary)
                                .help("You share with \(person.name)")
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(person.isWarning ? DS.Colour.warningText : DS.Colour.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MiniBars(peaks: VoicesListModel.fallbackBars, color: colour.text, barWidth: 2, spacing: 2, maxHeight: 18)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: MacPeopleMetrics.rowRadius, style: .continuous)
                    .fill(isSelected ? DS.Colour.accentFill : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MacPeopleModel.voiceLabel(person, sharedWith: isSharedWith, platform: .mac))
        .accessibilityValue(person.name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AX.People.voice(index))
    }
}

/// A row with a grey disc, a title, a subtitle and an optional trailing state, then a chevron: a person the user
/// shares with ("Dana", "Nothing shared yet", "Invited") or someone who shares with them ("Sam", "2 recordings").
struct MacPeopleLinkRow: View {
    let initial: String
    let title: String
    let subtitle: String
    let status: String?
    let isSelected: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                PersonDisc(initial: initial, slot: nil, diameter: MacPeopleMetrics.disc)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let status {
                    Text(status)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: MacPeopleMetrics.rowRadius, style: .continuous)
                    .fill(isSelected ? DS.Colour.accentFill : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, subtitle, status].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(id)
    }
}

/// A section heading of the list: "Voices" with "5 voices" at the right (the kit's `.list` heading, padded as the
/// board's 10/10/2/10).
struct MacPeopleHeading: View {
    let title: String
    let trailing: String?
    let id: String

    var body: some View {
        SectionHeading(title, trailing: trailing, style: .list, id: id)
            .padding(.horizontal, 6)
            .padding(.bottom, 2)
    }
}

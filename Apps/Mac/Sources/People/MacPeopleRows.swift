import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The rows of the Mac People list (board P-Mac-People; `people.md` "Mac People"): sizes from the board, the Mac's
// fixed type (no Dynamic Type on the Mac). The rows hold no rules: what they say comes from `PeopleListModel` and
// `MacPeopleModel`.

/// The board's sizes for the left column.
enum MacPeopleMetrics {
    static let disc: CGFloat = 34
    static let rowRadius: CGFloat = 10
    static let cardRadius: CGFloat = 14
    static let detailRadius: CGFloat = 18
    static let pillHeight: CGFloat = 26
}

/// A small pill button, 26 high: "Name" (accent text on a 10 % accent fill), "Discard" (red text on the neutral
/// fill), "No" (ink on the neutral fill) or "Yes" (the row's one primary action: white on the accent).
struct MacPeoplePill: View {
    enum Tone { case accent, destructive, neutral, primary }
    let title: String
    let tone: Tone
    let action: () -> Void

    private var textColour: Color {
        switch tone {
        case .accent: DS.Colour.accentText
        case .destructive: DS.Colour.destructive
        case .neutral: DS.Colour.ink
        case .primary: DS.Colour.onAccent
        }
    }

    private var fillColour: Color {
        switch tone {
        case .accent: DS.Colour.accentFill
        case .destructive, .neutral: DS.Colour.neutralFill
        case .primary: DS.Colour.accent
        }
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(textColour)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(height: MacPeopleMetrics.pillHeight)
                .background(Capsule(style: .continuous).fill(fillColour))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// A chosen row, as the timeline's (boards Main, M-People): a white card in an accent outline.
struct MacPeopleSelection: View {
    let isSelected: Bool

    var body: some View {
        if isSelected {
            let shape = RoundedRectangle(cornerRadius: MacPeopleMetrics.rowRadius, style: .continuous)
            shape.fill(DS.Colour.surface)
                .overlay { shape.strokeBorder(DS.Colour.accent, lineWidth: 1.5) }
        }
    }
}

/// An unnamed or suggested voice (glass build of 2026-12-19, board M-People; `iphone-glass.md` "Mac People"): a play
/// button for a clip of the voice, its dashed chip in its colour ("Priya?" or "Speaker 3"), and under them "Today ·
/// 27 min recording".
///
/// - A suggested voice that is not selected shows "No" and "Yes" (the row ask's answers).
/// - The selected row shows an inline field, "Name this person": Return saves the name and labels every turn. Its
///   pill then reads "More…" and still opens the Name sheet (the id stays `people.unnamed.row.<i>.name`).
/// - "Discard" shows while the pointer is over the row or the row is selected (and always in the context menu).
///
/// Clicking the row selects it; the pills act at once. The field is never focused by itself, so the list keeps its
/// keys (↑/↓, Return, ⌫) until the user clicks into it; Esc gives the keys back.
struct MacUnnamedRow: View {
    /// The voice's clip, as the row's play button needs it.
    struct Clip {
        var canPlay = false
        var isPlaying = false
        var toggle: () -> Void = {}
    }

    let voice: PeopleListModel.UnnamedVoice
    let subtitle: String
    let index: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onName: () -> Void
    let onDiscard: () -> Void
    let onOpenRecording: () -> Void
    let clip: Clip
    let draft: Binding<String>
    let onSubmitName: () -> Void
    /// "No" and "Yes" on a suggested voice; nil shows neither.
    let onAnswer: ((RowAsk.Answer) -> Void)?

    @State private var isHovering = false
    @FocusState private var fieldFocused: Bool

    init(voice: PeopleListModel.UnnamedVoice, subtitle: String, index: Int, isSelected: Bool,
         onSelect: @escaping () -> Void, onName: @escaping () -> Void, onDiscard: @escaping () -> Void,
         onOpenRecording: @escaping () -> Void, clip: Clip = Clip(), draft: Binding<String> = .constant(""),
         onSubmitName: @escaping () -> Void = {}, onAnswer: ((RowAsk.Answer) -> Void)? = nil) {
        self.voice = voice
        self.subtitle = subtitle
        self.index = index
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.onName = onName
        self.onDiscard = onDiscard
        self.onOpenRecording = onOpenRecording
        self.clip = clip
        self.draft = draft
        self.onSubmitName = onSubmitName
        self.onAnswer = onAnswer
    }

    private var suggestedName: String? {
        guard let name = voice.suggestedName, !name.isEmpty else { return nil }
        return name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                playButton
                SpeakerChip(name: suggestedName ?? MacPeopleModel.keptName(voice), slot: voice.slot,
                            style: suggestedName == nil ? .unnamed : .suggested, size: .compact)
                if isSelected {
                    nameField
                } else {
                    Spacer(minLength: 4)
                    if suggestedName != nil, let onAnswer {
                        MacPeoplePill(title: "No", tone: .neutral) { onAnswer(.no) }
                            .accessibilityLabel("No, not \(suggestedName ?? "")")
                            .accessibilityIdentifier(AX.People.unnamedRowNo(index))
                        MacPeoplePill(title: "Yes", tone: .primary) { onAnswer(.yes) }
                            .accessibilityLabel("Yes, this is \(suggestedName ?? "")")
                            .accessibilityIdentifier(AX.People.unnamedRowYes(index))
                    }
                }
                if !nameOnSecondLine { namePill }
            }
            HStack(alignment: .center, spacing: 8) {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if nameOnSecondLine { namePill }
                if isHovering || isSelected {
                    MacPeoplePill(title: "Discard", tone: .destructive, action: onDiscard)
                        .accessibilityLabel("Discard this voice")
                        .accessibilityIdentifier(AX.People.unnamedRowDiscard(index))
                }
            }
            .padding(.leading, 34)
            .frame(minHeight: MacPeopleMetrics.pillHeight)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            MacPeopleSelection(isSelected: isSelected)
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

    /// The chip and the name field, or No and Yes, have the first line to themselves.
    private var nameOnSecondLine: Bool { isSelected || (suggestedName != nil && onAnswer != nil) }

    private var namePill: some View {
        MacPeoplePill(title: isSelected ? "More…" : "Name", tone: .accent, action: onName)
            .accessibilityLabel("Name \(voice.title)")
            .accessibilityIdentifier(AX.People.unnamedRowName(index))
    }

    private var playButton: some View {
        Button(action: clip.toggle) {
            Image(systemName: clip.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(clip.canPlay ? DS.Colour.accentText : DS.Colour.tertiary)
                .frame(width: 26, height: 26)
                .background { Circle().fill(DS.Colour.surface) }
                .overlay { Circle().strokeBorder(DS.Colour.divider, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!clip.canPlay)
        .accessibilityLabel(clip.isPlaying ? "Pause this voice" : "Play this voice")
        .accessibilityIdentifier(AX.People.unnamedRowPlay(index))
    }

    private var nameField: some View {
        TextField("Name this person", text: draft)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(DS.Colour.ink)
            .autocorrectionDisabled()
            .focused($fieldFocused)
            .onSubmit(onSubmitName)
            .onExitCommand { fieldFocused = false }
            .padding(.horizontal, 8)
            .frame(height: MacPeopleMetrics.pillHeight)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DS.Colour.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(fieldFocused ? DS.Colour.accent : DS.Colour.divider,
                                  lineWidth: fieldFocused ? 1.5 : 1)
            }
            .accessibilityLabel("Name this person")
            .accessibilityIdentifier(AX.People.unnamedRowField(index))
    }
}

/// A saved voice: the filled disc in their colour, the name ("You" after the user's own), the subtitle (amber when
/// the voice needs a new sample here) and a shared-with glyph when the user shares with them. (The bars at the right
/// went with the glass build: board M-People has none.)
struct MacVoiceRow: View {
    let person: PeopleListModel.Person
    let index: Int
    let isSelected: Bool
    /// The user shares with this person (a `SharePerson` is linked to the voice).
    let isSharedWith: Bool
    let onSelect: () -> Void

    var body: some View {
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
                            Image(systemName: "square.and.arrow.up")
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
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                MacPeopleSelection(isSelected: isSelected)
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
                MacPeopleSelection(isSelected: isSelected)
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

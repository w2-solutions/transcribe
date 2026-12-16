import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's header (redesign §2.3.2), which scrolls with the text: the speakers line, the "Is this Karan?"
/// line, and the tags line. Nothing here asks the user to name anyone: an unnamed voice is a finished state, named
/// by tapping its chip (or ⋯ Name speakers…). A named person's chip has a context menu with their colour (round 2,
/// D4; the same choice as the Voice profile's Colour row).
struct TranscriptSpeakersLine: View {
    let speakers: [TranscriptSpeaker]
    /// Nil on a shared transcript (`sharing-ui.md` "The shared transcript"): the chips are plain, not buttons, with no
    /// colour menu.
    let onTap: ((TranscriptSpeaker) -> Void)?
    /// Sets a saved person's colour (profile id, palette slot 0 to 11).
    var onSetColour: ((UUID, Int) -> Void)? = nil

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(speakers) { speaker in
                HStack(spacing: 4) {
                    if let onTap {
                        Button { onTap(speaker) } label: {
                            Self.chip(speaker)
                                .phoneHitHeight(drawn: 26)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if let profileID = speaker.profileID, speaker.isLabelled, let onSetColour {
                                colourMenu(speaker, profileID: profileID, onSetColour: onSetColour)
                            }
                        }
                        .accessibilityLabel(Self.chipLabel(speaker))
                        .accessibilityHint(Self.chipHint(speaker))
                        .accessibilityIdentifier(AX.Transcript.speaker(speaker.ordinal))
                    } else {
                        Self.chip(speaker)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Self.chipLabel(speaker))
                            .accessibilityIdentifier(AX.Transcript.speaker(speaker.ordinal))
                            .staticTextOnMac()
                    }
                    if speaker.heardThroughMacAudio {
                        Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(DS.Colour.secondary)
                            .help(RecordingSourceCopy.heardThroughMacAudio)
                            .accessibilityLabel(RecordingSourceCopy.heardThroughMacAudio)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Speakers")
        .accessibilityIdentifier(AX.Transcript.speakers)
    }

    /// "Colour ▸ Cyan ✓, Orange, …": the person's colour, applied at once everywhere they appear.
    private func colourMenu(_ speaker: TranscriptSpeaker, profileID: UUID,
                            onSetColour: @escaping (UUID, Int) -> Void) -> some View {
        Picker(selection: Binding(get: { SpeakerSlots.wrapped(speaker.slot) }, set: { onSetColour(profileID, $0) })) {
            ForEach(Array(SpeakerPalette.allSlots), id: \.self) { slot in
                Text(SpeakerPalette.name(slot: slot)).tag(slot)
            }
        } label: {
            Label(CopyControl.title("Colour", mac: "Colour"), systemImage: "paintpalette")
        }
        .pickerStyle(.menu)
    }

    /// A speaker's chip. A discarded voice (Discard Voice…, `people.md`) is a plain grey pill, never the dashed "not
    /// named yet" look (`TranscriptChips.kind`).
    @ViewBuilder
    static func chip(_ s: TranscriptSpeaker) -> some View {
        if TranscriptChips.kind(s) == .discarded {
            TranscriptChipPill(chip: TranscriptChips.chip(s))
        } else {
            SpeakerChip(name: s.chipName, slot: s.slot, style: chipStyle(s), size: .compact)
        }
    }

    static func chipStyle(_ s: TranscriptSpeaker) -> SpeakerChip.Style {
        switch s.chipStyle {
        case .unnamed: .unnamed
        case .suggested: .suggested
        case .filled(let recognised): recognised ? .autoLabelled : .filled
        }
    }

    /// The chip name as shown ("Speaker 2", "Karan?", "Karan"); UI tests read it.
    static func chipLabel(_ s: TranscriptSpeaker) -> String {
        s.chipStyle == .suggested ? "\(s.chipName)?" : s.name
    }

    static func chipHint(_ s: TranscriptSpeaker) -> String {
        if TranscriptChips.kind(s) == .discarded { return "Discarded. Name this voice to keep it." }
        return switch s.chipStyle {
        case .unnamed: "Not named yet. Name this speaker."
        case .suggested: "Confirm or change who this is"
        case .filled(let recognised):
            s.profileID == nil ? "Change who this is"
                : (recognised ? "Recognised automatically. Opens voice profile." : "Opens voice profile")
        }
    }
}

/// `[💼 Work] [💡 Ideas]  + Add tag` (redesign §2.3.2 item 3; round 2: each chip leads with its emoji, no tag glyph). A chip filters the Library by its tag; its context menu
/// removes it from this recording or shows the recordings tagged with it. "Add tag" opens the tag picker.
struct TranscriptTagsLine: View {
    let tags: [Tag]
    let onAddTag: () -> Void
    let onShowTag: (UUID) -> Void
    let onRemoveTag: (UUID) -> Void
    /// Mac: "Add tag" opens the picker as a popover anchored to it (the iPhone uses a sheet from the screen).
    @Binding var addTagPopover: Bool
    let recordingID: UUID

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(Array(tags.enumerated()), id: \.element.id) { j, tag in
                let title = tag.title.isEmpty ? tag.displayEmoji : tag.title
                Button { onShowTag(tag.id) } label: {
                    TagChip(emoji: tag.displayEmoji, title: tag.title, size: .header)
                        .phoneHitHeight(drawn: chipHeight)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(CopyControl.title("Remove tag", mac: "Remove Tag"), systemImage: "minus.circle") {
                        onRemoveTag(tag.id)
                    }
                    Button(CopyControl.title("Show recordings tagged \(title)", mac: "Show Recordings Tagged \(title)"),
                           systemImage: "line.3.horizontal.decrease") { onShowTag(tag.id) }
                }
                .accessibilityLabel(TagCopy.chipLabel(title))
                .accessibilityHint("Shows recordings tagged \(title)")
                .accessibilityAction(named: "Remove tag") { onRemoveTag(tag.id) }
                .accessibilityIdentifier(AX.Transcript.tag(j))
            }
            Button(action: onAddTag) {
                Label("Add tag", systemImage: "plus")
                    .labelStyle(TightLabelStyle())
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 4)
                    .frame(minHeight: chipHeight)
                    .phoneHitHeight(drawn: chipHeight)
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .popover(isPresented: $addTagPopover, arrowEdge: .bottom) {
                TagPicker(mode: .apply(recordingID: recordingID))
            }
            #endif
            .accessibilityIdentifier(AX.Transcript.addTag)
        }
        .tint(DS.Colour.ink)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tags")
        .accessibilityIdentifier(AX.Transcript.tags)
    }

    private var chipHeight: CGFloat {
        #if os(macOS)
        20
        #else
        24
        #endif
    }
}

/// Icon then title 4 pt apart, centred on each other.
private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.caption2.weight(.semibold))
            configuration.title
        }
    }
}

extension View {
    /// iPhone: a 44 pt tall touch area around a control drawn `drawn` points tall, without moving the layout (as the
    /// Library row's tag chips have). Mac: the drawn shape.
    @ViewBuilder func phoneHitHeight(drawn: CGFloat) -> some View {
        #if os(iOS)
        let bleed = Swift.max(0, (DS.Space.hit - drawn) / 2)
        padding(.vertical, bleed).contentShape(Rectangle()).padding(.vertical, -bleed)
        #else
        contentShape(Rectangle())
        #endif
    }
}

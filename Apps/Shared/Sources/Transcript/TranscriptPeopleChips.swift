import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The new header's people chips (`transcript-redesign.md` "Header", new home only): one pill per speaker in order of
/// first speaking, each with its menu (`TranscriptChips.menu`); a suggestion is a plain button that opens the Name
/// sheet. The rules are `TranscriptChips` (kit); this view only draws them and hands the chosen action back.
///
/// Equatable on its chips only (`.equatable()` at the call site): the header's body runs again on focus changes and
/// playback, and rebuilding the chips under an open menu closed it before an item could be chosen (G4, the Mac).
struct TranscriptPeopleChips: View, Equatable {
    let chips: [TranscriptChip]
    /// The Mac inspector's Info tab (glass build of 2026-12-19): each person's talk time by speaker, from
    /// `TranscriptInfo.people`. Set, the chips are drawn one to a row, the one who talked most first, each over its
    /// talk-time bar with "18:20 · 44%" at the right; the chips, their menus and their ids are the same.
    var talk: [TranscriptInfo.Person]? = nil
    let onAction: (TranscriptChip, TranscriptChip.Action) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.chips == rhs.chips && lhs.talk == rhs.talk }

    var body: some View {
        lines
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Speakers")
            .accessibilityIdentifier(AX.Transcript.speakers)
    }

    /// Mac: one plain row while the chips fit in it (the common case; it looks the same as the flow's single line), the
    /// flow only when they wrap. A chip's menu inside the custom `FlowLayout` never opened on a click in the Mac UI
    /// tests (G4), while the same menu style opens everywhere else; the row keeps the menu out of the custom layout
    /// whenever it can (T5, a blind fix: not yet shown to be the cause). iPhone: the flow, as before.
    @ViewBuilder private var lines: some View {
        if let talk {
            talkRows(talk)
        } else {
            flowingLines
        }
    }

    /// One row per person in talk-time order: the chip (its index, and so its id, is its place in `chips`), the note
    /// ("You", "Recognised"), the talk time, and the bar under them. A chip with no talk-time entry (a discarded
    /// voice) comes last, without a bar.
    private func talkRows(_ talk: [TranscriptInfo.Person]) -> some View {
        let indexed = Array(chips.enumerated())
        let listed: [TalkRow] = talk.compactMap { person in
            guard let entry = indexed.first(where: { $0.element.key == person.key }) else { return nil }
            return TalkRow(index: entry.offset, chip: entry.element, person: person)
        }
        let listedKeys = Set(talk.map(\.key))
        let rest = indexed.filter { !listedKeys.contains($0.element.key) }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(listed) { row in
                let person = row.person
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        chipView(row.chip, index: row.index)
                        if let note = person.note {
                            Text(note)
                                .font(DS.Typo.meta)
                                .foregroundStyle(DS.Colour.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(person.talkText)
                            .font(DS.Typo.meta.monospacedDigit())
                            .foregroundStyle(DS.Colour.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel("\(TranscriptInfo.talkTimeHeading): \(person.talkText)")
                            .accessibilityIdentifier(AX.Inspector.talkTime(row.index))
                    }
                    TalkTimeBar(fraction: person.share, slot: person.slot)
                        .accessibilityHidden(true)
                }
            }
            ForEach(rest, id: \.element.id) { entry in
                chipView(entry.element, index: entry.offset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct TalkRow: Identifiable {
        let index: Int
        let chip: TranscriptChip
        let person: TranscriptInfo.Person
        var id: TranscriptChip.ID { chip.id }
    }

    @ViewBuilder private var flowingLines: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 6) { chipViews }
            FlowLayout(spacing: 6, lineSpacing: 6) { chipViews }
        }
        #else
        FlowLayout(spacing: 6, lineSpacing: 6) { chipViews }
        #endif
    }

    private var chipViews: some View {
        ForEach(Array(chips.enumerated()), id: \.element.id) { i, chip in
            chipView(chip, index: i)
        }
    }

    @ViewBuilder
    private func chipView(_ chip: TranscriptChip, index i: Int) -> some View {
        if let tap = chip.tapAction {
            Button { onAction(chip, tap) } label: {
                TranscriptChipPill(chip: chip).phoneHitHeight(drawn: TranscriptChipPill.height)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chip.accessibilityLabel)
            .accessibilityValue(chip.accessibilityValue)
            .accessibilityHint("Confirm or change who this is")
            .accessibilityIdentifier(AX.Transcript.chip(i))
        } else {
            Menu {
                ForEach(chip.menu) { item in
                    Button(role: item.isDestructive ? .destructive : nil) {
                        onAction(chip, item.action)
                    } label: {
                        Label(CopyControl.title(item.title, mac: item.macTitle), systemImage: Self.symbol(item.action))
                    }
                    .accessibilityIdentifier(AX.Transcript.chipMenu(i, item.slug))
                }
            } label: {
                TranscriptChipPill(chip: chip).phoneHitHeight(drawn: TranscriptChipPill.height)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(chip.accessibilityLabel)
            .accessibilityValue(chip.accessibilityValue)
            .accessibilityIdentifier(AX.Transcript.chip(i))
        }
    }

    static func symbol(_ action: TranscriptChip.Action) -> String {
        switch action {
        case .name: "person.crop.circle.badge.plus"
        case .rename: "pencil"
        case .notThisPerson: "person.crop.circle.badge.xmark"
        case .playTurns: "play"
        case .open: "person.crop.circle"
        case .discard: "xmark.bin"
        }
    }
}

/// One speaker pill (`transcript-redesign.md` "Header"): a person filled in their tint with their colour's dark shade
/// (auto-labelled adds a small checkmark), an unnamed voice and a suggestion dashed in the slot colour, a discarded
/// voice plain grey (never the dashed "needs a name" look). 30 high (Mac 26), fully round, 14 pt semibold.
struct TranscriptChipPill: View {
    let chip: TranscriptChip

    static var height: CGFloat {
        #if os(macOS)
        26
        #else
        30
        #endif
    }

    private var palette: SpeakerColour { SpeakerPalette.colour(slot: chip.slot) }

    var body: some View {
        HStack(spacing: 5) {
            if chip.kind != .discarded {
                SpeakerDot(slot: chip.slot, diameter: 7)
            }
            Text(chip.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(textColour)
            if chip.kind == .autoLabelled {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DS.Colour.secondary)
            }
            if chip.heardThroughMacAudio {
                Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
            }
        }
        // One element: the chip's control carries the words (its label says "recognised automatically"). On the Mac a
        // `Menu` label with several accessible children became one AXMenuButton per child (the name and the checkmark,
        // both `transcript.chip.<i>`), and the menu that opened on a click never reached XCUITest (G5).
        .accessibilityElement(children: .ignore)
        .scaledFont(size: 14, weight: .semibold, relativeTo: .subheadline)
        .padding(.leading, chip.kind == .discarded ? 12 : 10)
        .padding(.trailing, 12)
        .frame(minHeight: Self.height)
        .background { capsule }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Capsule(style: .continuous))
    }

    private var textColour: Color {
        switch chip.kind {
        case .named, .autoLabelled, .suggested: palette.text
        case .unnamed, .discarded: DS.Colour.secondary
        }
    }

    @ViewBuilder private var capsule: some View {
        let dash = StrokeStyle(lineWidth: 1, dash: [3, 2])
        switch chip.kind {
        case .named, .autoLabelled: Capsule(style: .continuous).fill(palette.fill)
        case .suggested: Capsule(style: .continuous).strokeBorder(palette.dot, style: dash)
        case .unnamed: Capsule(style: .continuous).strokeBorder(palette.dot.opacity(0.6), style: dash)
        case .discarded: Capsule(style: .continuous).fill(DS.Colour.neutralFill)
        }
    }
}

/// "Playing Karan’s turns ×": shown above the player while only one speaker's turns play (Play Karan's turns). The ×
/// stops filtering; playback goes on.
struct TranscriptPlayFilterBar: View {
    let name: String
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.caption.weight(.semibold))
                .foregroundStyle(DS.Colour.accentText)
            Text(TranscriptSpeakerPlayback.playingLine(name))
                .font(DS.Typo.callout14)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 24, height: 24)
                    .phoneHitHeight(drawn: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play every speaker")
            .accessibilityIdentifier(AX.Transcript.playFilterClear)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TranscriptSpeakerPlayback.playingLine(name))
        .accessibilityValue(name)
        .accessibilityIdentifier(AX.Transcript.playFilter)
    }
}

import OSLog
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The Mac's naming popover (glass build of 2026-12-19, board M-Naming-Popover; `naming-coach.md`): a quick way to name
// one speaker from their chip, without the sheet. A clip, a name field and the people the name could be: saved people
// first, then contacts where Transcribe may read them, then a new person. Return names the highlighted line, the arrow
// keys move it, Tab goes to the next speaker that needs a name, and "More…" opens the Name sheet for everything else
// (Remember this voice, the scope control, Discard Voice). What Save writes is `NameSpeakerModel`'s, as in the sheet.
// The popover keeps the system's own material.

/// The people a typed name could be, for the popover's list and the iPhone sheet's pills under the field.
@MainActor
enum NamingSuggestions {
    /// The saved people matching `typed`, in the order given (the sheet's order): a word of the name starts with what
    /// was typed, case and accents aside. With nothing typed, the first `limit` of them.
    static func people(_ options: [NameSpeakerModel.ProfileOption], typed: String,
                       limit: Int) -> [NameSpeakerModel.ProfileOption] {
        let query = fold(typed)
        guard !query.isEmpty else { return Array(options.prefix(limit)) }
        return Array(options.filter { matches($0.name, query: query) }.prefix(limit))
    }

    /// The contacts matching `typed` that are not a saved person already, only where Transcribe may read Contacts now
    /// (full or limited access; it never asks from here) and at least two characters were typed.
    static func contacts(typed: String, book: ContactBook?, limit: Int) -> [ContactCard] {
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let book, query.count >= 2 else { return [] }
        guard book.authorization == .full || book.authorization == .limited else { return [] }
        var out: [ContactCard] = []
        for card in book.contacts(matching: query) {
            guard !card.fullName.isEmpty, book.profileID(forContact: card.identifier) == nil else { continue }
            out.append(card)
            if out.count >= limit { break }
        }
        return out
    }

    static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// `query` is already folded.
    static func matches(_ name: String, query: String) -> Bool {
        let folded = fold(name)
        if folded.hasPrefix(query) { return true }
        return folded.split(separator: " ").contains { $0.hasPrefix(query) }
    }
}

extension View {
    /// Mac: a popover on this view for naming `context`'s speaker (set the binding to show it; it clears itself after
    /// a save, and moves to the next speaker on Tab). iPhone: returns the view unchanged; the sheet names there.
    func namingPopover(_ context: Binding<NameSpeakerContext?>) -> some View {
        #if os(macOS)
        return popover(item: context, arrowEdge: .bottom) { item in
            NamingPopoverContent(context: item, presented: context).id(item.id)
        }
        #else
        return self
        #endif
    }
}

#if os(macOS)
private let popoverLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "naming")

/// Builds the model once, as the Name sheet's host does, and reads what the clip needs.
private struct NamingPopoverContent: View {
    let context: NameSpeakerContext
    @Binding var presented: NameSpeakerContext?
    @Environment(AppEnvironment.self) private var env
    @State private var model: NameSpeakerModel?
    @State private var savedPeople: [NameSpeakerModel.ProfileOption] = []
    /// The next speaker that still needs a name, for Tab; nil when this is the last.
    @State private var next: NameSpeakerContext?

    var body: some View {
        Group {
            if let model {
                NamingPopoverForm(model: model, context: context, savedPeople: savedPeople, next: next,
                                  audioURL: hasLocalAudio ? audioURL : nil, presented: $presented)
            } else {
                Color.clear.frame(height: 80)
            }
        }
        .frame(width: 328)
        .onAppear { if model == nil { makeModel() } }
        .onDisappear {
            if env.player.playingClipID != nil { env.player.pause() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.NamingPopover.popover)
    }

    private var recording: Recording? { NameSpeakerLookup.recording(context.recordingID, env: env) }

    private var audioURL: URL? { recording.map { env.paths.audioURL(fileName: $0.audioFileName) } }

    private var hasLocalAudio: Bool {
        _ = env.sync?.audio?.revision
        return recording.map(env.store.hasLocalAudio) ?? false
    }

    private func makeModel() {
        guard let recording else { return }
        let profiles = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        let mode: NameSpeakerModel.Mode
        switch context.mode {
        case .name: mode = .name
        case .correct(let turnID): mode = .correct(turnID: turnID)
        }
        let built = NameSpeakerModel(recording: recording, key: context.key, mode: mode, profiles: profiles,
                                     syncOn: env.copy.syncOn)
        savedPeople = built.savedVoicesInSheetOrder(lastHeard: NameSpeakerModel.lastHeard(profiles))
        let stillNeeding = Set(recording.speakersNeedingName.map(\.key))
        var remaining = context.followUps.filter { stillNeeding.contains($0) && $0 != context.key }
        if !remaining.isEmpty {
            let key = remaining.removeFirst()
            next = NameSpeakerContext(recordingID: context.recordingID, key: key, mode: .name, followUps: remaining)
        }
        model = built
    }
}

/// One line of the popover's list.
private enum NamingPopoverRow: Identifiable, Equatable {
    case person(NameSpeakerModel.ProfileOption)
    case contact(ContactCard)
    case newPerson(String)

    var id: String {
        switch self {
        case .person(let profile): "person-\(profile.id.uuidString)"
        case .contact(let card): "contact-\(card.identifier)"
        case .newPerson: "new"
        }
    }
}

private struct NamingPopoverForm: View {
    @Bindable var model: NameSpeakerModel
    let context: NameSpeakerContext
    let savedPeople: [NameSpeakerModel.ProfileOption]
    let next: NameSpeakerContext?
    let audioURL: URL?
    @Binding var presented: NameSpeakerContext?
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.showNamingPayoff) private var showNamingPayoff
    @FocusState private var fieldFocused: Bool
    /// The line the arrow keys chose; nil until they are used (`defaultIndex` then decides what Return names).
    @State private var chosen: Int?
    @State private var error: String?

    var body: some View {
        let rows = self.rows
        let highlighted = highlightedIndex(rows)
        VStack(alignment: .leading, spacing: 10) {
            header
            if let clip = model.clips.first {
                NameClipRow(quote: clip.quote, duration: clip.range.duration,
                            isPlaying: env.player.playingClipID == clip.id, canPlay: audioURL != nil) {
                    toggle(clip)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.neutralFill)
                }
                .accessibilityIdentifier(AX.NamingPopover.clip)
            }
            field(rows: rows)
            if !rows.isEmpty {
                list(rows, highlighted: highlighted)
            }
            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.NamingPopover.error)
            }
            Divider()
            footer
        }
        .padding(14)
        .task {
            // Once the popover has settled.
            try? await Task.sleep(for: .milliseconds(150))
            fieldFocused = true
        }
        .onChange(of: model.name) { chosen = nil }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            SpeakerChip(name: model.subject.displayName, slot: model.subject.slot, style: subjectStyle, size: .compact)
            Text(subtitle)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .accessibilityIdentifier(AX.NamingPopover.subtitle)
            Spacer(minLength: 0)
        }
    }

    private var subjectStyle: SpeakerChip.Style {
        switch model.subject.label {
        case .named, .autoLabelled: .filled
        case .unnamed, .suggested: .unnamed
        }
    }

    /// "spoke for 5:02 · 14 turns"
    private var subtitle: String {
        let turns = model.labelledTurnCount
        return "spoke for \(model.spokeFor) · \(turns) \(turns == 1 ? "turn" : "turns")"
    }

    private func field(rows: [NamingPopoverRow]) -> some View {
        // The dot sits in the list rows' own icon column (8 in, 14 wide), so it is over their dots and the typed name
        // starts where their names do (board M-Naming-Popover).
        HStack(spacing: 8) {
            SpeakerDot(slot: model.fieldSlot)
                .frame(width: Self.iconColumn)
            TextField("Name", text: $model.name)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(DS.Colour.ink)
                .autocorrectionDisabled()
                .textContentType(.name)
                .focused($fieldFocused)
                .onSubmit { submit(rows) }
                .onKeyPress(.downArrow) {
                    guard !rows.isEmpty else { return .ignored }
                    let current = highlightedIndex(rows) ?? -1
                    chosen = Swift.min(current + 1, rows.count - 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !rows.isEmpty, let current = highlightedIndex(rows) else { return .ignored }
                    chosen = Swift.max(current - 1, 0)
                    return .handled
                }
                .onKeyPress(.tab) {
                    guard next != nil else { return .ignored }
                    goNext()
                    return .handled
                }
                .accessibilityLabel("Name")
                .accessibilityIdentifier(AX.NamingPopover.nameField)
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(minHeight: 32)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.Colour.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(fieldFocused ? DS.Colour.accent : DS.Colour.sharedOutline,
                              lineWidth: fieldFocused ? 1.5 : 1)
        }
    }

    private func list(_ rows: [NamingPopoverRow], highlighted: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if let caption = caption(before: index, in: rows) {
                    Text(caption)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DS.Colour.secondary)
                        .padding(.horizontal, 6)
                        .padding(.top, index == 0 ? 0 : 4)
                        .accessibilityAddTraits(.isHeader)
                }
                rowButton(row, index: index, isHighlighted: highlighted == index)
            }
        }
    }

    /// "Saved people" over the first saved person, "Contacts" over the first contact.
    private func caption(before index: Int, in rows: [NamingPopoverRow]) -> String? {
        switch rows[index] {
        case .person:
            return index == 0 ? "Saved people" : nil
        case .contact:
            if index > 0, case .contact = rows[index - 1] { return nil }
            return "Contacts"
        case .newPerson:
            return nil
        }
    }

    private func rowButton(_ row: NamingPopoverRow, index: Int, isHighlighted: Bool) -> some View {
        Button { activate(row) } label: {
            HStack(spacing: 8) {
                rowIcon(row, isHighlighted: isHighlighted)
                    .frame(width: Self.iconColumn)
                Text(rowTitle(row))
                    .font(.system(size: 13, weight: isHighlighted ? .semibold : .regular))
                    .foregroundStyle(isHighlighted ? DS.Colour.onAccent : DS.Colour.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isHighlighted {
                    Image(systemName: "return")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Colour.onAccent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHighlighted ? DS.Colour.accent : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rowTitle(row))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityIdentifier(rowID(row, index: index))
    }

    @ViewBuilder
    private func rowIcon(_ row: NamingPopoverRow, isHighlighted: Bool) -> some View {
        switch row {
        case .person(let profile):
            Circle()
                .fill(isHighlighted ? DS.Colour.onAccent : SpeakerPalette.colour(slot: profile.slot).dot)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        case .contact:
            Image(systemName: "person")
                .font(.system(size: 11))
                .foregroundStyle(isHighlighted ? DS.Colour.onAccent : DS.Colour.secondary)
                .accessibilityHidden(true)
        case .newPerson:
            Image(systemName: "plus")
                .font(.system(size: 11))
                .foregroundStyle(isHighlighted ? DS.Colour.onAccent : DS.Colour.secondary)
                .accessibilityHidden(true)
        }
    }

    /// The column a row's dot or symbol, and the field's dot, are centred in.
    private static let iconColumn: CGFloat = 14

    private func rowTitle(_ row: NamingPopoverRow) -> String {
        switch row {
        case .person(let profile): profile.isMe ? "\(profile.name) (You)" : profile.name
        case .contact(let card): card.fullName
        case .newPerson(let name): "New person \u{201C}\(name)\u{201D}"
        }
    }

    private func rowID(_ row: NamingPopoverRow, index: Int) -> String {
        switch row {
        case .person(let profile): AX.NamingPopover.suggestion(profile.slug)
        case .contact: AX.NamingPopover.suggestion("contact-\(index)")
        case .newPerson: AX.NamingPopover.suggestion("new")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.rememberEffective {
                // The tick 5 pt from its word, as the key is from "Next" (a `Label`'s own gap is about twice that).
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("Remembered")
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
                .foregroundStyle(DS.Colour.secondary)
                .help("Transcribe recognises this voice in new recordings")
            }
            Spacer(minLength: 0)
            if next != nil {
                Button { goNext() } label: {
                    HStack(spacing: 5) {
                        KeyCap("⇥")
                        Text("Next")
                            .font(.system(size: 12))
                            .foregroundStyle(DS.Colour.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next speaker")
                .accessibilityIdentifier(AX.NamingPopover.nextButton)
            }
            Button("More…") { more() }
                .buttonStyle(PillButtonStyle())
                .accessibilityIdentifier(AX.NamingPopover.moreButton)
        }
    }

    // MARK: Rows

    /// Saved people that match (with nothing typed, the first few), then matching contacts, then the typed name as a
    /// new person unless it is a saved person's name already.
    private var rows: [NamingPopoverRow] {
        let typed = model.trimmedName
        let people = NamingSuggestions.people(savedPeople, typed: typed, limit: 5)
        let cards = NamingSuggestions.contacts(typed: typed, book: env.contacts, limit: 3)
        var out = people.map { NamingPopoverRow.person($0) } + cards.map { NamingPopoverRow.contact($0) }
        if model.isNameValid, !savedPeople.contains(where: { VoiceProfile.nameMatches($0.name, typed) }) {
            out.append(.newPerson(typed))
        }
        return out
    }

    /// What Return names before the arrow keys are used: with a name typed, the first saved person that matches,
    /// else the new person. A contact is only ever chosen on purpose, and with nothing typed nothing is.
    private func defaultIndex(_ rows: [NamingPopoverRow]) -> Int? {
        guard !model.trimmedName.isEmpty else { return nil }
        if case .person? = rows.first { return 0 }
        return rows.firstIndex { row in
            if case .newPerson = row { return true }
            return false
        }
    }

    private func highlightedIndex(_ rows: [NamingPopoverRow]) -> Int? {
        if let chosen, rows.indices.contains(chosen) { return chosen }
        return defaultIndex(rows)
    }

    // MARK: Actions

    private func submit(_ rows: [NamingPopoverRow]) {
        guard let index = highlightedIndex(rows), rows.indices.contains(index) else { return }
        activate(rows[index])
    }

    private func activate(_ row: NamingPopoverRow) {
        switch row {
        case .person(let profile):
            model.select(.profile(profile.id))
            save(linking: nil)
        case .contact(let card):
            let profiles = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
            let voices = profiles.filter { !GoneModels.isGone($0) }
                .map { ContactNaming.Voice(id: $0.id, name: $0.name, contactIdentifier: $0.contactIdentifier) }
            let name = ContactNaming.fieldName(for: card, voices: voices)
            guard !name.isEmpty else { return }
            model.name = name
            save(linking: (identifier: card.identifier, name: name))
        case .newPerson:
            save(linking: nil)
        }
    }

    private func save(linking picked: (identifier: String, name: String)?) {
        guard model.canSave else { return }
        do {
            let turns = model.labelledTurnCount
            let savedName = model.payoffName
            let result = try model.save(using: env.store)
            if let picked,
               let voice = ContactNaming.voiceToLink(savedProfileID: result?.profileID, fieldName: model.name,
                                                     pickedName: picked.name) {
                // The naming went through; a link that fails only leaves the person without their contact.
                try? env.contacts?.link(picked.identifier, toProfile: voice)
            }
            if env.player.playingClipID != nil { env.player.pause() }
            if result != nil {
                env.settings.namingCoachDone = true
                showNamingPayoff?(NamingPayoff.saved(name: savedName, turns: turns, result: result))
            }
            error = nil
            presented = nil
        } catch {
            popoverLog.error("Save failed: \(String(describing: error), privacy: .public)")
            self.error = NameSpeakerModel.message(for: error)
        }
    }

    private func toggle(_ clip: NameSpeakerModel.Clip) {
        guard let audioURL else { return }
        if env.player.playingClipID == clip.id {
            env.player.pause()
        } else {
            env.player.playClip(url: audioURL, range: clip.range, id: clip.id)
        }
    }

    /// Tab: the next speaker that still needs a name, without saving this one (as the sheet's Not now moves on).
    private func goNext() {
        guard let next else { return }
        if env.player.playingClipID != nil { env.player.pause() }
        presented = next
    }

    /// "More…": the Name sheet for this speaker, once the popover has gone.
    private func more() {
        let context = self.context
        let router = self.router
        presented = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            router.nameSpeaker(context)
        }
    }
}
#endif

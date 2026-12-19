import OSLog
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

private let namingLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "naming")

/// "Who is this?" (name a whole speaker) and "Who said this?" (correct a turn or speaker), as the redesign of
/// 2026-12-16 draws it (board T-iPhone-Name; `people.md` "Name a speaker"). Presented by RootView and MacRootView as a
/// sheet with the default glass background; the same sheet serves the Library's root and the new home. Logic lives in
/// `NameSpeakerModel` (and `NameSpeakerModel+Redesign.swift`).
///
/// Presenters key it by its context (`.id(ctx.id)`): the model is built once, so when a follow-up replaces the context
/// in place (the Mac keeps the sheet and its state) it must start again for the next speaker.
///
/// Glass build of 2026-12-19 (`naming-coach.md`; boards P-Name, P-Name-More, M-NameSheet): on the iPhone the sheet is
/// the clips, the name with suggestion pills, Save, then Not now and "More options", which holds the saved people,
/// From Contacts…, Remember this voice, the scope control and Discard Voice. It is closed at first unless its state
/// matters (a suggestion being asked about, "Who said this?", a voice heard on both streams). On the Mac everything is
/// always shown. A save that names someone shows the payoff toast (`showNamingPayoff`) and ends the naming prompt.
///
/// Discard Voice (a whole voice with no name) discards, then moves on like Not now: the walk's next speaker, else the
/// sheet closes. The Undo toast is the caller's: `onDiscard` when given, else `showDiscardUndo` from a
/// `discardUndoHost()` above the presenter (`DiscardUndoToast.swift`).
struct NameSpeakerSheet: View {
    let context: NameSpeakerContext
    private let onDiscard: ((DiscardUndo) -> Void)?
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showDiscardUndo) private var showDiscardUndo
    /// The short sheet while "More options" is closed, the taller one once it opens (the user can still drag).
    @State private var detent: PresentationDetent = .custom(NameSheetCompactDetent.self)

    init(context: NameSpeakerContext, onDiscard: ((DiscardUndo) -> Void)? = nil) {
        self.context = context
        self.onDiscard = onDiscard
    }

    var body: some View {
        NameSpeakerHost(context: context, showsClose: true, onClose: { dismiss() }, onDone: { advance() },
                        onDiscarded: { undo in
                            report(undo)
                            advance()
                        },
                        onMoreChanged: { open in
                            let wanted: PresentationDetent = open ? .custom(NameSheetDetent.self)
                                                                  : .custom(NameSheetCompactDetent.self)
                            // Never pull a sheet the user dragged to full height back down.
                            if detent != .large, detent != wanted { detent = wanted }
                        })
            .presentationDetents([.custom(NameSheetCompactDetent.self), .custom(NameSheetDetent.self), .large],
                                 selection: $detent)
            .presentationDragIndicator(.visible)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.NameSpeaker.sheet)
    }

    private func report(_ undo: DiscardUndo) {
        if let onDiscard { onDiscard(undo) } else { showDiscardUndo?(undo) }
    }

    /// Next follow-up that still needs a name, else dismiss.
    private func advance() {
        let recording = NameSpeakerLookup.recording(context.recordingID, env: env)
        let stillNeeding = Set(recording?.speakersNeedingName.map(\.key) ?? [])
        var remaining = context.followUps.filter { stillNeeding.contains($0) }
        guard !remaining.isEmpty else { dismiss(); return }
        let next = remaining.removeFirst()
        router.sheet = .nameSpeaker(NameSpeakerContext(recordingID: context.recordingID, key: next, mode: .name,
                                                       followUps: remaining))
    }
}

/// The Name sheet's content in place, without Close or the walk: the Mac People pane's unnamed voice (`people.md`
/// "Mac People"; tranche 2.13). Save, Not now and Discard Voice call `onFinish`; a discard also reports its Undo
/// (`onDiscard`, else `showDiscardUndo`). Key it by the voice (`.id(context.id)`) when the selection changes.
struct NameSpeakerInline: View {
    let context: NameSpeakerContext
    let onFinish: () -> Void
    private let onDiscard: ((DiscardUndo) -> Void)?
    @Environment(\.showDiscardUndo) private var showDiscardUndo

    init(context: NameSpeakerContext, onFinish: @escaping () -> Void, onDiscard: ((DiscardUndo) -> Void)? = nil) {
        self.context = context
        self.onFinish = onFinish
        self.onDiscard = onDiscard
    }

    var body: some View {
        NameSpeakerHost(context: context, showsClose: false, onClose: onFinish, onDone: onFinish,
                        onDiscarded: { undo in
                            if let onDiscard { onDiscard(undo) } else { showDiscardUndo?(undo) }
                            onFinish()
                        },
                        onMoreChanged: { _ in })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.NameSpeaker.sheet)
    }
}

@MainActor
enum NameSpeakerLookup {
    static func recording(_ id: UUID, env: AppEnvironment) -> Recording? {
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? env.container.mainContext.fetch(descriptor).first
    }
}

/// Builds the model once and reads what changes while the sheet is open (local audio, whether the voice can still be
/// discarded).
private struct NameSpeakerHost: View {
    let context: NameSpeakerContext
    let showsClose: Bool
    let onClose: () -> Void
    let onDone: () -> Void
    let onDiscarded: (DiscardUndo) -> Void
    /// "More options" opened or closed (also once at the start, when it begins open): the sheet sizes itself to it.
    let onMoreChanged: (Bool) -> Void
    @Environment(AppEnvironment.self) private var env
    @State private var model: NameSpeakerModel?
    @State private var savedVoices: [NameSpeakerModel.ProfileOption] = []

    var body: some View {
        Group {
            if let model {
                NameSpeakerForm(model: model, savedVoices: savedVoices, audioURL: hasLocalAudio ? audioURL : nil,
                                audioLine: hasLocalAudio ? nil : audioLine, offersDiscard: offersDiscard(model),
                                showsClose: showsClose, onClose: onClose, onSaved: onDone, onNotNow: onDone,
                                onDiscarded: onDiscarded, onMoreChanged: onMoreChanged)
            } else {
                Color.clear
            }
        }
        .onAppear { if model == nil { makeModel() } }
        .onDisappear {
            if env.player.playingClipID != nil { env.player.pause() }
        }
    }

    private var recording: Recording? { NameSpeakerLookup.recording(context.recordingID, env: env) }

    private var audioURL: URL? { recording.map { env.paths.audioURL(fileName: $0.audioFileName) } }

    /// Without local audio (not in iCloud, not downloaded yet, or not syncing here) the listen clips are quotes (§8.5).
    /// Reads audio sync's `revision`, so the clips become playable when a download lands while the sheet is open.
    private var hasLocalAudio: Bool {
        _ = env.sync?.audio?.revision
        return recording.map(env.store.hasLocalAudio) ?? false
    }

    /// Why the clips can't play here ("Audio is in iCloud. It plays once it's downloaded.").
    private var audioLine: String? {
        guard let recording else { return nil }
        return NameSpeakerCopy.audioLine(env.audioState(recording), copy: env.copy)
    }

    private func offersDiscard(_ model: NameSpeakerModel) -> Bool {
        guard let speaker = recording?.speaker(context.key) else { return false }
        return model.offersDiscard(hasName: speaker.hasName, isDiscarded: speaker.isDiscarded)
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
        savedVoices = built.savedVoicesInSheetOrder(lastHeard: NameSpeakerModel.lastHeard(profiles))
        model = built
    }
}

/// Sizes from the board (iPhone) and the Mac's denser equivalents.
private enum NameSheetMetrics {
    #if os(macOS)
    static let titleSize: CGFloat = 20
    static let closeDisc: CGFloat = 24
    static let closeGlyph: CGFloat = 11
    static let playDisc: CGFloat = 26
    static let playGlyph: CGFloat = 9
    static let fieldHeight: CGFloat = 34
    static let fieldRadius: CGFloat = 10
    static let fieldText: CGFloat = 14
    static let chipHeight: CGFloat = 28
    static let chipText: CGFloat = 13
    static let primaryHeight: CGFloat = 32
    static let linkHeight: CGFloat = 28
    static let bodyText: CGFloat = 13
    /// The Mac's headings, labels and notes start on the cards' own edge (M-NameSheet).
    static let labelInset: CGFloat = 0
    #else
    static let titleSize: CGFloat = 24
    static let closeDisc: CGFloat = 32
    static let closeGlyph: CGFloat = 13
    static let playDisc: CGFloat = 36
    static let playGlyph: CGFloat = 12
    static let fieldHeight: CGFloat = 52
    static let fieldRadius: CGFloat = 16
    static let fieldText: CGFloat = 17
    static let chipHeight: CGFloat = 40
    static let chipText: CGFloat = 15
    static let primaryHeight: CGFloat = 52
    static let linkHeight: CGFloat = 44
    static let bodyText: CGFloat = 15
    /// The iPhone's headings, labels and notes sit a little inside the cards' rounded edge (P-Name).
    static let labelInset: CGFloat = 4
    #endif
    /// The chips' touch height (44 on the iPhone, where the drawing is 40; the Mac's pointer needs no more).
    static var chipHit: CGFloat { max(chipHeight, DS.Space.hit) }
}

/// The sheet's content, bound to the model.
private struct NameSpeakerForm: View {
    @Bindable var model: NameSpeakerModel
    let savedVoices: [NameSpeakerModel.ProfileOption]
    let audioURL: URL?
    let audioLine: String?
    let offersDiscard: Bool
    let showsClose: Bool
    let onClose: () -> Void
    let onSaved: () -> Void
    let onNotNow: () -> Void
    let onDiscarded: (DiscardUndo) -> Void
    let onMoreChanged: (Bool) -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(\.showNamingPayoff) private var showNamingPayoff
    @FocusState private var nameFocused: Bool
    /// "More options" (iPhone): nil until the user opens or closes it; `moreDefault` decides before that.
    @State private var moreChoice: Bool?
    @State private var error: String?
    @State private var discardError: String?
    /// Release 2 (iPhone): "From Contacts…" (`contact-sharing.md`). The contact picked, and the name it put in the field;
    /// Save links the contact to the voice it names while the field still holds that name.
    @State private var contactRequest: ContactPickRequest?
    @State private var pickedContact: (identifier: String, name: String)?
    /// From Contacts… was pressed: the field's delayed first focus (`.task` below) must not fire any more. It fired
    /// while the contact list was up over the sheet, raising the keyboard over the list and taking the focus behind it
    /// (G4: a pick from the list over an empty Name sheet left the list up and the voice unnamed).
    @State private var leftTheField = false

    private typealias M = NameSheetMetrics

    /// Whether "More options" starts open. The Mac always shows everything. The iPhone opens it when what it holds
    /// matters before Save: a suggestion being asked about (its saved person is the answer), "Who said this?" (the
    /// other speakers and the scope control are the point) and a voice heard on both streams (its note is there).
    private var moreDefault: Bool {
        #if os(macOS)
        return true
        #else
        return model.subject.label == .suggested || model.mode != .name || model.notLearnedNote != nil
        #endif
    }

    private var moreOpen: Bool { moreChoice ?? moreDefault }

    var body: some View {
        platformBody
            .task {
                // Focus once the sheet has settled, and only when the field is empty: a suggested voice comes
                // prefilled, and a keyboard would cover the saved people it is shown beside.
                try? await Task.sleep(for: .milliseconds(350))
                if model.name.isEmpty, !leftTheField, contactRequest == nil { nameFocused = true }
            }
            .onAppear { if moreOpen { onMoreChanged(true) } }
            // On the form, not the name field's row: the list is presented by a view that stays put while the field's
            // row animates its focus ring.
            .contactPicker($contactRequest) { card in contactPicked(card) }
    }

    /// The Mac keeps its buttons in a bar under the form (M-NameSheet); the iPhone's are in the form, under the name
    /// (P-Name).
    @ViewBuilder private var platformBody: some View {
        #if os(macOS)
        formScroll.safeAreaBar(edge: .bottom) { buttons }
        #else
        formScroll
        #endif
    }

    private var formScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header.padding(.horizontal, M.labelInset)
                if let prompt = model.askPrompt {
                    // The suggested voice was learned on another device (§7): say why this is only a question.
                    Text(prompt)
                        .scaledFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, M.labelInset)
                        .accessibilityIdentifier(AX.NameSpeaker.askPrompt)
                }
                if !model.clips.isEmpty {
                    listen
                }
                nameSection
                #if os(macOS)
                moreContent
                #else
                if !moreOpen {
                    inlineSuggestions
                }
                saveButton.padding(.top, 6)
                moreRow
                if moreOpen {
                    moreContent
                    discardSection
                }
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }

    /// What "More options" holds on the iPhone, and what the Mac always shows under the name: the saved people (and,
    /// in "Who said this?", the other speakers here), From Contacts… (iPhone; the Mac's is beside the field), the scope
    /// control, Remember this voice and the note for a voice heard on both streams.
    @ViewBuilder private var moreContent: some View {
        savedVoicesSection
        #if !os(macOS)
        if env.contacts != nil {
            fromContactsPill
        }
        #endif
        if model.showsScope {
            scope.padding(.top, 6)
        }
        if model.showsRemember {
            rememberCard.padding(.top, 4)
        }
        if let note = model.notLearnedNote {
            // Heard on both the microphone and Mac audio: named, but not learned from this recording.
            Label {
                Text(note).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
            }
            .scaledFont(size: 14, relativeTo: .subheadline)
            .foregroundStyle(DS.Colour.secondary)
            .padding(.top, 4)
            .padding(.horizontal, M.labelInset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(note)
            .accessibilityValue(note)
            .accessibilityIdentifier(AX.NameSpeaker.notLearned)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.subtitle)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colour.secondary)
                    // UI tests read the label: keep it identical to the visible "Speaker 2 · spoke for 0:13".
                    .accessibilityLabel(model.subtitle)
                    .accessibilityIdentifier(AX.NameSpeaker.subtitle)
                Text(model.title)
                    .scaledFont(size: M.titleSize, weight: .bold, relativeTo: .title2)
                    .tracking(-0.3)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.NameSpeaker.title)
            }
            Spacer(minLength: 0)
            if showsClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: M.closeGlyph, weight: .bold))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: M.closeDisc, height: M.closeDisc)
                        .background(Circle().fill(DS.Colour.neutralFill))
                        .frame(width: DS.Space.hit, height: DS.Space.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The hit area is larger than the disc: pulled out by the difference, so the disc itself ends on the
                // header's top and trailing edges (on the Mac the cards' edge, M-NameSheet).
                .padding(.top, -(DS.Space.hit - M.closeDisc) / 2)
                .padding(.trailing, -(DS.Space.hit - M.closeDisc) / 2)
                .accessibilityLabel("Close")
                .accessibilityIdentifier(AX.NameSpeaker.closeButton)
            }
        }
    }

    // MARK: Listen

    private var listen: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Listen")
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(shownClips.enumerated()), id: \.element.id) { i, clip in
                    NameClipRow(quote: clip.quote, duration: clip.range.duration,
                                isPlaying: env.player.playingClipID == clip.id, canPlay: audioURL != nil) {
                        toggleClip(clip)
                    }
                    .accessibilityIdentifier(AX.NameSpeaker.clip(i))
                }
                if let audioLine {
                    Text(audioLine)
                        .scaledFont(size: 13, relativeTo: .footnote)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.NameSpeaker.audioLine)
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(radius: DS.Radius.list)
        }
    }

    /// Every clip; on the iPhone only the first while the keyboard is up, so "Not now" and "More options" stay above it
    /// (the sheet is at its tallest then, and a taller detent does not help).
    private var shownClips: [NameSpeakerModel.Clip] {
        #if os(iOS)
        if nameFocused, !moreOpen { return Array(model.clips.prefix(1)) }
        #endif
        return model.clips
    }

    private func toggleClip(_ clip: NameSpeakerModel.Clip) {
        guard let audioURL else { return }
        if env.player.playingClipID == clip.id {
            env.player.pause()
        } else {
            env.player.playClip(url: audioURL, range: clip.range, id: clip.id)
        }
    }

    // MARK: Name

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Name")
            HStack(spacing: 4) {
                TextField("Name", text: $model.name)
                    .textFieldStyle(.plain)
                    .scaledFont(size: M.fieldText, relativeTo: .body)
                    .foregroundStyle(DS.Colour.ink)
                    .autocorrectionDisabled()
                    .inputCapitalization(.words)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($nameFocused)
                    .onSubmit { submitName() }
                    .frame(maxWidth: .infinity, minHeight: M.fieldHeight)
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier(AX.NameSpeaker.nameField)
                // The Mac keeps From Contacts… beside the field (M-NameSheet); the iPhone's is in More options.
                if showsFromContactsInField {
                    Button { pickFromContacts() } label: {
                        Text(ContactCopy.fromContacts)
                            .scaledFont(size: 15, relativeTo: .subheadline)
                            .foregroundStyle(DS.Colour.accentText)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minHeight: DS.Space.hit)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.NameSpeaker.fromContacts)
                }
                if !model.name.isEmpty {
                    Button {
                        model.clearName()
                        nameFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(DS.Colour.tertiary)
                            .frame(width: DS.Space.hit, height: DS.Space.hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear name")
                    .accessibilityIdentifier(AX.NameSpeaker.clearName)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .background {
                RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous).fill(DS.Colour.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous)
                    .strokeBorder(nameFocused ? DS.Colour.accent : DS.Colour.sharedOutline,
                                  lineWidth: nameFocused ? 1.5 : 1)
            }
            .animation(.easeOut(duration: 0.15), value: nameFocused)
            if let error {
                Text(error)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.destructive)
                    .padding(.horizontal, M.labelInset)
            }
        }
    }

    private var showsFromContactsInField: Bool {
        #if os(macOS)
        return env.contacts != nil
        #else
        return false
        #endif
    }

    /// Return in the name field: the Mac saves (M-NameSheet draws ↩ on Save); the iPhone's Done puts the keyboard down.
    private func submitName() {
        #if os(macOS)
        if model.canSave { save() } else { nameFocused = false }
        #else
        nameFocused = false
        #endif
    }

    // MARK: Suggestions under the name (iPhone, while More options is closed)

    /// The saved people and contacts that match what the field holds (with an empty field, the first saved people in
    /// the sheet's order), as pills under the field: one tap names without opening More options. A saved person's
    /// pill is the same pill, with the same id, as in More options; the two are never on screen together.
    @ViewBuilder private var inlineSuggestions: some View {
        let people = NamingSuggestions.people(savedVoices, typed: model.name, limit: 4)
        let cards = NamingSuggestions.contacts(typed: model.name, book: env.contacts, limit: 2)
        if !people.isEmpty || !cards.isEmpty {
            FlowLayout(spacing: 8, lineSpacing: 8 - (M.chipHit - M.chipHeight)) {
                ForEach(people) { profile in
                    profileChip(profile)
                }
                ForEach(Array(cards.enumerated()), id: \.element.id) { i, card in
                    contactChip(card, index: i)
                }
            }
        }
    }

    /// A contact that matches the typed name: its name goes in the field and Save links it, as From Contacts… does.
    private func contactChip(_ card: ContactCard, index: Int) -> some View {
        Button {
            contactPicked(card)
            nameFocused = false
        } label: {
            chipLabel(fill: DS.Colour.neutralFill, ring: nil, dashed: nil) {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.square")
                        .accessibilityHidden(true)
                    Text(card.fullName)
                }
                .foregroundStyle(DS.Colour.ink)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(card.fullName), from Contacts")
        .accessibilityIdentifier(AX.NameSpeaker.contactSuggestion(index))
    }

    // MARK: Saved people

    private var savedVoicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Saved people")
            FlowLayout(spacing: 8, lineSpacing: 8 - (M.chipHit - M.chipHeight)) {
                ForEach(savedVoices) { profile in
                    profileChip(profile)
                }
                ForEach(model.otherSpeakers) { speaker in
                    speakerChip(speaker)
                }
                newPersonChip
            }
        }
    }

    /// A saved voice: its tint with its name in the colour's text shade; pressed (the suggestion, or the voice picked
    /// or typed) with a 2 pt ring in that shade.
    private func profileChip(_ profile: NameSpeakerModel.ProfileOption) -> some View {
        let selected = model.selection == .profile(profile.id)
        let palette = SpeakerPalette.colour(slot: profile.slot)
        return Button {
            model.select(.profile(profile.id))
            nameFocused = false
        } label: {
            chipLabel(fill: palette.fill, ring: selected ? palette.text : nil, dashed: nil) {
                Text("\(Text(profile.name))\(Text(profile.isMe ? " (You)" : "").fontWeight(.medium))")
                    .foregroundStyle(palette.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profile.isMe ? "\(profile.name) (You)" : profile.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AX.NameSpeaker.savedVoice(profile.slug))
    }

    /// Correct mode: another speaker of this recording. Named ones in their tint, unnamed ones dashed in their slot
    /// colour.
    private func speakerChip(_ speaker: NameSpeakerModel.SpeakerOption) -> some View {
        let selected = model.selection == .speaker(speaker.key)
        let palette = SpeakerPalette.colour(slot: speaker.slot)
        return Button {
            model.select(.speaker(speaker.key))
            nameFocused = false
        } label: {
            chipLabel(fill: speaker.hasName ? palette.fill : nil, ring: selected ? palette.text : nil,
                      dashed: speaker.hasName ? nil : palette.dot) {
                Text(speaker.name)
                    .foregroundStyle(palette.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Same as \(speaker.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AX.NameSpeaker.sameAsSpeaker(speaker.ordinal))
    }

    /// "+ New person": dashed; pressed with an ink ring.
    private var newPersonChip: some View {
        let selected = model.selection == .newPerson
        return Button {
            model.select(.newPerson)
            nameFocused = true
        } label: {
            chipLabel(fill: nil, ring: selected ? DS.Colour.ink : nil,
                      dashed: selected ? nil : DS.Colour.ink.opacity(0.35)) {
                Text("+ New person")
                    .foregroundStyle(DS.Colour.ink)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New person")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AX.NameSpeaker.newPerson)
    }

    /// A pill `chipHeight` tall inside a `chipHit` touch area.
    private func chipLabel<Content: View>(fill: Color?, ring: Color?, dashed: Color?,
                                          @ViewBuilder content: () -> Content) -> some View {
        content()
            .lineLimit(1)
            .scaledFont(size: M.chipText, weight: .semibold, relativeTo: .subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: M.chipHeight)
            .background {
                ZStack {
                    if let fill { Capsule(style: .continuous).fill(fill) }
                    if let dashed {
                        Capsule(style: .continuous)
                            .strokeBorder(dashed, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    if let ring { Capsule(style: .continuous).strokeBorder(ring, lineWidth: 2) }
                }
            }
            .padding(.vertical, (M.chipHit - M.chipHeight) / 2)
            .contentShape(Rectangle())
    }

    // MARK: Scope

    private var scope: some View {
        Picker("Change", selection: $model.scope) {
            Text(model.allTurnsTitle).tag(NameSpeakerModel.Scope.allTurns)
            Text("Just this turn").tag(NameSpeakerModel.Scope.justThisTurn)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier(AX.NameSpeaker.scopePicker)
    }

    // MARK: Remember

    private var rememberCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Remember this voice")
                    .scaledFont(size: M.bodyText + 1, relativeTo: .callout)
                    .foregroundStyle(DS.Colour.ink.opacity(model.rememberEnabled ? 1 : 0.5))
                Text(model.rememberHelp)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.NameSpeaker.rememberHelp)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Remember this voice", isOn: rememberBinding)
                .labelsHidden()
                // A switch on the Mac too (M-NameSheet); its own default there is a checkbox.
                .toggleStyle(.switch)
                .tint(DS.Colour.accent)
                .disabled(!model.rememberEnabled)
                .accessibilityIdentifier(AX.NameSpeaker.rememberToggle)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .surfaceCard(radius: DS.Radius.list)
    }

    /// Shows off (and stays off) when the voice can't be remembered.
    private var rememberBinding: Binding<Bool> {
        Binding(get: { model.rememberEffective }, set: { model.remember = $0 })
    }

    // MARK: Buttons

    private var saveButton: some View {
        Button(action: save) {
            saveLabel
                .foregroundStyle(DS.Colour.onAccent)
                .lineLimit(1)
                .background(Capsule(style: .continuous).fill(DS.Colour.accent.opacity(model.canSave ? 1 : 0.35)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!model.canSave)
        .accessibilityIdentifier(AX.NameSpeaker.saveButton)
    }

    /// The iPhone's Save fills the sheet's width at 17 pt (P-Name). The Mac's is a pill as wide as its words, in the
    /// Mac's 13 pt button type, at the trailing end of the bar (M-NameSheet).
    @ViewBuilder private var saveLabel: some View {
        #if os(macOS)
        Text(model.saveTitle)
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: M.primaryHeight)
        #else
        Text(model.saveTitle)
            .scaledFont(size: 17, weight: .semibold, relativeTo: .body)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: M.primaryHeight)
        #endif
    }

    #if os(macOS)
    /// The Mac's bar under the form (M-NameSheet): Not Now and Save at its trailing end; then, under a hairline,
    /// Discard Voice's note with its pill at the trailing end.
    private var buttons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                notNowButton
                saveButton
            }
            if let discardError {
                discardErrorText(discardError)
            }
            if offersDiscard {
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    Text(model.discardNote)
                        .scaledFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier(AX.NameSpeaker.discardNote)
                    Button(action: discard) {
                        Text(NameSpeakerCopy.discardTitle)
                    }
                    .buttonStyle(PillButtonStyle(.destructive))
                    .accessibilityLabel(NameSpeakerCopy.discardTitle)
                    .accessibilityIdentifier(AX.NameSpeaker.discardButton)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
    #endif

    private func discardErrorText(_ message: String) -> some View {
        Text(message)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.destructive)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilityIdentifier(AX.NameSpeaker.discardError)
    }

    // MARK: Not now and More options (iPhone)

    /// "Not now" at the left, "More options" with its chevron at the right (P-Name).
    private var moreRow: some View {
        HStack(spacing: 0) {
            Button(action: onNotNow) {
                Text(notNowTitle)
                    .scaledFont(size: 16, relativeTo: .callout)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: DS.Space.hit)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(notNowTitle)
            .accessibilityIdentifier(AX.NameSpeaker.notNowButton)
            Spacer(minLength: 8)
            Button(action: toggleMore) {
                HStack(spacing: 6) {
                    Text(Self.moreOptionsTitle)
                        .scaledFont(size: 16, relativeTo: .callout)
                    Image(systemName: moreOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(DS.Colour.secondary)
                .frame(minHeight: DS.Space.hit)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.moreOptionsTitle)
            .accessibilityValue(moreOpen ? "Open" : "Closed")
            .accessibilityIdentifier(AX.NameSpeaker.moreOptions)
        }
        // Each button's touch area reaches 8 pt past its words: pulled out so "Not now" starts under the labels above
        // it, and the chevron ends as far inside the cards' other edge.
        .padding(.horizontal, M.labelInset - 8)
    }

    private static let moreOptionsTitle = "More options"

    private func toggleMore() {
        let open = !moreOpen
        // The keyboard goes down first, so what opens is not under it.
        if open { nameFocused = false }
        withAnimation(.snappy) { moreChoice = open }
        onMoreChanged(open)
    }

    /// From Contacts… as More options draws it on the iPhone (P-Name-More): an outlined pill.
    private var fromContactsPill: some View {
        Button { pickFromContacts() } label: {
            chipLabel(fill: DS.Colour.surface, ring: nil, dashed: nil) {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.square")
                        .accessibilityHidden(true)
                    Text(ContactCopy.fromContacts)
                }
                .foregroundStyle(DS.Colour.ink)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(DS.Colour.sharedOutline, lineWidth: 1)
                    .padding(.vertical, (M.chipHit - M.chipHeight) / 2)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ContactCopy.fromContacts)
        .accessibilityIdentifier(AX.NameSpeaker.fromContacts)
    }

    /// Discard Voice at the end of More options on the iPhone, with its note beside it (P-Name-More).
    @ViewBuilder private var discardSection: some View {
        if let discardError {
            discardErrorText(discardError)
        }
        if offersDiscard {
            HStack(alignment: .center, spacing: 12) {
                Button(action: discard) {
                    Label(NameSpeakerCopy.discardTitle, systemImage: "trash")
                }
                .buttonStyle(PillButtonStyle(.destructive))
                .accessibilityLabel(NameSpeakerCopy.discardTitle)
                .accessibilityIdentifier(AX.NameSpeaker.discardButton)
                Text(model.discardNote)
                    .scaledFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(AX.NameSpeaker.discardNote)
            }
            .padding(.top, 8)
        }
    }

    /// "Not now" on the iPhone, "Not Now" on the Mac (a button title there).
    private var notNowTitle: String { NamingCoach.notNowTitle(platform: .current) }

    private var notNowButton: some View {
        textButton(notNowTitle, colour: DS.Colour.accentText, action: onNotNow)
            .accessibilityIdentifier(AX.NameSpeaker.notNowButton)
    }

    private func textButton(_ title: String, colour: Color, action: @escaping () -> Void) -> some View {
        // As wide as its words and as tall as Save beside it, in the Mac's 13 pt button type (M-NameSheet).
        Button(action: action) {
            Text(title)
                .scaledFont(size: M.bodyText, weight: .medium, relativeTo: .callout)
                .foregroundStyle(colour)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: M.primaryHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// "From Contacts…": the list (or Apple's picker), searched by what the field holds. With the keyboard up, it goes
    /// down first and the list opens a beat later: a sheet asked for while the Name sheet is still resizing for the
    /// keyboard is presented from a moving sheet.
    private func pickFromContacts() {
        leftTheField = true
        let query = model.name
        guard nameFocused else {
            contactRequest = ContactPickRequest(query: query)
            return
        }
        nameFocused = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            contactRequest = ContactPickRequest(query: query)
        }
    }

    /// "From Contacts…" picked a contact: its name goes in the field (a saved voice already linked to it: that voice's
    /// name, so its pill is chosen), and Save links it.
    private func contactPicked(_ card: ContactCard) {
        let profiles = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        let voices = profiles.filter { !GoneModels.isGone($0) }
            .map { ContactNaming.Voice(id: $0.id, name: $0.name, contactIdentifier: $0.contactIdentifier) }
        let name = ContactNaming.fieldName(for: card, voices: voices)
        guard !name.isEmpty else { return }
        model.name = name
        pickedContact = (identifier: card.identifier, name: name)
        error = nil
    }

    private func save() {
        do {
            let turns = model.labelledTurnCount
            let savedName = model.payoffName
            let result = try model.save(using: env.store)
            if result != nil {
                // A name was saved (not a turn moved to another speaker here): the payoff, and the naming prompt is
                // over for good on this device.
                env.settings.namingCoachDone = true
                showNamingPayoff?(NamingPayoff.saved(name: savedName, turns: turns, result: result))
            }
            if let picked = pickedContact,
               let voice = ContactNaming.voiceToLink(savedProfileID: result?.profileID, fieldName: model.name,
                                                     pickedName: picked.name) {
                // The naming went through; a link that fails only leaves the voice without its contact.
                try? env.contacts?.link(picked.identifier, toProfile: voice)
            }
            pickedContact = nil
            error = nil
            if env.player.playingClipID != nil { env.player.pause() }
            onSaved()
        } catch {
            namingLog.error("Save failed: \(String(describing: error), privacy: .public)")
            self.error = NameSpeakerModel.message(for: error)
        }
    }

    private func discard() {
        do {
            let undo = try model.discard(using: env.store)
            discardError = nil
            if env.player.playingClipID != nil { env.player.pause() }
            onDiscarded(undo)
        } catch {
            namingLog.error("Discard failed: \(String(describing: error), privacy: .public)")
            discardError = NameSpeakerCopy.discardMessage(for: error)
        }
    }

    /// "Listen", "Name", "Saved people". On the Mac small capitals, as the inspector's headings beside the sheet are
    /// (`InspectorSectionHeading`; M-NameSheet); VoiceOver reads the words as written.
    @ViewBuilder private func sectionLabel(_ text: String) -> some View {
        #if os(macOS)
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(DS.Colour.secondary)
            .padding(.top, 8)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
        #else
        Text(text)
            .scaledFont(size: 13, weight: .semibold, relativeTo: .footnote)
            .foregroundStyle(DS.Colour.secondary)
            .padding(.top, 8)
            .padding(.horizontal, M.labelInset)
            .accessibilityAddTraits(.isHeader)
        #endif
    }
}

/// A Listen clip: an ink play disc (accent while playing), the quoted words on one line and the clip's length. Without
/// local audio the row is the quote alone (no disc, no button). Also the clip of the Mac's naming popover and of the
/// naming prompt (`NamingPopover.swift`, `NamingCoachCard.swift`).
struct NameClipRow: View {
    let quote: String
    let duration: TimeInterval
    let isPlaying: Bool
    let canPlay: Bool
    let action: () -> Void

    private typealias M = NameSheetMetrics

    var body: some View {
        if canPlay {
            Button(action: action) { row }
                .buttonStyle(.plain)
                .accessibilityLabel("\(isPlaying ? "Pause" : "Play") clip: \(quote)")
                .accessibilityValue(DisplayFormat.spokenDuration(duration))
        } else {
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Quote: \(quote)")
                .accessibilityValue(DisplayFormat.spokenDuration(duration))
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            if canPlay {
                Circle()
                    .fill(isPlaying ? DS.Colour.accent : DS.Colour.ink)
                    .frame(width: M.playDisc, height: M.playDisc)
                    .overlay {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: M.playGlyph, weight: .bold))
                            .foregroundStyle(isPlaying ? DS.Colour.onAccent : DS.Colour.onInk)
                    }
            }
            Text("\u{201C}\(quote)\u{201D}")
                .scaledFont(size: M.bodyText, relativeTo: .subheadline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(DisplayFormat.duration(duration))
                .scaledFont(size: 13, relativeTo: .footnote)
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
        }
        .frame(minHeight: canPlay ? M.playDisc : 20)
        .contentShape(Rectangle())
    }
}

/// The sheet's height with "More options" open: the mockup's 640 pt (LabelSpeaker), or the whole height on smaller
/// screens. A fraction would measure against the safe-area height and come out about 55 pt short on iPhone 15.
struct NameSheetDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { Swift.min(context.maxDetentValue, 640) }
}

/// The sheet's first height while "More options" is closed (P-Name): the clips, the name, its suggestion pills, Save
/// and the Not now / More options line.
struct NameSheetCompactDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? { Swift.min(context.maxDetentValue, 600) }
}

import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The recording screen's chips (redesign of 2026-12-16, `transcript-redesign.md` "Recording"): the language
/// ("Automatic", a menu of languages), the space ("Work", or "No space"; a menu of spaces and No Space; new home only)
/// and the tags ("+ Tag", or the tags; opens the tag picker). What they read is `RecordingScreen`'s.
///
/// A view of its own that reads only the recorder's id and state, so it is not rebuilt with every tick of the elapsed
/// time or every word of the live text (an open menu rebuilt under the finger dropped the tap on its item).
struct RecordingChipsRow: View {
    let isStopping: Bool
    /// Centred on the iPhone; leading on the Mac (under the source and meters).
    let alignment: HorizontalAlignment
    @Binding var showsTags: Bool
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let recorder = env.recorder
        RecordingChips(recordingID: recorder.recordingID,
                       isDisabled: isStopping || recorder.state == .stopping || !recorder.isActive,
                       showsSpace: env.usesNewHome, alignment: alignment, showsTags: $showsTags)
            .id(recorder.recordingID)
    }
}

/// The chips of one recording: its row and the tags and spaces, by query.
private struct RecordingChips: View {
    let recordingID: UUID?
    let isDisabled: Bool
    let showsSpace: Bool
    let alignment: HorizontalAlignment
    @Binding var showsTags: Bool
    @Environment(AppEnvironment.self) private var env
    @Query private var matches: [Recording]
    @Query private var folders: [Folder]

    /// Matches no recording, before the capture has its id.
    private static let noRecording = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    init(recordingID: UUID?, isDisabled: Bool, showsSpace: Bool, alignment: HorizontalAlignment,
         showsTags: Binding<Bool>) {
        self.recordingID = recordingID
        self.isDisabled = isDisabled
        self.showsSpace = showsSpace
        self.alignment = alignment
        _showsTags = showsTags
        let id = recordingID ?? Self.noRecording
        _matches = Query(filter: #Predicate<Recording> { $0.id == id })
    }

    var body: some View {
        HStack(spacing: 8) {
            if alignment != .leading { Spacer(minLength: 0) }
            languageChip
            if showsSpace, let chip = spaceChip {
                spaceMenu(chip)
            }
            tagChip
            if alignment != .trailing { Spacer(minLength: 0) }
        }
        .disabled(isDisabled)
    }

    // MARK: Language

    private var languageTitle: String { RecordingScreen.languageTitle(env.settings.language) }

    private var languageChip: some View {
        Menu {
            Picker("Language", selection: Binding(get: { env.settings.language }, set: { env.settings.language = $0 })) {
                Text("Automatic").tag(LanguageHint.automatic)
                ForEach(Languages.parakeetV3, id: \.code) { language in
                    Text(language.name).tag(LanguageHint.language(language.code))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            DarkChipLabel(title: languageTitle, systemImage: "globe")
        }
        .menuStyle(.button)
        .buttonStyle(DarkPressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Language")
        .accessibilityValue(languageTitle)
        .accessibilityIdentifier(AX.Recording.languageChip)
        #if os(macOS)
        .help("Language")
        #endif
    }

    // MARK: Space

    private var spaces: [SpaceItem] { Spaces.items(folders) }

    private var spaceChip: RecordingScreen.SpaceChip? {
        let recording = matches.first
        return RecordingScreen.spaceChip(currentSpaceID: recording?.spaceID,
                                         setByHand: recording?.isSpaceSetByHand ?? false,
                                         spaces: spaces, deviceID: deviceID)
    }

    /// This device's `LibraryDevice` id, for the device rule. Empty when the store is not the library store (test
    /// spies), which shows "No space" unless a space was chosen.
    private var deviceID: String {
        (env.store as? LibraryStore)?.deviceRecordID?.uuidString ?? ""
    }

    private func spaceMenu(_ chip: RecordingScreen.SpaceChip) -> some View {
        Menu {
            Picker("Space", selection: Binding<UUID?>(get: { chip.spaceID }, set: { chooseSpace($0) })) {
                ForEach(spaces) { space in
                    Text(space.name).tag(Optional(space.id))
                }
                Text(RecordingScreen.noSpaceMenuTitle).tag(UUID?.none)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            DarkChipLabel(title: chip.title)
        }
        .menuStyle(.button)
        .buttonStyle(DarkPressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(recordingID == nil)
        .accessibilityLabel("Space")
        .accessibilityValue(chip.title)
        .accessibilityIdentifier(AX.Recording.spaceChip)
        #if os(macOS)
        .help("Space")
        #endif
    }

    /// Choosing in the menu sets the space by hand (`spaces.md`), so filing never changes it.
    private func chooseSpace(_ spaceID: UUID?) {
        guard let recordingID else { return }
        try? env.store.setSpace(spaceID, for: recordingID, byHand: true)
    }

    // MARK: Tags

    private var tagTitle: String {
        guard let recording = matches.first else { return RecordingScreen.addTagTitle }
        let byID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return RecordingScreen.tagChipTitle(recording.tags(resolvingIn: byID).filter { !$0.isSpace }.map(\.title))
    }

    private var tagChip: some View {
        Button { showsTags = true } label: {
            DarkChipLabel(title: tagTitle)
        }
        .buttonStyle(DarkPressStyle())
        .fixedSize()
        .disabled(recordingID == nil)
        .accessibilityLabel("Tags")
        .accessibilityValue(tagTitle)
        .accessibilityIdentifier(AX.Recording.tagChip)
        #if os(macOS)
        .help("Tags")
        #endif
    }
}

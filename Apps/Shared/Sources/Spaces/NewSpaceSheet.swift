import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// New Space (redesign of 2026-12-16; `spaces.md` "New Space"): a name (placeholder "Name", focused, 40 characters),
/// the optional people, Cancel and Create. Create is off while the name is empty or taken, and the taken message
/// ("A tag is already called “Clients”.") shows under the field (`Spaces.checkName`). Creating puts the space last,
/// gives it the people chosen and selects it in the switcher (`AppSettings.selectedSpaceID`). Return creates when the
/// name is valid; Esc and Cancel close it.
///
/// `onDone` gets the new space's id, or nil on Cancel; the sheet dismisses itself either way (the presenter may also
/// clear its own flag there). Presented from the switcher's "+" (2.1, 2.12) and from Manage Spaces.
struct NewSpaceSheet: View {
    let onDone: (UUID?) -> Void

    init(onDone: @escaping (UUID?) -> Void) {
        self.onDone = onDone
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var name = ""
    @State private var people: Set<UUID> = []
    @State private var errorText: String?
    @FocusState private var focused: Bool

    private var check: SpaceNameCheck { Spaces.checkName(name, among: folders) }

    var body: some View {
        let choices = SpacePeopleList.choices(profiles)
        NavigationStack {
            Form {
                Section {
                    SpaceNameField(text: $name, focused: $focused, id: AX.Spaces.newName, onSubmit: create)
                } footer: {
                    if let message = check.message {
                        Text(message)
                            .accessibilityIdentifier(AX.Spaces.newMessage)
                    }
                }
                if !choices.isEmpty {
                    Section {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { i, profile in
                            SpacePersonRow(name: profile.name, slot: profile.colourSlot,
                                           isOn: people.contains(profile.id), id: AX.Spaces.newPerson(i)) {
                                people = SpaceDetailModel.toggled(profile.id, in: people)
                            }
                        }
                    } header: {
                        Text(SpacesCopy.people)
                    } footer: {
                        Text(SpacesCopy.peopleOptional)
                    }
                }
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Space.error)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SpacesCopy.newTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SpacesCopy.cancel) { cancel() }
                        .accessibilityIdentifier(AX.Spaces.newCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SpacesCopy.create, action: create)
                        .disabled(check.name == nil)
                        .accessibilityIdentifier(AX.Spaces.newCreate)
                }
            }
            .macSheetIdentifier(AX.Spaces.new)
        }
        .accessibilityIdentifier(AX.Spaces.new)
        .sheetSizing(minWidth: 420, minHeight: 360)
        .onAppear { focused = true }
    }

    private func cancel() {
        dismiss()
        onDone(nil)
    }

    private func create() {
        guard check.name != nil else { return }
        do {
            let id = try env.store.createSpace(name: name)
            if !people.isEmpty { try env.store.setPeople(people, inSpace: id) }
            env.settings.selectedSpaceID = id
            dismiss()
            onDone(id)
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }
}

/// Rename Space: the same name field, Save and Cancel. Save is off while the name is empty, taken by another tag or
/// space, or unchanged; another case of its own name is a rename (`Spaces.checkName(_:among:excluding:)`).
struct RenameSpaceSheet: View {
    let spaceID: UUID
    let currentName: String
    let onDone: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Query private var folders: [Folder]
    @State private var name: String
    @State private var errorText: String?
    @FocusState private var focused: Bool

    init(spaceID: UUID, currentName: String, onDone: @escaping () -> Void) {
        self.spaceID = spaceID
        self.currentName = currentName
        self.onDone = onDone
        _name = State(initialValue: currentName)
    }

    private var check: SpaceNameCheck { Spaces.checkName(name, among: folders, excluding: spaceID) }

    private var canSave: Bool {
        guard let valid = check.name else { return false }
        return valid != currentName
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SpaceNameField(text: $name, focused: $focused, id: AX.Spaces.renameName, onSubmit: save)
                } footer: {
                    if let message = check.message {
                        Text(message)
                            .accessibilityIdentifier(AX.Spaces.renameMessage)
                    }
                }
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Space.error)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(SpacesCopy.renameTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SpacesCopy.cancel) { close() }
                        .accessibilityIdentifier(AX.Spaces.renameCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SpacesCopy.save, action: save)
                        .disabled(!canSave)
                        .accessibilityIdentifier(AX.Spaces.renameSave)
                }
            }
            .macSheetIdentifier(AX.Spaces.rename)
        }
        .accessibilityIdentifier(AX.Spaces.rename)
        .sheetSizing(minWidth: 420, minHeight: 220)
        .onAppear { focused = true }
    }

    private func close() {
        dismiss()
        onDone()
    }

    private func save() {
        guard canSave else { return }
        do {
            try env.store.renameSpace(id: spaceID, name: name)
            close()
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }
}

/// The name field New Space and Rename Space share: placeholder "Name", words capitalised, no autocorrection, cut at
/// `Spaces.maxNameLength` (40) characters as the user types.
struct SpaceNameField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let id: String
    let onSubmit: () -> Void

    var body: some View {
        TextField(SpacesCopy.namePlaceholder, text: $text)
            .focused(focused)
            .inputCapitalization(.words)
            .autocorrectionDisabled()
            .onSubmit(onSubmit)
            .onChange(of: text) { _, new in
                let clamped = String(new.prefix(Spaces.maxNameLength))
                if clamped != new { text = clamped }
            }
            .accessibilityIdentifier(id)
    }
}

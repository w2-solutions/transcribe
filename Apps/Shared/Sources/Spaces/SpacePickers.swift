import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// A space's two pickers (redesign of 2026-12-16; `spaces.md` "A space's page"): the people in it and the devices whose
// new recordings it takes. Both apply each change at once (one store call per tap) and are pushed from the space's
// page, on the iPhone's stack or inside the Mac sheet's.

/// The saved voices a space can hold (not "You", not a voice going away), sorted by name: the people picker's rows and
/// New Space's checklist.
@MainActor
enum SpacePeopleList {
    static func choices(_ profiles: [VoiceProfile]) -> [VoiceProfile] {
        profiles
            .filter { !$0.isMe && !GoneModels.isGone($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// One person with a checkmark: their colour disc, their name, the checkmark (accent: it is the selection) when on.
/// One VoiceOver element, selected when on.
struct SpacePersonRow: View {
    let name: String
    let slot: Int
    let isOn: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PersonDisc(initial: TimelinePeople.initial(name), slot: slot, diameter: SpacesMetrics.discDiameter)
                Text(name)
                    .modifier(SpacesRowTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(DS.Colour.accentText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: SpacesMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier(id)
    }
}

/// "People in Work": the saved voices, each with a checkmark when it is in the space. A tap writes the space's people
/// (`setPeople`, keeping "You" and any voice not listed as they are).
struct SpacePeoplePicker: View {
    let spaceID: UUID

    @Environment(AppEnvironment.self) private var env
    @Query private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]
    @State private var errorMessage: String?

    private var name: String { folders.first { $0.id == spaceID }?.name ?? "" }

    var body: some View {
        let choices = SpacePeopleList.choices(profiles)
        let members: Set<UUID> = Set(profiles.filter { $0.hasTag(spaceID) }.map(\.id))
        SpacesPage {
            ListCard {
                if choices.isEmpty {
                    SpacesNoteRow(text: SpacesCopy.peopleEmpty, id: AX.Space.peoplePickerEmpty)
                } else {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { i, profile in
                        SpacePersonRow(name: profile.name, slot: profile.colourSlot, isOn: members.contains(profile.id),
                                       id: AX.Space.peoplePickerRow(i)) {
                            toggle(profile.id, members: members)
                        }
                    }
                }
            }
            ListFootnote(SpacesCopy.peopleNote)
        }
        .spacesPageTitle(SpacesCopy.peopleIn(name), pushed: true)
        .inlineNavigationTitle()
        .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Space.peoplePicker)
    }

    private func toggle(_ id: UUID, members: Set<UUID>) {
        do {
            try env.store.setPeople(SpaceDetailModel.toggled(id, in: members), inSpace: spaceID)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }
}

/// "New recordings on": this device first, then the library's other devices, each with a checkmark when the space's
/// rules list it. A tap writes the rules (`setRules`).
struct SpaceDevicePicker: View {
    let spaceID: UUID

    @Environment(AppEnvironment.self) private var env
    @Query private var folders: [Folder]
    @Query private var devices: [LibraryDevice]
    @State private var errorMessage: String?

    private var space: Folder? { folders.first { $0.id == spaceID && $0.isSpace } }

    /// The picker's rows, from the library's devices and this device's id (`LibraryStore.deviceRecordID`; nil when the
    /// install id is not readable yet, and then this device is listed only once its row exists).
    @MainActor
    static func options(devices: [LibraryDevice], env: AppEnvironment,
                        rules: SpaceRules) -> [SpaceDetailModel.DeviceOption] {
        let rows: [SpaceDetailModel.DeviceRow] = devices.compactMap { device in
            guard let platform = DevicePlatform(channel: device.kind) else { return nil }
            return SpaceDetailModel.DeviceRow(id: device.id, platform: platform, createdAt: device.createdAt,
                                              activeAt: device.activeAt,
                                              reportName: ModelRowCodec.decodeReport(device.modelsData)?.name)
        }
        let selfID: UUID? = (env.store as? LibraryStore)?.deviceRecordID
        return SpaceDetailModel.deviceOptions(rows: rows, selfID: selfID, selfPlatform: DevicePlatform.current,
                                              rules: rules, now: env.clock.now)
    }

    var body: some View {
        let rules = space?.spaceRules ?? SpaceRules()
        let options = Self.options(devices: devices, env: env, rules: rules)
        SpacesPage {
            ListCard {
                if options.isEmpty {
                    SpacesNoteRow(text: SpacesCopy.noDevice, id: AX.Space.devicePickerEmpty)
                } else {
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, option in
                        deviceRow(option, index: i, rules: rules)
                    }
                }
            }
            ListFootnote(SpacesCopy.devicesNote)
        }
        .spacesPageTitle(SpacesCopy.newRecordingsOn, pushed: true)
        .inlineNavigationTitle()
        .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Space.devicePicker)
    }

    private func deviceRow(_ option: SpaceDetailModel.DeviceOption, index: Int, rules: SpaceRules) -> some View {
        Button {
            toggle(option.id, rules: rules)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.title)
                        .modifier(SpacesRowTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                    if let detail = option.detail {
                        Text(detail)
                            .modifier(SpacesRowLineFont())
                            .foregroundStyle(DS.Colour.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if option.isOn {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(DS.Colour.accentText)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: SpacesMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.title)
        .accessibilityValue(option.detail ?? "")
        .accessibilityAddTraits(option.isOn ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier(AX.Space.devicePickerRow(index))
    }

    private func toggle(_ id: String, rules: SpaceRules) {
        do {
            try env.store.setRules(SpaceDetailModel.toggledDevice(id, in: rules), forSpace: spaceID)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }
}

import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A space's page (redesign of 2026-12-16; board Spaces-How; `spaces.md` "A space's page"): the explainer (until any
/// space page has been opened once), "What puts a recording in Work" (People, New recordings on), "Rules for Work"
/// (Let Claude read, Share all of), the footnote, Rename Space… and Delete Space…, then the newest recordings in it.
/// Reached through `Route.space(_:)` on the iPhone; on the Mac from Manage Spaces' sheet, or on its own in
/// `SpaceDetailSheet`. Every value comes from `SpaceDetailModel` and `SpacesCopy`; every write is one store call.
struct SpaceDetailView: View {
    let spaceID: UUID

    init(spaceID: UUID) {
        self.spaceID = spaceID
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.spacesInSheetStack) private var inSheet
    @Environment(\.closeSpacesSheet) private var closeSheet
    @Query private var folders: [Folder]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]
    @Query private var devices: [LibraryDevice]

    /// Whether the explainer shows on this visit: decided once, on the first appearance, from
    /// `AppSettings.spaceExplainerSeen` (which that appearance then sets).
    @State private var showsExplainer: Bool?
    @State private var showsPeople = false
    @State private var showsDevices = false
    @State private var renaming = false
    @State private var confirmsDelete = false
    /// The delete confirmation's message, read when Delete Space… is chosen (the sharing names from a fresh index).
    @State private var deleteText = ""
    @State private var shareRequest: ShareRequest?
    @State private var errorMessage: String?
    /// Set once the page has asked to close (the space went), so it never pops twice.
    @State private var closing = false

    private var space: Folder? { folders.first { $0.id == spaceID && $0.isSpace } }

    private var rules: SpaceRules { space?.spaceRules ?? SpaceRules() }

    /// Recordings in this space, newest first.
    private var inSpace: [Recording] { recordings.filter { $0.spaceID == spaceID } }

    /// Every voice that carries the space ("You" included), for `setPeople`.
    private var memberIDs: Set<UUID> { Set(profiles.filter { $0.hasTag(spaceID) }.map(\.id)) }

    /// The People row's names: saved voices in the space, not "You" (the picker never lists "You").
    private var peopleNames: [String] {
        profiles.filter { !$0.isMe && $0.hasTag(spaceID) && !GoneModels.isGone($0) }.map(\.name)
    }

    private var deviceOptions: [SpaceDetailModel.DeviceOption] {
        SpaceDevicePicker.options(devices: devices, env: env, rules: rules)
    }

    /// The share row is offered while a share transport exists (as Manage Tags' Share… is).
    private var offersShare: Bool { env.sync?.sharing != nil }

    private var sharedWith: [String] {
        env.sync?.sharing?.index()?.tagBadges()[spaceID]?.map(\.name) ?? []
    }

    var body: some View {
        Group {
            if let space {
                page(name: space.name)
            } else {
                // The page's own background (`SpacesPage`): the wash on the iPhone, the ground in the Mac's sheet.
                #if os(iOS)
                Color.clear.glassWash()
                #else
                Color.clear.screenBackground()
                #endif
            }
        }
        .onAppear {
            if showsExplainer == nil {
                showsExplainer = !env.settings.spaceExplainerSeen
                if !env.settings.spaceExplainerSeen { env.settings.spaceExplainerSeen = true }
            }
        }
        // The space deleted here or on another device: the page closes (the selection falls back to All).
        .onChange(of: space == nil, initial: true) { _, gone in
            guard gone, !closing else { return }
            closing = true
            if env.settings.selectedSpaceID == spaceID { env.settings.selectedSpaceID = nil }
            dismiss()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Space.detail)
    }

    // MARK: Page

    private func page(name: String) -> some View {
        SpacesPage {
            #if os(macOS)
            // In the Mac's sheet the name is the sheet's header (`spacesPageTitle`); pushed in the window's own
            // stack, which draws no title, the page draws it.
            if !inSheet {
                Text(name)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)
            }
            #endif
            if showsExplainer == true {
                Text(SpacesCopy.explainer)
                    .modifier(ExplainerFont())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier(AX.Space.explainer)
                    .staticTextOnMac()
            }

            SectionHeading(SpacesCopy.whatPutsARecordingIn(name), style: .list, id: AX.Space.whatHeading)
            ListCard {
                SpacesValueRow(title: SpacesCopy.people, value: SpaceDetailModel.peopleValue(peopleNames),
                               id: AX.Space.people) { showsPeople = true }
                SpacesValueRow(title: SpacesCopy.newRecordingsOn,
                               value: SpaceDetailModel.devicesValue(deviceOptions, rules: rules),
                               id: AX.Space.devices) { showsDevices = true }
            }

            SectionHeading(SpacesCopy.rulesFor(name), style: .list, id: AX.Space.rulesHeading)
            ListCard {
                claudeRow(name: name)
                if offersShare {
                    SpacesValueRow(title: SpacesCopy.shareAllOf(name), value: SpaceDetailModel.shareValue(sharedWith),
                                   id: AX.Space.share) {
                        shareRequest = ShareRequest(target: .tag(spaceID), title: name)
                    }
                }
            }
            ListFootnote(SpacesCopy.footnote, id: AX.Space.footnote)

            ListCard {
                SpacesActionRow(title: SpacesCopy.renameButton, id: AX.Space.rename) { renaming = true }
                SpacesActionRow(title: SpacesCopy.deleteButton, role: .destructive, id: AX.Space.delete) {
                    askDelete()
                }
            }

            recordingsSection(name: name)
        }
        .spacesPageTitle(name)
        .largeNavigationTitle()
        .navigationDestination(isPresented: $showsPeople) {
            SpacePeoplePicker(spaceID: spaceID)
        }
        .navigationDestination(isPresented: $showsDevices) {
            SpaceDevicePicker(spaceID: spaceID)
        }
        .sheet(isPresented: $renaming) {
            RenameSpaceSheet(spaceID: spaceID, currentName: name) { renaming = false }
        }
        .alert(SpacesCopy.deleteTitle(name), isPresented: $confirmsDelete) {
            Button(SpacesCopy.deleteConfirm, role: .destructive) { delete() }
                .accessibilityIdentifier(AX.Space.deleteConfirm)
            Button(SpacesCopy.cancel, role: .cancel) {}
                .accessibilityIdentifier(AX.Space.deleteCancel)
        } message: {
            Text(deleteText)
        }
        .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .shareWithSheet($shareRequest)
    }

    /// "Let Claude read Work", a switch; on the iPhone with "Claude reads on your Mac, when Claude access is on
    /// there." under it (always, until the device list reports Claude access: `spaces.md`).
    private func claudeRow(name: String) -> some View {
        Toggle(isOn: Binding(get: { rules.claudeCanRead }, set: { setClaude($0) })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(SpacesCopy.letClaudeRead(name))
                    .modifier(SpacesRowTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                Text(SpacesCopy.claudeOnMac)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #endif
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: SpacesMetrics.rowHeight)
        .accessibilityIdentifier(AX.Space.claude)
    }

    /// "Recordings in Work": the newest five, then "Show all 42 in Recordings" when there are more.
    private func recordingsSection(name: String) -> some View {
        let all = inSpace
        let shown = Array(all.prefix(SpaceDetailModel.recordingsShown))
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(SpacesCopy.recordingsIn(name), trailing: all.isEmpty ? nil : "\(all.count)", style: .list,
                           id: AX.Space.recordingsHeading)
            ListCard {
                if shown.isEmpty {
                    SpacesNoteRow(text: SpacesCopy.noRecordingsYet, id: AX.Space.recordingsEmpty)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, recording in
                        SpaceRecordingRow(title: recording.displayTitle,
                                          line: SpaceDetailModel.recordingLine(createdAt: recording.createdAt,
                                                                               duration: recording.duration),
                                          id: AX.Space.recordingRow(i)) {
                            open(recording.id)
                        }
                    }
                    if all.count > shown.count {
                        SpacesActionRow(title: SpacesCopy.showAll(all.count), id: AX.Space.showAll) { showAll() }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func setClaude(_ on: Bool) {
        var next = rules
        next.claudeCanRead = on
        do { try env.store.setRules(next, forSpace: spaceID) } catch { errorMessage = LibraryErrors.message(for: error) }
    }

    private func askDelete() {
        // Read now, like the tag delete's wording: who stops seeing what this space shares.
        let names = env.sync?.sharing?.freshIndex()?.tagBadges()[spaceID]?.map(\.name) ?? []
        deleteText = SpaceDetailModel.deleteMessage(recordings: inSpace.count, sharedWith: names)
        confirmsDelete = true
    }

    private func delete() {
        do {
            try env.store.deleteSpace(id: spaceID)
            // The page closes when the folder goes (`onChange` above).
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    /// Opens a recording: pushed over this page on the iPhone; on the Mac the sheet closes and the main window
    /// selects it (`MacRootView.absorb` turns a one-route path into a selection).
    private func open(_ id: UUID) {
        if inSheet, let closeSheet {
            closeSheet()
            router.showTranscript(id, replacingPath: true)
        } else {
            router.showTranscript(id)
        }
    }

    /// Recordings, scoped to this space (`AppSettings.selectedSpaceID`, the switcher's selection).
    private func showAll() {
        env.settings.selectedSpaceID = spaceID
        if inSheet, let closeSheet {
            closeSheet()
            router.path = []
        } else {
            router.popToLibrary()
        }
    }
}

/// The explainer: 15 pt on the iPhone (the board), 13 pt on the Mac.
private struct ExplainerFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13))
        #else
        content.scaledFont(size: 15, relativeTo: .subheadline)
        #endif
    }
}

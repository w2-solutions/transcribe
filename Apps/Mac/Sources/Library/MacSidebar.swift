import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Mac sidebar (redesign §3.3, round 2): Library (All Recordings), Tags (one row per tag by title, each with its
/// emoji, "+" in the header) and People (Voices). No counts anywhere: the list column's header carries the count. The
/// footer stacks, each line only while its rule says: the update reminder, "Mac audio needs a one-time OK", "Shortcuts
/// need permission", the always-on chip, the Settings row (always; round 2, D6) and the privacy or iCloud status line
/// (a button that opens Settings at iCloud).
struct MacSidebar: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(AppUpdater.self) private var updater
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(Router.self) private var router
    @Environment(\.openSettings) private var openSettings
    @Query private var tagModels: [Tag]
    @Query private var recordings: [Recording]
    /// Saved voices, for the tag prompts' wording (V11: deleting or merging a tag reaches the voices carrying it).
    @Query private var profiles: [VoiceProfile]

    /// The "+" popover (a new tag's emoji and name) is open.
    @State private var creatingTag = false
    @State private var renaming: TagNameEdit?
    @State private var merging: TagMergeRequest?
    @State private var pendingDelete: TagDeleteRequest?
    /// The tag whose Change Emoji… popover is open.
    @State private var emojiEditing: UUID?
    @State private var errorText: String?
    @State private var statusHovered = false
    /// A tag's Share… (`sharing-ui.md` "Share sheet").
    @State private var shareRequest: ShareRequest?
    /// A "Shared with Me" sender whose Stop Receiving… asks.
    @State private var leaving: SharedSection?
    @State private var leaveFailed = false

    /// Tags in display order (by name), the order of `mac.sidebar.tag.<i>`.
    private var tags: [Tag] { tagModels.filter { !$0.isSpace }.sorted(by: Folder.displayOrder) }   // V11: never a space

    var body: some View {
        receivingPrompts(sidebarList)
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .alert(TagCopy.renameTitle, isPresented: present($renaming)) {
            TextField(TagCopy.nameLabel, text: clampedText($renaming))
                .accessibilityIdentifier(AX.Tags.renameField)
            Button(TagCopy.save) { commitRename() }
                .accessibilityIdentifier(AX.Tags.renameSave)
            Button(TagCopy.cancel, role: .cancel) {}
        }
        .alert(merging.map { TagCopy.mergeTitle($0.intoName) } ?? "", isPresented: present($merging), presenting: merging) { merge in
            Button(TagCopy.merge) { commitMerge(merge) }
                .accessibilityIdentifier(AX.Tags.mergeConfirm)
            Button(TagCopy.cancel, role: .cancel) {}
        } message: { merge in
            // A merge moves the losing tag's shares (the core keeps the higher level): said when it has any.
            Text(TagCopy.mergeMessage(from: merge.fromName, into: merge.intoName,
                                      includesVoices: profiles.contains { !GoneModels.isGone($0) && $0.hasTag(merge.id) })
                 + SharingAsks.mergeSuffix(env, loser: merge.id, into: merge.intoID,
                                           loserTitle: TagName.split(merge.fromName).title))
        }
        .confirmationDialog(pendingDelete.map { TagCopy.deleteTitle($0.name) } ?? "", isPresented: present($pendingDelete),
                            titleVisibility: .visible, presenting: pendingDelete) { request in
            Button(TagCopy.deleteButton, role: .destructive) { deleteTag(request) }
                .accessibilityIdentifier(AX.Mac.tagDeleteConfirm)
            Button(TagCopy.cancel, role: .cancel) {}
                .accessibilityIdentifier(AX.Mac.tagDeleteCancel)
        } message: { request in
            Text(TagCopy.deleteMessage(count: request.count, voiceCount: request.voiceCount, syncOn: env.copy.syncOn)
                 + SharingAsks.deleteTagSuffix(env, tagID: request.id))
        }
        .shareWithSheet($shareRequest)

        .alert(TagCopy.updateFailed, isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .onChange(of: tagModels.map(\.id)) { _, ids in
            // The selected tag went (deleted here, by a merge or by sync): back to All Recordings.
            if case .tag(let id) = selection.sidebar, !ids.contains(id) { selection.sidebar = .all }
            // Deleted by sync while its prompt is open: close the prompt.
            if let id = pendingDelete?.id, !ids.contains(id) { pendingDelete = nil }
            if let id = renaming?.id, !ids.contains(id) { renaming = nil }
            if let id = emojiEditing, !ids.contains(id) { emojiEditing = nil }
            // Forget collapsed sections of tags that are gone (per device, never synced).
            env.collapsedTagSections.prune(existing: ids)
            if let merge = merging, !ids.contains(merge.id) || !ids.contains(merge.intoID) { merging = nil }
        }
        // A tag chip in a transcript ("Show recordings tagged …") asks for the Library filtered by it.
        .onChange(of: router.libraryTagRequest, initial: true) { _, request in
            guard let request else { return }
            router.libraryTagRequest = nil
            if tagModels.contains(where: { $0.id == request }) { selection.sidebar = .tag(request) }
        }
        // Turned off (from the chip's own panel, Settings or the menu bar): the chip leaves the footer with its
        // popover, so the panel's flag is cleared here rather than left to SwiftUI writing the binding back.
        // Otherwise the main window's toast host could stay quiet (losing Keep going's "Saved" toast with Open and
        // Delete) and the popover would open by itself when always-on is turned on again.
        .onChange(of: env.settings.alwaysOn) { _, on in
            if !on { selection.alwaysOnPanelOpen = false }
        }
    }

    private var sidebarList: some View {
        List(selection: Binding(get: { Optional(selection.sidebar) }, set: { if let item = $0 { selection.sidebar = item } })) {
            Section("Library") {
                Label("All Recordings", systemImage: "waveform")
                    .tag(SidebarItem.all)
                    .accessibilityIdentifier(AX.Mac.sidebarAll)
            }
            Section {
                tagRows
            } header: {
                tagsHeader
            }
            sharedSection
            Section("People") {
                Label("Voices", systemImage: "person.2")
                    .tag(SidebarItem.voices)
                    .accessibilityIdentifier(AX.Mac.sidebarVoices)
            }
        }
    }

    // MARK: Shared with Me

    /// What others share with this account (`sharing-ui.md` "Recipient screens"): one row per sender by name, with
    /// the unseen dot while any of their copies is unseen, and Stop Receiving… in the row's menu. Only while a sender
    /// exists.
    @ViewBuilder private var sharedSection: some View {
        if let shared = env.sharedWithMe, shared.hasSenders {
            let sections = shared.sections()
            Section {
                ForEach(Array(sections.enumerated()), id: \.element.id) { s, section in
                    let unseen = section.items.contains(where: \.isUnseen)
                    HStack(spacing: 6) {
                        Label(section.name, systemImage: "person.crop.circle")
                        Spacer(minLength: 4)
                        if unseen {
                            Circle().fill(DS.Colour.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                    }
                    .tag(SidebarItem.sharedFrom(section.ownerKey))
                    .contextMenu {
                        Button(SharingCopy.stopReceivingButton, role: .destructive) { leaving = section }
                            .accessibilityIdentifier(AX.SharedWithMe.macSenderLeave(s))
                    }
                    .accessibilityIdentifier(AX.SharedWithMe.macSender(s))
                    .accessibilityValue(unseen ? "unseen" : "seen")
                    .macStateProbe(AX.SharedWithMe.macSender(s) + ".state", value: unseen ? "unseen" : "seen")
                }
            } header: {
                Text(SharingCopy(platform: .mac).sharedWithMe)
                    .accessibilityIdentifier(AX.SharedWithMe.macSection)
            }
        }
    }

    /// Stop Receiving's question and failure, and the fallback to All Recordings when the selected sender went
    /// (withdrawn, the user's own Stop Receiving, another account). Split out of `body` for the type-checker.
    private func receivingPrompts(_ content: some View) -> some View {
        content
            .confirmationDialog(leaving.map { SharingCopy.leaveTitle($0.name) } ?? "",
                                isPresented: present($leaving), titleVisibility: .visible, presenting: leaving) { section in
                Button(SharingCopy.stopReceiving, role: .destructive) { leave(section) }
                    .accessibilityIdentifier(AX.SharedWithMe.leaveConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            } message: { section in
                Text(SharingCopy(platform: .mac).leaveMessage(section.name))
            }
            .alert(SharingCopy.couldntLeave, isPresented: $leaveFailed) { Button("OK", role: .cancel) {} }
            .onChange(of: env.sharedWithMe?.revision) { _, _ in
                guard let owner = selection.sidebar.sharedOwnerKey else { return }
                let owners = Set(env.sharedWithMe?.senders().map(\.ownerKey) ?? [])
                if !owners.contains(owner) { selection.sidebar = .all }
            }
    }

    /// Stop Receiving from every zone of that owner (usually one); the root says "You stopped receiving recordings
    /// from Sam.", and the sidebar goes back to All Recordings once the sender has gone.
    private func leave(_ section: SharedSection) {
        guard let shared = env.sharedWithMe else { return }
        Task {
            do {
                // Only a leave that was sent says "You stopped…" (a sender withdrawn meanwhile was not left).
                var left = false
                for zone in section.zoneNames {
                    if try await shared.leave(ownerKey: section.ownerKey, zoneName: zone) { left = true }
                }
                if left { SharingNavigation.shared.showLeft(section.name) }
            } catch {
                leaveFailed = true
            }
        }
    }

    private var tagRows: some View {
        let sorted = tags
        let counts = LibraryQuery.tagCounts(recordings)
        // The tags that share recordings with someone (the row's glyph and its value "Shared").
        let shared: Set<UUID> = env.sync?.sharing?.index().map { index in
            Set(index.tags.keys.filter { index.tagIsShared($0) })
        } ?? []
        return ForEach(Array(sorted.enumerated()), id: \.element.id) { i, tag in
            tagRow(tag, index: i, count: counts[tag.id] ?? 0, isShared: shared.contains(tag.id))
        }
    }

    private func tagRow(_ tag: Tag, index i: Int, count: Int, isShared: Bool) -> some View {
        TagSidebarRow(tag: tag, isShared: isShared)
            .tag(SidebarItem.tag(tag.id))
            .contextMenu {
                if env.sync?.sharing != nil {
                    Button(SharingCopy.tagShare) {
                        shareRequest = ShareRequest(target: .tag(tag.id), title: tag.displayEmoji + " " + tag.title)
                    }
                    .accessibilityIdentifier(AX.Mac.sidebarTagShare(i))
                    Divider()
                }
                Button("Rename…") { renaming = TagNameEdit(id: tag.id, original: tag.name, text: tag.title) }
                    .accessibilityIdentifier(AX.Mac.sidebarTagRename(i))
                Button("Change Emoji…") { emojiEditing = tag.id }
                    .accessibilityIdentifier(AX.Mac.sidebarTagEmoji(i))
                Divider()
                Button("Delete…", role: .destructive) {
                    // The full name, emoji included, as the iPhone's tag picker words it.
                    pendingDelete = TagDeleteRequest(id: tag.id, name: tag.name, count: count,
                                                     voiceCount: VoiceTagGrouping.counts(profiles.filter { !GoneModels.isGone($0) })[tag.id] ?? 0)
                }
                .accessibilityIdentifier(AX.Mac.sidebarTagDelete(i))
            }
            .popover(isPresented: Binding(get: { emojiEditing == tag.id },
                                          set: { if !$0, emojiEditing == tag.id { emojiEditing = nil } }),
                     arrowEdge: .trailing) {
                TagEmojiPicker(emoji: emojiBinding(tag), title: tag.title,
                               defaultEmoji: TagName.defaultEmoji(title: tag.title, id: tag.id),
                               onPick: { emojiEditing = nil })
            }
            .accessibilityIdentifier(AX.Mac.sidebarTag(i))
            .accessibilityValue(isShared ? SharingCopy.sharedValue : "")
            .macStateProbe(AX.Mac.sidebarTagShared(i), value: isShared ? SharingCopy.sharedValue : "")
    }

    // MARK: Tags header

    private var tagsHeader: some View {
        HStack(spacing: 4) {
            Text("Tags")
                .accessibilityIdentifier(AX.Mac.sidebarTags)
            Spacer(minLength: 4)
            NewTagButton { creatingTag = true }
                // The new tag's emoji and name in one place (round 2, D2): the emoji it will get shows beside the
                // name and a click chooses another, as in the tag picker's create row.
                .popover(isPresented: $creatingTag, arrowEdge: .trailing) {
                    NewTagForm(onCreate: createTag, onCancel: { creatingTag = false })
                }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let version = updater.pendingVersion, !env.recorder.isActive { updateReminder(version) }
            // Hidden while recording, like the update reminder: its explainer can change the source, and every source
            // control is disabled during a recording. It shows once the fallback recording stops.
            if env.macAudioAvailable, env.settings.macAudioNeedsOK, !env.recorder.isActive { macAudioNote }
            ShortcutsReminder()
            if env.settings.alwaysOn { AlwaysOnSidebarChip() }
            SidebarSettingsRow()
            statusLine
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .padding(.top, 8)
    }

    /// The quiet update reminder (D23): an accent pill on the plain sidebar, shown instead of Sparkle's window opening by
    /// itself. Clicking it brings up Sparkle's window for that update (release notes, Install Update, Skip This
    /// Version, Remind Me Later). A long title truncates in the middle, so the version stays visible (the tooltip and
    /// the label keep the full text). Disabled while Sparkle cannot act on it (a later check is fetching the feed); the
    /// Debug hook's updater never starts, so it stays enabled. Hidden while recording, as before.
    private func updateReminder(_ version: String) -> some View {
        Button { updater.checkForUpdates() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold))
                Text(UpdateCopy.reminderTitle(version: version))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(DS.Colour.accentText)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(DS.Colour.accentFill))
            .frame(minHeight: DS.Space.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(updater.isStarted && !updater.canCheckForUpdates)
        .padding(.horizontal, 6)
        .help(UpdateCopy.reminderHelp(version: version))
        .accessibilityLabel(UpdateCopy.reminderAccessibilityLabel(version: version))
        .accessibilityHint(UpdateCopy.reminderAccessibilityHint)
        .accessibilityIdentifier(AX.Mac.sidebarUpdate)
    }

    /// "Mac audio needs a one-time OK": a shortcut, the menu bar item or the call prompt recorded the microphone only because Mac audio
    /// had not been explained yet. A click shows the explainer, which records nothing from here.
    private var macAudioNote: some View {
        Button { starter.explainWithoutRecording() } label: {
            // Two lines in a narrow sidebar rather than a cut-off sentence; one line is a capsule.
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "speaker.wave.2").font(.system(size: 10, weight: .bold))
                // A non-breaking hyphen keeps "one-time" together when the line wraps.
                Text(RecordingSourceCopy.needsOKNotice.replacingOccurrences(of: "-", with: "\u{2011}"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(DS.Colour.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.neutralFill))
            .frame(minHeight: DS.Space.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .help(RecordingSourceCopy.needsOKHelp)
        .accessibilityLabel(RecordingSourceCopy.needsOKNotice)
        .accessibilityHint(RecordingSourceCopy.needsOKHelp)
        .accessibilityIdentifier(AX.Mac.sidebarMacAudioNote)
    }

    /// The privacy line, or the iCloud status while sync is on (§8.6), visibly a button: a click opens Settings at the
    /// iCloud tab; a right-click offers Sync Now while sync is on.
    private var statusLine: some View {
        let status = env.sync.map { env.settings.syncEnabled ? $0.status : .off } ?? .off
        let copy = env.copy
        let text = SyncCopy.footer(status, copy: DeviceCopy(platform: .mac, syncOn: copy.syncOn, cloudCopyKept: copy.cloudCopyKept,
                                                            claudeOn: copy.claudeOn))
        let symbol = status == .off ? "lock" : SyncSettingsSection.symbol(status)
        return Button {
            navigator.tab = .icloud
            openSettings()
        } label: {
            Label(text, systemImage: symbol)
                .font(DS.Typo.caption)
                .foregroundStyle(status.isPaused ? DS.Colour.warningText : DS.Colour.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(statusHovered ? DS.Colour.neutralFill : Color.clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { statusHovered = $0 }
        .contextMenu {
            if let sync = env.sync, env.settings.syncEnabled {
                Button("Sync Now") { Task { await sync.refreshNow() } }
            }
        }
        .help("iCloud sync settings")
        .accessibilityLabel(text)
        .accessibilityValue(text)
        .accessibilityHint("Opens Settings")
        .accessibilityIdentifier(AX.Mac.sidebarFooter)
    }

    // MARK: Tag actions

    /// Creates the tag from the "+" popover (its title and the emoji it showed) and selects it.
    private func createTag(title: String, emoji: String) {
        creatingTag = false
        do {
            let id = try env.store.createTag(name: title, emoji: emoji)
            selection.sidebar = .tag(id)
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    private func commitRename() {
        guard let edit = renaming, let id = edit.id else { return }
        renaming = nil
        let options = tags.map { TagOption($0, count: 0, isApplied: false) }
        switch TagPickerModel.renameOutcome(id: id, to: edit.text, among: options) {
        case .unchanged, .invalid:
            return
        case .rename(let name):
            do { try env.store.renameTag(id: id, name: name) } catch { errorText = LibraryErrors.message(for: error) }
        case .merge(let intoID, let intoName):
            let merge = TagMergeRequest(id: id, fromName: edit.original, intoID: intoID, intoName: intoName,
                                        typedName: edit.text)
            // A beat later, so the rename alert has gone before the merge question comes up.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                merging = merge
            }
        }
    }

    /// `renameTag` merges into the tag that already has the name; that tag keeps its own name. A selected tag that
    /// merges away selects the tag it merged into.
    private func commitMerge(_ merge: TagMergeRequest) {
        merging = nil
        do {
            try env.store.renameTag(id: merge.id, name: merge.typedName)
            if selection.sidebar == .tag(merge.id) { selection.sidebar = .tag(merge.intoID) }
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    /// Deletes the tag; its recordings stay.
    private func deleteTag(_ request: TagDeleteRequest) {
        pendingDelete = nil
        do { try env.store.deleteTag(id: request.id) } catch { errorText = LibraryErrors.message(for: error) }
    }

    // MARK: Bindings

    /// The tag's own emoji; nil clears it, so the default draws (`setTagEmoji`).
    private func emojiBinding(_ tag: Tag) -> Binding<String?> {
        Binding(get: { tag.emoji }, set: { emoji in
            do { try env.store.setTagEmoji(id: tag.id, emoji: emoji) } catch { errorText = LibraryErrors.message(for: error) }
        })
    }

    private func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    /// The edit's text, cut at 40 characters as it is typed (`TagPickerModel.clamp`), so no error is ever needed.
    private func clampedText(_ edit: Binding<TagNameEdit?>) -> Binding<String> {
        Binding(get: { edit.wrappedValue?.text ?? "" },
                set: { edit.wrappedValue?.text = TagPickerModel.clamp($0) })
    }
}

/// One tag row: its emoji (its own or its default) in the icon's place and its title; while a recording is dragged
/// over it, the selected tag chip's ink fill (adding the tag on drop).
private struct TagSidebarRow: View {
    let tag: Tag
    /// The tag shares recordings with someone: a `person.2.fill` after its title (`sharing-ui.md` "Markers").
    var isShared = false
    @State private var isTargeted = false

    var body: some View {
        Label {
            HStack(spacing: 5) {
                Text(tag.title)
                if isShared {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityHidden(true)
                }
            }
        } icon: {
            TagGlyph(tag.displayEmoji)
                .font(.system(size: 13))
                .accessibilityHidden(true)
        }
            // A tag's symbol takes the title's colour (a sidebar tints icons with the accent); an emoji is unaffected.
            .listItemTint(.monochrome)
            .lineLimit(1)
            .modifier(OnInkWhileTargeted(isTargeted: isTargeted))
            .background {
                if isTargeted {
                    Capsule(style: .continuous).fill(DS.Colour.ink).padding(.horizontal, -8).padding(.vertical, -3)
                }
            }
            .modifier(TagDropTarget(tagID: tag.id, isTargeted: $isTargeted))
            .accessibilityLabel(TagCopy.chipLabel(tag.title))
    }
}

/// Ink text on the drop highlight only; otherwise the sidebar's own colours (including the selected row's).
private struct OnInkWhileTargeted: ViewModifier {
    let isTargeted: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if isTargeted { content.foregroundStyle(DS.Colour.onInk) } else { content }
    }
}

/// The "+" popover: the emoji the new tag will get (one typed before the name, else the one chosen here, else the
/// name's suggestion, `TagName.newTagEmoji`) as a button that opens `TagEmojiPicker` in the popover, the name field
/// (focused, cut at 40 characters), Cancel (Esc) and Create (Return; disabled until there is a title).
private struct NewTagForm: View {
    let onCreate: (_ title: String, _ emoji: String) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    /// Chosen in the emoji picker; nil is "Default" (the name's suggestion).
    @State private var chosen: String?
    @State private var choosingEmoji = false
    @FocusState private var nameFocused: Bool

    private var parts: (emoji: String?, title: String) { TagName.split(name.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var emoji: String { parts.emoji ?? chosen ?? TagName.newTagEmoji(title: parts.title) }

    var body: some View {
        Group {
            if choosingEmoji { emojiPage } else { form }
        }
        .onExitCommand { if choosingEmoji { choosingEmoji = false } else { onCancel() } }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Tag")
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Button { choosingEmoji = true } label: {
                    TagGlyph(emoji)
                        .font(.system(size: 18))
                        .foregroundStyle(DS.Colour.ink)
                        .frame(width: 30, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.Colour.neutralFill))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Choose an emoji")
                .accessibilityLabel("Emoji, \(emoji)")
                .accessibilityHint("Chooses the new tag's emoji")
                .accessibilityIdentifier(AX.Tags.createEmoji)
                TextField(TagCopy.nameLabel, text: Binding(get: { name }, set: { name = TagPickerModel.clamp($0) }))
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(create)
                    .accessibilityIdentifier(AX.Tags.renameField)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(TagCopy.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(parts.title.isEmpty)
                    .accessibilityIdentifier(AX.Tags.renameSave)
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { nameFocused = true }
    }

    private var emojiPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { choosingEmoji = false } label: {
                    Label("New Tag", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(AX.Tags.emojiDone)
                Spacer(minLength: 8)
                Text(TagCopy.emojiPickerTitle)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            TagEmojiPicker(emoji: Binding(get: { parts.emoji ?? chosen }, set: { new in
                               // A choice here replaces an emoji typed before the name.
                               if parts.emoji != nil { name = parts.title }
                               chosen = new
                           }), title: parts.title,
                           defaultEmoji: TagName.newTagEmoji(title: parts.title)) {
                choosingEmoji = false
                nameFocused = true
            }
        }
        .frame(width: 312)
    }

    private func create() {
        let title = parts.title
        guard !title.isEmpty else { return }
        onCreate(title, emoji)
    }
}

/// The "+" in the Tags header: tertiary, ink on hover.
private struct NewTagButton: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovered ? DS.Colour.ink : DS.Colour.tertiary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("New Tag")
        .accessibilityLabel("New tag")
        .accessibilityIdentifier(AX.Mac.sidebarNewTag)
    }
}

private struct TagNameEdit: Equatable {
    let id: UUID?
    /// The tag's full name (emoji included), for the merge question's wording.
    let original: String
    var text: String
}

private struct TagMergeRequest: Equatable {
    let id: UUID
    let fromName: String
    let intoID: UUID
    let intoName: String
    let typedName: String
}

private struct TagDeleteRequest: Equatable {
    let id: UUID
    let name: String
    /// Recordings that carry it.
    let count: Int
    /// Saved voices that carry it (V11).
    let voiceCount: Int
}

/// A sidebar tag row as a drop target: recordings dropped on it gain the tag (redesign §3.10).
private struct TagDropTarget: ViewModifier {
    let tagID: UUID
    @Binding var isTargeted: Bool
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        content.dropDestination(for: RecordingDragItem.self) { items, _ in
            guard !items.isEmpty else { return false }
            do { try env.store.addTag(tagID, toRecordings: items.map(\.id)) } catch { return false }
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }
}

/// "Settings" at the foot of the sidebar (round 2, D6), above the privacy line: where a Mac app's window-level
/// settings entry sits (Music, Mail, Notes put theirs in the sidebar's foot), always in reach and never competing with
/// the record key. The app menu's Settings… and ⌘, stay.
private struct SidebarSettingsRow: View {
    @State private var hovered = false

    var body: some View {
        SettingsLink {
            Label("Settings", systemImage: "gearshape")
                .font(DS.Typo.listBody)
                .foregroundStyle(hovered ? DS.Colour.ink : DS.Colour.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? DS.Colour.neutralFill : Color.clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Settings (⌘,)")
        .accessibilityIdentifier(AX.Mac.settingsButton)
    }
}

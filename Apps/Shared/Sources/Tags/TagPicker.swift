import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The one home for tagging (redesign §4.4, §2.4): find or create in one field, and a checklist that applies at once
/// (no Save). Typing filters the tags; a name no tag has offers "Create “X”", which in apply mode also tags the
/// recording. Manage mode lists every tag to rename (merging when the name is taken) or delete. Voice mode (V11,
/// `voice-tags.md`) tags a saved voice the same way, from the same tags, and counts voices.
///
/// Round 2 (D2): every row leads with its tag's emoji, itself a button that opens `TagEmojiPicker` for that tag (also
/// "Change emoji…" in the row's menu). "Create “X”" shows the emoji the new tag will get (one typed before the name,
/// else a suggestion from the name), and a tap on it chooses another before the tag is made.
///
/// iPhone: present it as a `.sheet` (it brings its own navigation bar, Done and detents). Mac: present it as a
/// `.popover` anchored to the control that opened it (280 pt wide, up to 360 tall); Return toggles the highlighted
/// row or creates, ↑/↓ move the highlight, Esc closes.
struct TagPicker: View {
    enum Mode: Equatable {
        case apply(recordingID: UUID)
        /// Tags on a saved voice (V11, `voice-tags.md`).
        case applyVoice(profileID: UUID)
        case manage
    }

    let mode: Mode

    init(mode: Mode) { self.mode = mode }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @Query private var allTags: [Tag]
    @Query private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]

    @State private var query = ""
    @FocusState private var fieldFocused: Bool
    /// Tags listed in the applied part: the recording's tags when the picker opened, plus the ones made here. Kept
    /// fixed while the picker is open, so a row never jumps away from the finger that toggled it.
    @State private var appliedOrder: Set<UUID>?
    /// Mac: the row Return acts on (an index into `rows`).
    @State private var highlight: Int?
    @State private var renaming: TagRename?
    @State private var renameText = ""
    @State private var merging: TagMerge?
    @State private var deleting: TagDeletion?
    @State private var errorMessage: String?
    @State private var feedback = 0
    /// The emoji picker is open: for the tag about to be created, or for an existing tag.
    @State private var emojiTarget: EmojiTarget?
    /// The emoji chosen for the tag about to be created (`createEmojiChosen`; nil there means "Default").
    @State private var createEmoji: String?
    @State private var createEmojiChosen = false
    /// Manage mode's Share… (`sharing-ui.md` "Share sheet"), and a tag taken off the recording that takes a copy from
    /// someone (asked first).
    @State private var shareRequest: ShareRequest?
    @State private var untagging: UntagQuestion?

    // MARK: Model

    private var recordingID: UUID? {
        if case .apply(let id) = mode { return id }
        return nil
    }

    private var recording: Recording? {
        guard let recordingID else { return nil }
        return recordings.first { $0.id == recordingID && !GoneModels.isGone($0) }
    }

    private var profileID: UUID? {
        if case .applyVoice(let id) = mode { return id }
        return nil
    }

    private var profile: VoiceProfile? {
        guard let profileID else { return nil }
        return profiles.first { $0.id == profileID && !GoneModels.isGone($0) }
    }

    /// Apply mode, for a recording or a saved voice: rows toggle, and "Create “X”" also applies the new tag.
    private var applies: Bool { recordingID != nil || profileID != nil }

    /// The rows' counts: voices in voice mode, else recordings.
    private var counts: [UUID: Int] { profileID != nil ? voiceCounts : recordingCounts }
    private var recordingCounts: [UUID: Int] { LibraryQuery.tagCounts(recordings) }
    private var voiceCounts: [UUID: Int] { VoiceTagGrouping.counts(profiles.filter { !GoneModels.isGone($0) }) }

    /// The tags the recording or voice carried when the picker opened.
    private var openingTags: Set<UUID> { recording?.tagIDSet ?? profile?.tagIDSet ?? [] }

    private var model: TagPickerModel {
        let counts = counts
        let ordered = appliedOrder ?? openingTags
        let options = allTags.filter { !GoneModels.isGone($0) && !$0.isSpace }.map {   // V11: never a space
            TagOption($0, count: counts[$0.id] ?? 0, isApplied: ordered.contains($0.id))
        }
        return TagPickerModel(options: options, query: query, mode: applies ? .apply : .manage)
    }

    /// What the list shows, top to bottom: the create row (when the name is new), then the tags.
    private var rows: [PickerRow] {
        let model = model
        var rows: [PickerRow] = []
        if let name = model.createName { rows.append(.create(name)) }
        rows += model.visibleOptions.enumerated().map { .option($1, index: $0) }
        return rows
    }

    private func isApplied(_ id: UUID) -> Bool { recording?.hasTag(id) ?? profile?.hasTag(id) ?? false }

    private var title: String { applies ? TagCopy.title : TagCopy.manageTitle }

    /// The tags that share recordings with someone (their rows show the shared glyph), read once per redraw.
    private var sharedTagIDs: Set<UUID> {
        guard let index = env.sync?.sharing?.index() else { return [] }
        return Set(index.tags.keys.filter { index.tagIsShared($0) })
    }

    /// Manage mode offers Share… while a share transport exists.
    private var offersShare: Bool { !applies && env.sync?.sharing != nil }

    // MARK: Body

    var body: some View {
        content
            .onChange(of: query) { _, new in
                let clamped = TagPickerModel.clamp(new)
                if clamped != new { query = clamped }
                if new.isEmpty { createEmojiChosen = false; createEmoji = nil }
                #if os(macOS)
                highlight = model.trimmedQuery.isEmpty || rows.isEmpty ? nil : 0
                #endif
            }
            .onAppear {
                if appliedOrder == nil { appliedOrder = openingTags }
            }
            .task {
                #if os(macOS)
                fieldFocused = true
                #else
                // The keyboard comes up only when there is nothing to pick yet; otherwise the list shows first. A
                // beat after the sheet starts presenting, so the focus is not lost to the presentation.
                guard allTags.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(300))
                fieldFocused = true
                #endif
            }
            // A tag deleted by sync disappears from the list; a prompt open on it closes. A recording deleted by sync
            // closes the picker.
            .onChange(of: allTags.map(\.id)) { _, ids in
                let present = Set(ids)
                if let renaming, !present.contains(renaming.id) { self.renaming = nil }
                if let merging, !present.contains(merging.id) || !present.contains(merging.intoID) { self.merging = nil }
                if let deleting, !present.contains(deleting.id) { self.deleting = nil }
                if case .tag(let id)? = emojiTarget, !present.contains(id) { emojiTarget = nil }
            }
            .onChange(of: recordings.map(\.id)) { _, ids in
                if let recordingID, !ids.contains(recordingID) { dismiss() }
            }
            // A voice forgotten or merged away (here or by sync) closes the picker too.
            .onChange(of: profiles.map(\.id)) { _, ids in
                if let profileID, !ids.contains(profileID) { dismiss() }
            }
            .sensoryFeedback(.selection, trigger: feedback)
            .alert(TagCopy.renameTitle, isPresented: present($renaming)) {
                TextField(TagCopy.nameLabel, text: $renameText)
                    .inputCapitalization(.words)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier(AX.Tags.renameField)
                    .onChange(of: renameText) { _, new in
                        let clamped = TagPickerModel.clamp(new)
                        if clamped != new { renameText = clamped }
                    }
                Button(TagCopy.save) { commitRename() }
                    .accessibilityIdentifier(AX.Tags.renameSave)
                Button(TagCopy.cancel, role: .cancel) { renaming = nil }
            }
            .alert(merging.map { TagCopy.mergeTitle($0.intoName) } ?? "", isPresented: present($merging)) {
                Button(TagCopy.merge) { commitMerge() }
                    .accessibilityIdentifier(AX.Tags.mergeConfirm)
                Button(TagCopy.cancel, role: .cancel) { merging = nil }
            } message: {
                // A merge moves the losing tag's shares (the core keeps the higher level): said when it has any.
                Text(merging.map {
                    TagCopy.mergeMessage(from: $0.fromName, into: $0.intoName,
                                         includesVoices: (voiceCounts[$0.id] ?? 0) > 0)
                        + SharingAsks.mergeSuffix(env, loser: $0.id, into: $0.intoID, loserTitle: TagName.split($0.fromName).title)
                } ?? "")
            }
            .alert(deleting.map { TagCopy.deleteTitle($0.name) } ?? "", isPresented: present($deleting)) {
                Button(TagCopy.deleteButton, role: .destructive) { commitDelete() }
                    .accessibilityIdentifier(AX.Tags.deleteConfirm)
                Button(TagCopy.cancel, role: .cancel) { deleting = nil }
            } message: {
                Text(deleting.map {
                    TagCopy.deleteMessage(count: $0.count, voiceCount: $0.voiceCount, syncOn: env.settings.syncEnabled)
                        + SharingAsks.deleteTagSuffix(env, tagID: $0.id)
                } ?? "")
            }
            .alert(TagCopy.updateFailed, isPresented: Binding(get: { errorMessage != nil },
                                                             set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Tags.sheet)
            // Open iCloud Settings from the tag's share sheet: the picker (itself a sheet) closes too, so the page is
            // not pushed under it.
            .shareWithSheet($shareRequest, onOpenICloud: {
                dismiss()
                router.path.append(.settingsPage(.icloud))
            })
            .untagQuestion($untagging) { q in
                do {
                    try env.store.removeTag(q.tagID, fromRecording: q.recordingID)
                    feedback += 1
                } catch {
                    errorMessage = LibraryErrors.message(for: error)
                }
            }
    }

    private func present<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    #if os(macOS)

    // MARK: Mac (popover)

    private static let macRowHeight: CGFloat = 28
    private static let macListMaxHeight: CGFloat = 268

    @ViewBuilder private var content: some View {
        if let emojiTarget {
            macEmojiPage(emojiTarget)
        } else {
            macList
        }
    }

    /// The emoji picker in the popover's place, with a back button (no popover over a popover).
    private func macEmojiPage(_ target: EmojiTarget) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    emojiTarget = nil
                    fieldFocused = true
                } label: {
                    Label(title, systemImage: "chevron.left")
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
            TagEmojiPicker(emoji: emojiBinding(target), title: emojiTitle(target), defaultEmoji: defaultEmoji(target)) {
                emojiTarget = nil
                fieldFocused = true
            }
        }
        .frame(width: 312)
        .onExitCommand { emojiTarget = nil }
    }

    private var macList: some View {
        let rows = rows
        let shared = sharedTagIDs
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(TagCopy.done) { dismiss() }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier(AX.Tags.done)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            field
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            if rows.isEmpty, allTags.isEmpty {
                emptyState
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                                rowView(row, highlighted: highlight == i, shared: shared).id(row.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .frame(height: Swift.min(Self.macListMaxHeight, CGFloat(rows.count) * Self.macRowHeight + 6))
                    .onChange(of: highlight) { _, new in
                        guard let new, rows.indices.contains(new) else { return }
                        proxy.scrollTo(rows[new].id)
                        // VoiceOver stays on the field: say which row Return would act on.
                        AccessibilityNotification.Announcement(announcement(rows[new])).post()
                    }
                }
            }
        }
        .frame(width: 280)
        .onExitCommand { dismiss() }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(TagCopy.searchPrompt, text: $query)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .focused($fieldFocused)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { moveHighlight(1); return .handled }
                .onKeyPress(.upArrow) { moveHighlight(-1); return .handled }
                .accessibilityIdentifier(AX.Tags.field)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
    }

    private func announcement(_ row: PickerRow) -> String {
        switch row {
        case .create(let name): TagCopy.createRow(name)
        case .option(let option, _):
            TagCopy.highlightAnnouncement(TagOption(id: option.id, name: option.name, count: option.count,
                                                    isApplied: isApplied(option.id), createdAt: option.createdAt),
                                          applies: applies, countsVoices: profileID != nil)
        }
    }

    private func moveHighlight(_ step: Int) {
        let count = rows.count
        guard count > 0 else { highlight = nil; return }
        guard let current = highlight else { highlight = step > 0 ? 0 : count - 1; return }
        highlight = Swift.min(Swift.max(current + step, 0), count - 1)
    }

    @ViewBuilder private func rowView(_ row: PickerRow, highlighted: Bool, shared: Set<UUID>) -> some View {
        Group {
            switch row {
            case .create(let name):
                HStack(spacing: 6) {
                    createEmojiButton(name, size: 16)
                    Button { create(name) } label: {
                        HStack(spacing: 8) {
                            Text(TagCopy.createRow(TagName.split(name).title))
                                .foregroundStyle(DS.Colour.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Image(systemName: "plus")
                                .font(DS.Typo.listMeta.weight(.semibold))
                                .foregroundStyle(DS.Colour.accentText)
                        }
                        .font(DS.Typo.listBody)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Tags.create)
                }
                .macPickerRow(highlighted: highlighted)
            case .option(let option, let i):
                optionRow(option, index: i, highlighted: highlighted, shared: shared.contains(option.id))
            }
        }
        .frame(height: Self.macRowHeight)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    @ViewBuilder private func optionRow(_ option: TagOption, index i: Int, highlighted: Bool, shared: Bool) -> some View {
        let applied = isApplied(option.id)
        let label = HStack(spacing: 8) {
            if applies {
                Image(systemName: "checkmark")
                    .font(DS.Typo.listMeta.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .opacity(applied ? 1 : 0)
                    .frame(width: 16)
            }
            emojiButton(option, index: i, size: 16)
            Text(option.title)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            if shared { sharedGlyph }
            Spacer(minLength: 8)
            Text("\(option.count)")
                .font(DS.Typo.listMeta.monospacedDigit())
                .foregroundStyle(DS.Colour.tertiary)
        }
        .macPickerRow(highlighted: highlighted)
        optionContainer(option, index: i, label: label, shared: shared)
    }

    #else

    // MARK: iPhone (sheet)

    private var content: some View {
        let shared = sharedTagIDs
        return NavigationStack {
            VStack(spacing: 0) {
                field
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                List {
                    ForEach(rows) { row in
                        switch row {
                        case .create(let name): createRow(name)
                        case .option(let option, let i): optionRow(option, index: i, shared: shared.contains(option.id))
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                    if allTags.isEmpty, model.trimmedQuery.isEmpty {
                        emptyState
                            .padding(.vertical, 12)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TagCopy.done) { dismiss() }
                        .accessibilityIdentifier(AX.Tags.done)
                }
            }
            .navigationDestination(item: $emojiTarget) { emojiPage($0) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// The emoji picker, pushed inside the tag sheet (its back button returns to the tags; a pick returns too).
    private func emojiPage(_ target: EmojiTarget) -> some View {
        TagEmojiPicker(emoji: emojiBinding(target), title: emojiTitle(target), defaultEmoji: defaultEmoji(target)) { emojiTarget = nil }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .navigationTitle(TagCopy.emojiPickerTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TagCopy.done) { emojiTarget = nil }
                        .accessibilityIdentifier(AX.Tags.emojiDone)
                }
            }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(TagCopy.searchPrompt, text: $query)
                .font(DS.Typo.rowTitle)
                .foregroundStyle(DS.Colour.ink)
                .inputCapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit(submit)
                .accessibilityIdentifier(AX.Tags.field)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.Colour.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous).fill(DS.Colour.neutralFill))
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
        .onTapGesture { fieldFocused = true }
    }

    /// "[💼] Create “Clients” +": the emoji the new tag gets (tap to choose another), then the row that creates it.
    private func createRow(_ name: String) -> some View {
        HStack(spacing: 10) {
            createEmojiButton(name, size: 22)
            Button { create(name) } label: {
                HStack(spacing: 12) {
                    Text(TagCopy.createRow(TagName.split(name).title))
                        .font(DS.Typo.rowTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Image(systemName: "plus.circle.fill")
                        .font(DS.Typo.rowTitle)
                        .foregroundStyle(DS.Colour.accentText)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(AX.Tags.create)
        }
    }

    @ViewBuilder private func optionRow(_ option: TagOption, index i: Int, shared: Bool) -> some View {
        let applied = isApplied(option.id)
        let label = HStack(spacing: 12) {
            if applies {
                Image(systemName: "checkmark")
                    .font(DS.Typo.rowTitle.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .opacity(applied ? 1 : 0)
                    .frame(width: 22)
            }
            emojiButton(option, index: i, size: 22)
            Text(option.title)
                .font(DS.Typo.rowTitle)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
            if shared { sharedGlyph }
            Spacer(minLength: 8)
            Text("\(option.count)")
                .font(DS.Typo.subheadline.monospacedDigit())
                .foregroundStyle(DS.Colour.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        optionContainer(option, index: i, label: label, shared: shared)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // No destructive role: in a List it removes the row before the confirmation, and the real delete then
                // ends the app (G3, the same crash as home's swipe Delete). The tint keeps it red.
                Button { askDelete(option) } label: {
                    Label("Delete…", systemImage: "trash")
                }
                .tint(DS.Colour.destructive)
                .accessibilityIdentifier(AX.Tags.optionDelete(i))
                Button { askRename(option) } label: {
                    Label("Rename…", systemImage: "pencil")
                }
                .tint(DS.Colour.secondary)
                .accessibilityIdentifier(AX.Tags.optionRename(i))
                Button { emojiTarget = .tag(option.id) } label: {
                    Label("Emoji…", systemImage: "face.smiling")
                }
                .tint(DS.Colour.ink)
                .accessibilityIdentifier(AX.Tags.optionEmoji(i))
                if offersShare {
                    Button { share(option) } label: {
                        Label(SharingCopy.tagShare, systemImage: "person.2")
                    }
                    // Accent is only for playing, selected, links and the unseen dot (`ui-redesign.md`).
                    .tint(DS.Colour.secondary)
                    .accessibilityIdentifier(AX.Tags.optionShare(i))
                }
            }
    }

    #endif

    // MARK: Shared pieces

    /// The row as a toggle (apply mode) or plain (manage mode), with Change emoji…, Rename… and Delete… in its
    /// context menu. Its emoji is a button of its own (the rest of the row toggles), so the row is not one Button.
    @ViewBuilder private func optionContainer(_ option: TagOption, index i: Int, label: some View, shared: Bool) -> some View {
        let count = profileID != nil ? VoiceTagCopy.count(option.count)
            : option.count == 1 ? "1 recording" : "\(option.count) recordings"
        // A shared tag says so after its count ("2 recordings, shared"; `sharing-ui.md` "Markers").
        let countText = shared ? count + ", " + SharingCopy.sharedValue.lowercased() : count
        let name = option.title.isEmpty ? option.displayEmoji : option.title
        Group {
            if applies {
                label
                    .onTapGesture { toggle(option.id) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityValue(countText)
                    .accessibilityAddTraits(isApplied(option.id) ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { toggle(option.id) }
            } else {
                label
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityValue(countText)
                    // macOS drops the value of an element with no role (", shared" read as "").
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .contextMenu {
            Button(emojiMenuTitle, systemImage: "face.smiling") { emojiTarget = .tag(option.id) }
                .accessibilityIdentifier(AX.Tags.optionEmoji(i))
            Button("Rename…", systemImage: "pencil") { askRename(option) }
                .accessibilityIdentifier(AX.Tags.optionRename(i))
            Button("Delete…", systemImage: "trash", role: .destructive) { askDelete(option) }
                .accessibilityIdentifier(AX.Tags.optionDelete(i))
            if offersShare {
                Divider()
                Button(SharingCopy.tagShare, systemImage: "person.2") { share(option) }
                    .accessibilityIdentifier(AX.Tags.optionShare(i))
            }
        }
        .accessibilityActions {
            Button(emojiMenuTitle) { emojiTarget = .tag(option.id) }
            Button("Rename…") { askRename(option) }
            Button("Delete…") { askDelete(option) }
            if offersShare { Button(SharingCopy.tagShare) { share(option) } }
        }
        .accessibilityIdentifier(AX.Tags.option(i))
    }

    /// The 11 pt `person.2.fill` of a tag that shares recordings (decorative: the row's value says it).
    private var sharedGlyph: some View {
        Image(systemName: "person.2.fill")
            .font(.system(size: 11))
            .foregroundStyle(DS.Colour.secondary)
            .accessibilityHidden(true)
    }

    /// Manage mode's Share…: the share sheet for the tag.
    private func share(_ option: TagOption) {
        shareRequest = ShareRequest(target: .tag(option.id), title: option.displayEmoji + " " + option.title)
    }

    #if os(macOS)
    private var emojiMenuTitle: String { "Change Emoji…" }
    #else
    private var emojiMenuTitle: String { "Change emoji…" }
    #endif

    // MARK: Emoji (round 2, D2)

    /// A tag row's emoji: a tap opens the emoji picker for that tag.
    private func emojiButton(_ option: TagOption, index i: Int, size: CGFloat) -> some View {
        Button { emojiTarget = .tag(option.id) } label: {
            TagGlyph(option.displayEmoji)
                .font(.system(size: size * 0.82))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: size + 4, height: size + 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityHidden(true)
    }

    /// The create row's emoji: what the new tag will get; a tap chooses another (or "Default").
    private func createEmojiButton(_ name: String, size: CGFloat) -> some View {
        let emoji = createRowEmoji(name)
        return Button { emojiTarget = .create } label: {
            TagGlyph(emoji).font(.system(size: size * 0.82)).foregroundStyle(DS.Colour.ink)
            .frame(width: size + 4, height: size + 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.Colour.neutralFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Emoji, \(emoji)")
        .accessibilityHint("Chooses the new tag's emoji")
        .accessibilityIdentifier(AX.Tags.createEmoji)
    }

    /// The emoji "Create “X”" will give the new tag: one typed before the name, else the one chosen here, else (also
    /// when "Default" was chosen here) the name's own suggestion (`TagName.newTagEmoji`: its keyword emoji, or a steady
    /// pick by the title). Always the emoji the tag is created with, so what the row shows is what the tag draws.
    private func createRowEmoji(_ name: String) -> String {
        let typed = TagName.split(name)
        if let emoji = typed.emoji { return emoji }
        if createEmojiChosen, let createEmoji { return createEmoji }
        return TagName.newTagEmoji(title: typed.title)
    }

    private func emojiBinding(_ target: EmojiTarget) -> Binding<String?> {
        switch target {
        case .create:
            return Binding(get: { createEmojiChosen ? createEmoji : createRowEmoji(model.trimmedQuery) },
                           set: { createEmoji = $0; createEmojiChosen = true })
        case .tag(let id):
            return Binding(get: { allTags.first { $0.id == id && !GoneModels.isGone($0) }?.emoji },
                           set: { new in
                               do { try env.store.setTagEmoji(id: id, emoji: new); feedback += 1 } catch {
                                   errorMessage = LibraryErrors.message(for: error)
                               }
                           })
        }
    }

    /// What "Default" draws for the target: the new tag's suggestion, or the tag's own default (its keyword emoji, else
    /// the pick by its id).
    private func defaultEmoji(_ target: EmojiTarget) -> String {
        switch target {
        case .create: TagName.newTagEmoji(title: TagName.split(model.trimmedQuery).title)
        case .tag(let id):
            allTags.first { $0.id == id && !GoneModels.isGone($0) }.map { TagName.defaultEmoji(title: $0.title, id: $0.id) } ?? ""
        }
    }

    private func emojiTitle(_ target: EmojiTarget) -> String {
        switch target {
        case .create: TagName.split(model.trimmedQuery).title
        case .tag(let id): allTags.first { $0.id == id && !GoneModels.isGone($0) }?.title ?? ""
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TagCopy.emptyTitle)
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
            Text(TagCopy.emptyMessage)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Tags.emptyState)
    }

    // MARK: Actions

    /// Return: the highlighted row (Mac), else "Create “X”", else the tag whose name was typed exactly.
    private func submit() {
        let rows = rows
        if let highlight, rows.indices.contains(highlight) {
            switch rows[highlight] {
            case .create(let name): create(name)
            case .option(let option, _): toggle(option.id)
            }
            fieldFocused = true
            return
        }
        let model = model
        if let name = model.createName {
            create(name)
        } else if applies, let exact = model.exactMatch {
            toggle(exact.id)
            fieldFocused = true
        }
        // Return on an empty field puts the keyboard away (iPhone).
    }

    /// "Create “X”": in apply mode the new tag goes on the recording or voice at once (the store returns the existing
    /// tag when the name was taken meanwhile). The field clears and keeps the focus for the next name.
    private func create(_ name: String) {
        let title = TagName.split(name).title
        let emoji = createRowEmoji(name)
        do {
            if let recordingID {
                let id = try env.store.addTag(named: title, emoji: emoji, toRecording: recordingID)
                appliedOrder = (appliedOrder ?? []).union([id])
            } else if let profileID {
                let id = try env.store.addTag(named: title, emoji: emoji, toVoice: profileID)
                appliedOrder = (appliedOrder ?? []).union([id])
            } else {
                _ = try env.store.createTag(name: title, emoji: emoji)
            }
            createEmojiChosen = false
            createEmoji = nil
            query = ""
            feedback += 1
            fieldFocused = true
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    /// Applies or removes the tag at once; with a query typed, the field clears so the next name can be typed.
    private func toggle(_ id: UUID) {
        if profileID != nil { toggleOnVoice(id); return }
        guard let recordingID, let recording else { return }
        // Taking off a tag that shares the recording with someone asks first (`sharing-ui.md`).
        if isApplied(id) {
            switch UntagQuestion.make(env: env, tagID: id, recording: recording) {
            case .remove: break
            case .ask(let question):
                untagging = question
                return
            case .refuse:
                // Who would lose a copy cannot be read: the tag stays (a removal never applies without asking).
                errorMessage = SharingCopy.couldntChangeLevel
                return
            }
        }
        do {
            if isApplied(id) {
                try env.store.removeTag(id, fromRecording: recordingID)
            } else {
                try env.store.addTag(id, toRecording: recordingID)
            }
            feedback += 1
            if !query.isEmpty { query = "" }
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    /// Voice mode: applies or removes the tag at once. Nothing is shared through a voice's tags, so a removal never
    /// asks.
    private func toggleOnVoice(_ id: UUID) {
        guard let profileID, profile != nil else { return }
        do {
            if isApplied(id) {
                try env.store.removeTag(id, fromVoice: profileID)
            } else {
                try env.store.addTag(id, toVoice: profileID)
            }
            feedback += 1
            if !query.isEmpty { query = "" }
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func askRename(_ option: TagOption) {
        // The title only: the tag keeps its emoji (`renameOutcome`), changed with Change emoji….
        renameText = option.title
        renaming = TagRename(id: option.id, name: option.name)
    }

    private func commitRename() {
        guard let renaming else { return }
        self.renaming = nil
        let typed = renameText
        switch TagPickerModel.renameOutcome(id: renaming.id, to: typed, among: model.options) {
        case .unchanged, .invalid:
            return
        case .rename(let name):
            do { try env.store.renameTag(id: renaming.id, name: name) } catch {
                errorMessage = LibraryErrors.message(for: error)
            }
        case .merge(let intoID, let intoName):
            // A beat later, so the rename alert has gone before the merge question comes up.
            let merge = TagMerge(id: renaming.id, fromName: renaming.name, intoID: intoID, intoName: intoName,
                                 typedName: typed)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                merging = merge
            }
        }
    }

    /// `renameTag` merges into the tag that already has the name; that tag keeps its own name.
    private func commitMerge() {
        guard let merging else { return }
        self.merging = nil
        do { try env.store.renameTag(id: merging.id, name: merging.typedName) } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func askDelete(_ option: TagOption) {
        deleting = TagDeletion(id: option.id, name: option.name, count: recordingCounts[option.id] ?? 0,
                               voiceCount: voiceCounts[option.id] ?? 0)
    }

    /// Deletes the tag; its recordings stay.
    private func commitDelete() {
        guard let deleting else { return }
        self.deleting = nil
        do { try env.store.deleteTag(id: deleting.id) } catch { errorMessage = LibraryErrors.message(for: error) }
    }
}

/// One row of the picker's list.
private enum PickerRow: Identifiable {
    case create(String)
    case option(TagOption, index: Int)

    var id: String {
        switch self {
        case .create: "create"
        case .option(let option, _): option.id.uuidString
        }
    }
}

/// What the emoji picker is choosing for.
private enum EmojiTarget: Identifiable, Hashable {
    case create
    case tag(UUID)

    var id: String {
        switch self {
        case .create: "create"
        case .tag(let id): id.uuidString
        }
    }
}

private struct TagRename: Equatable {
    let id: UUID
    let name: String
}

private struct TagMerge: Equatable {
    let id: UUID
    let fromName: String
    let intoID: UUID
    let intoName: String
    let typedName: String
}

private struct TagDeletion: Equatable {
    let id: UUID
    let name: String
    /// Recordings that carry it.
    let count: Int
    /// Saved voices that carry it (V11).
    let voiceCount: Int
}

#if os(macOS)
private extension View {
    /// A Mac picker row: full width, 6 pt corners, `accentFill` while highlighted by the arrow keys.
    func macPickerRow(highlighted: Bool) -> some View {
        padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(highlighted ? DS.Colour.accentFill : Color.clear))
            .contentShape(Rectangle())
    }
}
#endif

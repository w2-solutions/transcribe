import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Manage Tags (Liam, 2026-12-18): every tag, the chosen tag's detail and the tag settings in one place.
///
/// - Mac: one sheet, the list (search or create, then the tags) beside the chosen tag's detail, and the options under
///   both. Its height follows the list (`ManageTagsMacSize`), so a few tags make a short sheet, never a large empty box.
/// - iPhone: a list (search or create, the tags, then Options); a tag opens its detail page.
///
/// The detail: the tag's icon (opens `TagEmojiPicker`) and name (edited in place; a taken name asks to merge), what it is
/// used on, Share…, Merge Into and Delete Tag. Options: "Suggest tags" (`AppSettings.suggestTags`, also still in
/// Settings → Summaries) and "Tag icons" (`AppSettings.tagIconStyle`, also still in Settings → General).
///
/// The rows keep the ids and context menus of the tag picker's old manage mode (`tags.option.<i>` with Change Emoji…,
/// Rename…, Delete… and Share…), so a rename from a row still asks in an alert.
struct ManageTagsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @Query private var allTags: [Tag]
    @Query private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]

    @State private var query = ""
    @FocusState private var fieldFocused: Bool
    /// The tag whose detail shows (Mac). The iPhone pushes `path` instead.
    @State private var chosen: UUID?
    @State private var path: [UUID] = []
    @State private var renaming: TagRename?
    @State private var renameText = ""
    @State private var merging: TagMerge?
    @State private var deleting: TagDeletion?
    @State private var errorMessage: String?
    @State private var emojiTarget: UUID?
    @State private var shareRequest: ShareRequest?
    @State private var feedback = 0

    // MARK: Model

    private var recordingCounts: [UUID: Int] { LibraryQuery.tagCounts(recordings) }
    private var voiceCounts: [UUID: Int] { VoiceTagGrouping.counts(profiles.filter { !GoneModels.isGone($0) }) }

    /// Every tag (never a space) with its recording count.
    private var options: [TagOption] {
        let counts = recordingCounts
        return allTags.filter { !GoneModels.isGone($0) && !$0.isSpace }
            .map { TagOption($0, count: counts[$0.id] ?? 0, isApplied: false) }
    }

    private var model: TagPickerModel { TagPickerModel(options: options, query: query, mode: .manage) }

    private var listedIDs: [UUID] { model.visibleOptions.map(\.id) }

    private func tagOption(_ id: UUID) -> TagOption? { options.first { $0.id == id } }

    private var sharedTagIDs: Set<UUID> {
        guard let index = env.sync?.sharing?.index() else { return [] }
        return Set(index.tags.keys.filter { index.tagIsShared($0) })
    }

    private var offersShare: Bool { env.sync?.sharing != nil }

    // MARK: Body

    var body: some View {
        content
            .onChange(of: query) { _, new in
                let clamped = TagPickerModel.clamp(new)
                if clamped != new { query = clamped }
            }
            // A tag deleted by sync: its prompts close, and the detail moves on.
            .onChange(of: allTags.map(\.id)) { _, ids in
                let present = Set(ids)
                if let renaming, !present.contains(renaming.id) { self.renaming = nil }
                if let merging, !present.contains(merging.id) || !present.contains(merging.intoID) { self.merging = nil }
                if let deleting, !present.contains(deleting.id) { self.deleting = nil }
                if let emojiTarget, !present.contains(emojiTarget) { self.emojiTarget = nil }
                path.removeAll { !present.contains($0) }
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
                Button(TagCopy.save) {
                    guard let renaming else { return }
                    self.renaming = nil
                    rename(renaming.id, to: renameText)
                }
                .accessibilityIdentifier(AX.Tags.renameSave)
                Button(TagCopy.cancel, role: .cancel) { renaming = nil }
            }
            .alert(merging.map { TagCopy.mergeTitle($0.intoName) } ?? "", isPresented: present($merging)) {
                Button(TagCopy.merge) { commitMerge() }
                    .accessibilityIdentifier(AX.Tags.mergeConfirm)
                Button(TagCopy.cancel, role: .cancel) { merging = nil }
            } message: {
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
            .sheet(item: Binding(get: { emojiTarget.map { EmojiTarget(id: $0) } }, set: { emojiTarget = $0?.id })) {
                emojiPage($0.id)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Tags.sheet)
            .shareWithSheet($shareRequest, onOpenICloud: {
                dismiss()
                router.path.append(.settingsPage(.icloud))
            })
    }

    private func present<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    #if os(macOS)

    // MARK: Mac

    private var content: some View {
        let model = model
        let rowCount = model.visibleOptions.count + (model.createName == nil ? 0 : 1)
        let shown = ManageTagsModel.shown(chosen, in: listedIDs)
        return VStack(spacing: 0) {
            // The sheets' shared title style and accent pill (`SheetChromeMetrics`, `MacSheetButtonRow`); Done stays in
            // this 44 pt header, since the sheet's height is counted from its rows (`ManageTagsMacSize`).
            HStack {
                Text(TagCopy.manageMacTitle)
                    .font(SheetChromeMetrics.titleFont)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(TagCopy.done) { dismiss() }
                    .buttonStyle(PillButtonStyle(.primary))
                    .accessibilityIdentifier(AX.Tags.done)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            Divider()
            HStack(spacing: 0) {
                macList(model, shown: shown)
                    .frame(width: ManageTagsMacSize.listWidth)
                Divider()
                Group {
                    if let shown, let option = tagOption(shown) {
                        detail(option)
                    } else {
                        Text(options.isEmpty ? TagCopy.emptyMessage : TagCopy.chooseATag)
                            .font(DS.Typo.listBody)
                            .foregroundStyle(DS.Colour.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityIdentifier(AX.Tags.emptyState)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            optionsBar
        }
        .frame(width: ManageTagsMacSize.width, height: ManageTagsMacSize.height(rows: rowCount))
        .onExitCommand { dismiss() }
        .task { fieldFocused = true }
    }

    private func macList(_ model: TagPickerModel, shown: UUID?) -> some View {
        let shared = sharedTagIDs
        return VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let name = model.createName {
                        Button { create(name) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus")
                                    .font(DS.Typo.listMeta.weight(.semibold))
                                    .foregroundStyle(DS.Colour.accentText)
                                    .frame(width: 18)
                                Text(TagCopy.createRow(TagName.split(name).title))
                                    .foregroundStyle(DS.Colour.ink)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .font(DS.Typo.listBody)
                            .padding(.horizontal, 8)
                            .frame(height: ManageTagsMacSize.rowHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Tags.create)
                    }
                    ForEach(Array(model.visibleOptions.enumerated()), id: \.element.id) { i, option in
                        Button { chosen = option.id } label: {
                            HStack(spacing: 8) {
                                TagGlyph(option.displayEmoji, symbolWidth: 18)
                                    .font(.system(size: 14))
                                    .foregroundStyle(DS.Colour.ink)
                                    .frame(width: 18)
                                Text(option.title.isEmpty ? option.displayEmoji : option.title)
                                    .font(DS.Typo.listBody)
                                    .foregroundStyle(DS.Colour.ink)
                                    .lineLimit(1)
                                if shared.contains(option.id) { sharedGlyph }
                                Spacer(minLength: 6)
                                Text("\(option.count)")
                                    .font(DS.Typo.listMeta.monospacedDigit())
                                    .foregroundStyle(DS.Colour.tertiary)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: ManageTagsMacSize.rowHeight)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(shown == option.id ? DS.Colour.accentFill : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .rowMenus(option, index: i, shared: shared.contains(option.id), offersShare: offersShare,
                                  emoji: { emojiTarget = option.id }, rename: { askRename(option) },
                                  delete: { askDelete(option) }, share: { share(option) })
                        .accessibilityAddTraits(shown == option.id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
        }
    }

    private var searchField: some View {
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
                .accessibilityIdentifier(AX.Tags.field)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
    }

    /// The settings under both columns, in two short rows.
    private var optionsBar: some View {
        @Bindable var settings = env.settings
        return VStack(alignment: .leading, spacing: 8) {
            Text(TagCopy.options)
                .font(DS.Typo.listMeta.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 10) {
                GridRow {
                    optionToggle(SummaryCopy.suggestTagsSwitch, note: TagCopy.suggestTagsNote,
                                 isOn: $settings.suggestTags, id: AX.Tags.suggestTags)
                    optionToggle(TagCopy.describeTagsSwitch, note: TagCopy.describeTagsNote,
                                 isOn: $settings.describeTags, id: AX.Tags.describeTags)
                }
                GridRow {
                    optionToggle(TagCopy.findSectionsSwitch, note: TagCopy.findSectionsNote,
                                 isOn: $settings.findSections, id: AX.Tags.findSections)
                    VStack(alignment: .leading, spacing: 2) {
                        Picker("Tag icons", selection: $settings.tagIconStyle) {
                            ForEach(TagIconStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .accessibilityIdentifier(AX.Tags.tagIcons)
                        Text(TagCopy.tagIconsNote)
                            .font(DS.Typo.listMeta)
                            .foregroundStyle(DS.Colour.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Tags.options)
    }

    /// One option of the Mac's bar: a switch with its note under it.
    private func optionToggle(_ title: String, note: String, isOn: Binding<Bool>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: isOn)
                .accessibilityIdentifier(id)
            Text(note)
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    #else

    // MARK: iPhone

    private var content: some View {
        let model = model
        let shared = sharedTagIDs
        @Bindable var settings = env.settings
        return NavigationStack(path: $path) {
            List {
                Section {
                    searchField
                    if let name = model.createName {
                        Button { create(name) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(DS.Colour.accentText)
                                Text(TagCopy.createRow(TagName.split(name).title))
                                    .foregroundStyle(DS.Colour.ink)
                                    .lineLimit(2)
                            }
                            .font(DS.Typo.rowTitle)
                            .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier(AX.Tags.create)
                    }
                    ForEach(Array(model.visibleOptions.enumerated()), id: \.element.id) { i, option in
                        NavigationLink(value: option.id) {
                            HStack(spacing: 12) {
                                TagGlyph(option.displayEmoji, symbolWidth: 24)
                                    .font(.system(size: 20))
                                    .foregroundStyle(DS.Colour.ink)
                                    .frame(width: 26)
                                Text(option.title.isEmpty ? option.displayEmoji : option.title)
                                    .font(DS.Typo.rowTitle)
                                    .foregroundStyle(DS.Colour.ink)
                                    .lineLimit(2)
                                if shared.contains(option.id) { sharedGlyph }
                                Spacer(minLength: 8)
                                Text("\(option.count)")
                                    .font(DS.Typo.subheadline.monospacedDigit())
                                    .foregroundStyle(DS.Colour.tertiary)
                            }
                            .frame(minHeight: 44)
                        }
                        .rowMenus(option, index: i, shared: shared.contains(option.id), offersShare: offersShare,
                                  emoji: { emojiTarget = option.id }, rename: { askRename(option) },
                                  delete: { askDelete(option) }, share: { share(option) })
                    }
                    if options.isEmpty, model.trimmedQuery.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(TagCopy.emptyTitle)
                                .font(DS.Typo.listTitle)
                                .foregroundStyle(DS.Colour.ink)
                            Text(TagCopy.emptyMessage)
                                .font(DS.Typo.listBody)
                                .foregroundStyle(DS.Colour.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(AX.Tags.emptyState)
                    }
                }
                Section {
                    Toggle(SummaryCopy.suggestTagsSwitch, isOn: $settings.suggestTags)
                        .tint(DS.Colour.accent)
                        .accessibilityIdentifier(AX.Tags.suggestTags)
                    Toggle(TagCopy.describeTagsSwitch, isOn: $settings.describeTags)
                        .tint(DS.Colour.accent)
                        .accessibilityIdentifier(AX.Tags.describeTags)
                    Toggle(TagCopy.findSectionsSwitch, isOn: $settings.findSections)
                        .tint(DS.Colour.accent)
                        .accessibilityIdentifier(AX.Tags.findSections)
                    Picker("Tag icons", selection: $settings.tagIconStyle) {
                        ForEach(TagIconStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier(AX.Tags.tagIcons)
                } header: {
                    Text(TagCopy.options)
                } footer: {
                    Text([TagCopy.suggestTagsNote, TagCopy.describeTagsNote, TagCopy.findSectionsNote,
                          TagCopy.tagIconsNote].joined(separator: " "))
                }
                .accessibilityIdentifier(AX.Tags.options)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(TagCopy.manageTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(TagCopy.done) { dismiss() }
                        .accessibilityIdentifier(AX.Tags.done)
                }
            }
            .navigationDestination(for: UUID.self) { id in
                if let option = tagOption(id) {
                    ScrollView { detail(option).padding(.horizontal, 4) }
                        .navigationTitle(option.title.isEmpty ? option.displayEmoji : option.title)
                        .inlineNavigationTitle()
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField(TagCopy.searchPrompt, text: $query)
                .font(DS.Typo.rowTitle)
                .inputCapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit(submit)
                .accessibilityIdentifier(AX.Tags.field)
        }
        .frame(minHeight: 44)
    }

    #endif

    // MARK: Detail (both)

    private func detail(_ option: TagOption) -> some View {
        ManageTagDetail(option: option,
                        tag: allTags.first { $0.id == option.id },
                        usage: TagCopy.usage(recordings: recordingCounts[option.id] ?? 0,
                                             voices: voiceCounts[option.id] ?? 0),
                        mergeTargets: ManageTagsModel.mergeTargets(for: option.id,
                                                                   in: options.sorted(by: TagOption.displayOrder)),
                        offersShare: offersShare,
                        onIcon: { emojiTarget = option.id },
                        onRename: { rename(option.id, to: $0) },
                        onMerge: { askMerge(option, into: $0) },
                        onShare: { share(option) },
                        onDelete: { askDelete(option) })
            .id(option.id)
    }

    /// The emoji picker for a tag, in a sheet of its own on both platforms (from the detail's icon or a row's Change
    /// Emoji…); a pick closes it.
    private func emojiPage(_ id: UUID) -> some View {
        let title = tagOption(id)?.title ?? ""
        let picker = TagEmojiPicker(emoji: emojiBinding(id), title: title,
                                    defaultEmoji: TagName.defaultEmoji(title: title, id: id)) { emojiTarget = nil }
        #if os(macOS)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(TagCopy.emojiPickerTitle)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(TagCopy.done) { emojiTarget = nil }
                    .accessibilityIdentifier(AX.Tags.emojiDone)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            picker
        }
        .onExitCommand { emojiTarget = nil }
        #else
        return NavigationStack {
            picker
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
        .presentationDetents([.medium, .large])
        #endif
    }

    private var sharedGlyph: some View {
        Image(systemName: "person.2.fill")
            .font(.system(size: 11))
            .foregroundStyle(DS.Colour.secondary)
            .accessibilityHidden(true)
    }

    private func emojiBinding(_ id: UUID) -> Binding<String?> {
        Binding(get: { allTags.first { $0.id == id && !GoneModels.isGone($0) }?.emoji },
                set: { new in
                    do { try env.store.setTagEmoji(id: id, emoji: new); feedback += 1 } catch {
                        errorMessage = LibraryErrors.message(for: error)
                    }
                })
    }

    // MARK: Actions

    /// Return: "Create “X”", else show the tag whose name was typed.
    private func submit() {
        let model = model
        if let name = model.createName {
            create(name)
        } else if let exact = model.exactMatch {
            show(exact.id)
        }
    }

    private func show(_ id: UUID) {
        #if os(macOS)
        chosen = id
        #else
        path = [id]
        #endif
    }

    /// Makes the tag with the emoji its name suggests (or the one typed before it), and shows it.
    private func create(_ name: String) {
        let typed = TagName.split(name)
        let emoji = typed.emoji ?? TagName.newTagEmoji(title: typed.title)
        do {
            let id = try env.store.createTag(name: typed.title, emoji: emoji)
            query = ""
            feedback += 1
            show(id)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func askRename(_ option: TagOption) {
        renameText = option.title
        renaming = TagRename(id: option.id, name: option.name)
    }

    /// A typed name: a rename, or (a name another tag has) a merge into that tag, asked first.
    private func rename(_ id: UUID, to typed: String) {
        guard let own = tagOption(id) else { return }
        switch TagPickerModel.renameOutcome(id: id, to: typed, among: options) {
        case .unchanged, .invalid:
            return
        case .rename(let name):
            do { try env.store.renameTag(id: id, name: name); feedback += 1 } catch {
                errorMessage = LibraryErrors.message(for: error)
            }
        case .merge(let intoID, let intoName):
            let merge = TagMerge(id: id, fromName: own.name, intoID: intoID, intoName: intoName, typedName: typed)
            // A beat later, so an alert that asked for the name has gone first.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                merging = merge
            }
        }
    }

    private func askMerge(_ option: TagOption, into target: TagOption) {
        merging = TagMerge(id: option.id, fromName: option.name, intoID: target.id, intoName: target.name,
                           typedName: target.name)
    }

    /// `renameTag` onto a taken name merges into the tag that has it; that tag keeps its own name and is shown
    /// (on the iPhone only in place of the merged tag's page: a merge asked from the list stays on the list).
    private func commitMerge() {
        guard let merging else { return }
        self.merging = nil
        let next = merging.intoID
        #if os(macOS)
        let showsNext = true
        #else
        let showsNext = path.contains(merging.id)
        #endif
        do {
            try env.store.renameTag(id: merging.id, name: merging.typedName)
            feedback += 1
            if showsNext { show(next) }
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func askDelete(_ option: TagOption) {
        deleting = TagDeletion(id: option.id, name: option.name, count: recordingCounts[option.id] ?? 0,
                               voiceCount: voiceCounts[option.id] ?? 0)
    }

    /// Deletes the tag (its recordings stay) and shows the next one.
    private func commitDelete() {
        guard let deleting else { return }
        self.deleting = nil
        let next = ManageTagsModel.afterRemoving(deleting.id, from: listedIDs)
        do {
            try env.store.deleteTag(id: deleting.id)
            #if os(macOS)
            chosen = next
            #else
            path.removeAll { $0 == deleting.id }
            #endif
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func share(_ option: TagOption) {
        shareRequest = ShareRequest(target: .tag(option.id), title: option.displayEmoji + " " + option.title)
    }
}

/// One tag's detail: icon and name, what it is used on, and its actions.
private struct ManageTagDetail: View {
    let option: TagOption
    let tag: Tag?
    let usage: String
    let mergeTargets: [TagOption]
    let offersShare: Bool
    let onIcon: () -> Void
    let onRename: (String) -> Void
    let onMerge: (TagOption) -> Void
    let onShare: () -> Void
    let onDelete: () -> Void

    @State private var name = ""
    /// The last name sent, so Return and then leaving the field never ask twice.
    @State private var sent: String?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Button(action: onIcon) {
                    TagGlyph(option.displayEmoji, symbolWidth: 30)
                        .font(.system(size: 26))
                        .foregroundStyle(DS.Colour.ink)
                        .frame(width: 48, height: 48)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.neutralFill))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(TagCopy.changeIcon)
                .accessibilityValue(option.displayEmoji)
                .accessibilityIdentifier(AX.Tags.detailIcon)
                VStack(alignment: .leading, spacing: 2) {
                    TextField(TagCopy.nameLabel, text: $name)
                        .textFieldStyle(.plain)
                        .font(DS.Typo.listTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .autocorrectionDisabled()
                        .focused($nameFocused)
                        .onSubmit(commitName)
                        .onChange(of: name) { _, new in
                            let clamped = TagPickerModel.clamp(new)
                            if clamped != new { name = clamped }
                        }
                        .onChange(of: nameFocused) { _, focused in if !focused { commitName() } }
                        .accessibilityIdentifier(AX.Tags.detailName)
                    Text(usage)
                        .font(DS.Typo.listMeta)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityIdentifier(AX.Tags.detailUsage)
                }
            }
            if let tag { TagDescriptionEditor(tag: tag) }
            VStack(alignment: .leading, spacing: 10) {
                if offersShare {
                    Button(TagCopy.share, systemImage: "person.2", action: onShare)
                        .accessibilityIdentifier(AX.Tags.detailShare)
                }
                if !mergeTargets.isEmpty {
                    Menu {
                        ForEach(mergeTargets) { target in
                            Button(target.title.isEmpty ? target.displayEmoji : "\(target.displayEmoji)  \(target.title)") {
                                onMerge(target)
                            }
                        }
                    } label: {
                        Label(TagCopy.mergeInto, systemImage: "arrow.triangle.merge")
                    }
                    .fixedSize()
                    .accessibilityIdentifier(AX.Tags.detailMerge)
                }
                Button(TagCopy.deleteButton + "…", systemImage: "trash", role: .destructive, action: onDelete)
                    .accessibilityIdentifier(AX.Tags.detailDelete)
            }
            #if os(macOS)
            .buttonStyle(.link)
            #else
            .buttonStyle(.borderless)
            #endif
            .font(DS.Typo.listBody)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { name = option.title }
        .onChange(of: option.name) { _, _ in if !nameFocused { name = option.title } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Tags.detail)
    }

    private func commitName() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { name = option.title; return }
        guard typed != option.title, typed != sent else { return }
        sent = typed
        onRename(typed)
    }
}

private enum RowMenuCopy {
    #if os(macOS)
    static let emoji = "Change Emoji…"
    #else
    static let emoji = "Change emoji…"
    #endif
}

private extension View {
    /// A tag row's context menu (and the iPhone's swipe actions): Change Emoji…, Rename…, Delete…, Share…, with the
    /// ids the tag picker's manage mode had.
    func rowMenus(_ option: TagOption, index i: Int, shared: Bool, offersShare: Bool,
                  emoji: @escaping () -> Void, rename: @escaping () -> Void,
                  delete: @escaping () -> Void, share: @escaping () -> Void) -> some View {
        let count = option.count == 1 ? "1 recording" : "\(option.count) recordings"
        let countText = shared ? count + ", " + SharingCopy.sharedValue.lowercased() : count
        return self
            .contextMenu {
                Button(RowMenuCopy.emoji, systemImage: "face.smiling", action: emoji)
                    .accessibilityIdentifier(AX.Tags.optionEmoji(i))
                Button("Rename…", systemImage: "pencil", action: rename)
                    .accessibilityIdentifier(AX.Tags.optionRename(i))
                Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
                    .accessibilityIdentifier(AX.Tags.optionDelete(i))
                if offersShare {
                    Divider()
                    Button(SharingCopy.tagShare, systemImage: "person.2", action: share)
                        .accessibilityIdentifier(AX.Tags.optionShare(i))
                }
            }
            #if os(iOS)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // No destructive role: in a List it removes the row before the confirmation (G3).
                Button(action: delete) { Label("Delete…", systemImage: "trash") }
                    .tint(DS.Colour.destructive)
                    .accessibilityIdentifier(AX.Tags.optionDelete(i))
                Button(action: rename) { Label("Rename…", systemImage: "pencil") }
                    .tint(DS.Colour.secondary)
                    .accessibilityIdentifier(AX.Tags.optionRename(i))
                Button(action: emoji) { Label("Emoji…", systemImage: "face.smiling") }
                    .tint(DS.Colour.ink)
                    .accessibilityIdentifier(AX.Tags.optionEmoji(i))
                if offersShare {
                    Button(action: share) { Label(SharingCopy.tagShare, systemImage: "person.2") }
                        .tint(DS.Colour.secondary)
                        .accessibilityIdentifier(AX.Tags.optionShare(i))
                }
            }
            #endif
            .accessibilityLabel(option.title.isEmpty ? option.displayEmoji : option.title)
            .accessibilityValue(countText)
            .accessibilityIdentifier(AX.Tags.option(i))
    }
}

private struct EmojiTarget: Identifiable {
    let id: UUID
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
    let count: Int
    let voiceCount: Int
}

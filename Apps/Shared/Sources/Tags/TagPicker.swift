import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The one home for tagging (redesign §4.4, §2.4): find or create in one field, and a checklist that applies at once
/// (no Save). Typing filters the tags; a name no tag has offers "Create “X”", which in apply mode also tags the
/// recording. Manage mode lists every tag to rename (merging when the name is taken) or delete.
///
/// iPhone: present it as a `.sheet` (it brings its own navigation bar, Done and detents). Mac: present it as a
/// `.popover` anchored to the control that opened it (280 pt wide, up to 360 tall); Return toggles the highlighted
/// row or creates, ↑/↓ move the highlight, Esc closes.
struct TagPicker: View {
    enum Mode: Equatable {
        case apply(recordingID: UUID)
        case manage
    }

    let mode: Mode

    init(mode: Mode) { self.mode = mode }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Query private var allTags: [Tag]
    @Query private var recordings: [Recording]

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

    // MARK: Model

    private var recordingID: UUID? {
        if case .apply(let id) = mode { return id }
        return nil
    }

    private var recording: Recording? {
        guard let recordingID else { return nil }
        return recordings.first { $0.id == recordingID && !GoneModels.isGone($0) }
    }

    private var counts: [UUID: Int] { LibraryQuery.tagCounts(recordings) }

    private var model: TagPickerModel {
        let counts = counts
        let ordered = appliedOrder ?? recording.map(\.tagIDSet) ?? []
        let options = allTags.filter { !GoneModels.isGone($0) }.map {
            TagOption($0, count: counts[$0.id] ?? 0, isApplied: ordered.contains($0.id))
        }
        return TagPickerModel(options: options, query: query, mode: recordingID == nil ? .manage : .apply)
    }

    /// What the list shows, top to bottom: the create row (when the name is new), then the tags.
    private var rows: [PickerRow] {
        let model = model
        var rows: [PickerRow] = []
        if let name = model.createName { rows.append(.create(name)) }
        rows += model.visibleOptions.enumerated().map { .option($1, index: $0) }
        return rows
    }

    private func isApplied(_ id: UUID) -> Bool { recording?.hasTag(id) ?? false }

    private var title: String { recordingID == nil ? TagCopy.manageTitle : TagCopy.title }

    // MARK: Body

    var body: some View {
        content
            .onChange(of: query) { _, new in
                let clamped = TagPickerModel.clamp(new)
                if clamped != new { query = clamped }
                #if os(macOS)
                highlight = model.trimmedQuery.isEmpty || rows.isEmpty ? nil : 0
                #endif
            }
            .onAppear {
                if appliedOrder == nil { appliedOrder = recording?.tagIDSet ?? [] }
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
            }
            .onChange(of: recordings.map(\.id)) { _, ids in
                if let recordingID, !ids.contains(recordingID) { dismiss() }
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
                Text(merging.map { TagCopy.mergeMessage(from: $0.fromName, into: $0.intoName) } ?? "")
            }
            .alert(deleting.map { TagCopy.deleteTitle($0.name) } ?? "", isPresented: present($deleting)) {
                Button(TagCopy.deleteButton, role: .destructive) { commitDelete() }
                    .accessibilityIdentifier(AX.Tags.deleteConfirm)
                Button(TagCopy.cancel, role: .cancel) { deleting = nil }
            } message: {
                Text(deleting.map { TagCopy.deleteMessage(count: $0.count, syncOn: env.settings.syncEnabled) } ?? "")
            }
            .alert(TagCopy.updateFailed, isPresented: Binding(get: { errorMessage != nil },
                                                             set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Tags.sheet)
    }

    private func present<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    #if os(macOS)

    // MARK: Mac (popover)

    private static let macRowHeight: CGFloat = 28
    private static let macListMaxHeight: CGFloat = 268

    private var content: some View {
        let rows = rows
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
                                rowView(row, highlighted: highlight == i).id(row.id)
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
                                          applies: recordingID != nil)
        }
    }

    private func moveHighlight(_ step: Int) {
        let count = rows.count
        guard count > 0 else { highlight = nil; return }
        guard let current = highlight else { highlight = step > 0 ? 0 : count - 1; return }
        highlight = Swift.min(Swift.max(current + step, 0), count - 1)
    }

    @ViewBuilder private func rowView(_ row: PickerRow, highlighted: Bool) -> some View {
        Group {
            switch row {
            case .create(let name):
                Button { create(name) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(DS.Colour.accentText)
                            .frame(width: 16)
                        Text(TagCopy.createRow(name))
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .font(DS.Typo.listBody)
                    .macPickerRow(highlighted: highlighted)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Tags.create)
            case .option(let option, let i):
                optionRow(option, index: i, highlighted: highlighted)
            }
        }
        .frame(height: Self.macRowHeight)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    @ViewBuilder private func optionRow(_ option: TagOption, index i: Int, highlighted: Bool) -> some View {
        let applied = isApplied(option.id)
        let label = HStack(spacing: 8) {
            if recordingID != nil {
                Image(systemName: "checkmark")
                    .font(DS.Typo.listMeta.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .opacity(applied ? 1 : 0)
                    .frame(width: 16)
            }
            Text(option.name)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text("\(option.count)")
                .font(DS.Typo.listMeta.monospacedDigit())
                .foregroundStyle(DS.Colour.tertiary)
        }
        .macPickerRow(highlighted: highlighted)
        optionContainer(option, index: i, label: label)
    }

    #else

    // MARK: iPhone (sheet)

    private var content: some View {
        NavigationStack {
            VStack(spacing: 0) {
                field
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                List {
                    ForEach(rows) { row in
                        switch row {
                        case .create(let name): createRow(name)
                        case .option(let option, let i): optionRow(option, index: i)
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
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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

    private func createRow(_ name: String) -> some View {
        Button { create(name) } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle")
                    .font(DS.Typo.rowTitle)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(width: 22)
                Text(TagCopy.createRow(name))
                    .font(DS.Typo.rowTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Tags.create)
    }

    @ViewBuilder private func optionRow(_ option: TagOption, index i: Int) -> some View {
        let applied = isApplied(option.id)
        let label = HStack(spacing: 12) {
            if recordingID != nil {
                Image(systemName: "checkmark")
                    .font(DS.Typo.rowTitle.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .opacity(applied ? 1 : 0)
                    .frame(width: 22)
            }
            Text(option.name)
                .font(DS.Typo.rowTitle)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
            Spacer(minLength: 8)
            Text("\(option.count)")
                .font(DS.Typo.subheadline.monospacedDigit())
                .foregroundStyle(DS.Colour.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        optionContainer(option, index: i, label: label)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { askDelete(option) } label: {
                    Label("Delete…", systemImage: "trash")
                }
                .accessibilityIdentifier(AX.Tags.optionDelete(i))
                Button { askRename(option) } label: {
                    Label("Rename…", systemImage: "pencil")
                }
                .tint(DS.Colour.secondary)
                .accessibilityIdentifier(AX.Tags.optionRename(i))
            }
    }

    #endif

    // MARK: Shared pieces

    /// The row as a toggle (apply mode) or plain (manage mode), with Rename… and Delete… in its context menu.
    @ViewBuilder private func optionContainer(_ option: TagOption, index i: Int, label: some View) -> some View {
        let countText = option.count == 1 ? "1 recording" : "\(option.count) recordings"
        Group {
            if recordingID != nil {
                Button { toggle(option.id) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(option.name)
                    .accessibilityValue(countText)
                    .accessibilityAddTraits(isApplied(option.id) ? [.isButton, .isSelected] : .isButton)
            } else {
                label
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(option.name)
                    .accessibilityValue(countText)
            }
        }
        .contextMenu {
            Button("Rename…", systemImage: "pencil") { askRename(option) }
                .accessibilityIdentifier(AX.Tags.optionRename(i))
            Button("Delete…", systemImage: "trash", role: .destructive) { askDelete(option) }
                .accessibilityIdentifier(AX.Tags.optionDelete(i))
        }
        .accessibilityActions {
            Button("Rename…") { askRename(option) }
            Button("Delete…") { askDelete(option) }
        }
        .accessibilityIdentifier(AX.Tags.option(i))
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
        } else if recordingID != nil,
                  let exact = model.options.first(where: { Folder.nameKey($0.name) == Folder.nameKey(model.trimmedQuery) }) {
            toggle(exact.id)
            fieldFocused = true
        }
        // Return on an empty field puts the keyboard away (iPhone).
    }

    /// "Create “X”": in apply mode the new tag goes on the recording at once (the store returns the existing tag when
    /// the name was taken meanwhile). The field clears and keeps the focus for the next name.
    private func create(_ name: String) {
        do {
            if let recordingID {
                let id = try env.store.addTag(named: name, toRecording: recordingID)
                appliedOrder = (appliedOrder ?? []).union([id])
            } else {
                _ = try env.store.createTag(name: name)
            }
            query = ""
            feedback += 1
            fieldFocused = true
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    /// Applies or removes the tag at once; with a query typed, the field clears so the next name can be typed.
    private func toggle(_ id: UUID) {
        guard let recordingID, recording != nil else { return }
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

    private func askRename(_ option: TagOption) {
        renameText = option.name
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
        deleting = TagDeletion(id: option.id, name: option.name, count: counts[option.id] ?? 0)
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

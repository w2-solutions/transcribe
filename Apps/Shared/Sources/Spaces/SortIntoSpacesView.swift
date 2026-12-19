import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Sort Into Spaces (space options of 2026-12-18; `spaces.md` "Sort into spaces"): a sheet from Manage Spaces that files
/// the recordings and people made before the spaces existed. Three steps, like a mail room: the pigeonholes first (the
/// spaces it will use, with Edit Spaces… to change them), then the sorting (the person rule, then the summary models in
/// their list order, with Stop), then the check before anything goes out (each pick can be left out; Apply writes them
/// in one save, and Undo puts them back). The rules and words are `SpaceSort`, `SpaceSortJob` and `SpaceSortCopy`.
struct SortIntoSpacesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [VoiceProfile]
    @State private var job: SpaceSortJob?
    @State private var applied: SpaceSortUndo?
    @State private var appliedLine = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let job {
                    content(job)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(SpaceSortCopy.title)
            .inlineNavigationTitle()
            .toolbar { toolbar }
            .macSheetIdentifier(AX.SpaceSort.sheet)
        }
        .accessibilityIdentifier(AX.SpaceSort.sheet)
        .sheetSizing(minWidth: 480, minHeight: 560)
        .interactiveDismissDisabled(isWorking)
        .onAppear { makeJob() }
        .alert(SpacesCopy.couldntSave, isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var isWorking: Bool {
        if case .working = job?.phase { return true }
        return false
    }

    // MARK: Steps

    @ViewBuilder private func content(_ job: SpaceSortJob) -> some View {
        switch job.phase {
        case .ready: spacesStep(job)
        case .working(let done, let total, let model): workingStep(done: done, total: total, model: model)
        case .review: reviewStep(job)
        case .finished: finishedStep(job)
        }
    }

    /// Step 1: the spaces it will use and who is in each, with Edit Spaces… (back to Manage Spaces) and Sort.
    private func spacesStep(_ job: SpaceSortJob) -> some View {
        let members = memberCounts(job.spaces)
        return SpacesPage {
            Text(SpaceSortCopy.backlog(recordings: job.backlogRecordings, people: job.backlogPeople))
                .font(DS.Typo.cardBody)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .staticTextOnMac()
            SectionHeading(SpaceSortCopy.spacesHeading, style: .list)
            ListCard {
                ForEach(Array(job.spaces.enumerated()), id: \.element.id) { i, space in
                    SettingsStateRow(title: space.name, state: Spaces.peopleText(members[space.id] ?? 0),
                                     showsChevron: false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(space.name)
                        .accessibilityValue(Spaces.peopleText(members[space.id] ?? 0))
                        .accessibilityIdentifier(AX.SpaceSort.spaceRow(i))
                }
                SpacesActionRow(title: SpaceSortCopy.editSpaces, systemImage: "slider.horizontal.3",
                                id: AX.SpaceSort.editSpaces) {
                    // Opened from Manage Spaces: closing the sheet is going back to the spaces.
                    dismiss()
                }
            }
            ListFootnote(SpaceSortCopy.spacesNote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SpaceSort.spacesStep)
    }

    private func workingStep(done: Int, total: Int, model: String?) -> some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .frame(maxWidth: 280)
            Text(SpaceSortCopy.progress(done: done, of: total, model: model))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier(AX.SpaceSort.progress)
                .staticTextOnMac()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .glassWash()
        #else
        .screenBackground()
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SpaceSort.working)
    }

    /// Step 3: grouped by space; each person and recording a checkmark row (on = it will be filed).
    private func reviewStep(_ job: SpaceSortJob) -> some View {
        let groups = job.groups
        let slots = Dictionary(profiles.map { ($0.id, $0.colourSlot) }, uniquingKeysWith: { a, _ in a })
        let personIndex = Dictionary(job.people.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let recordingIndex = Dictionary(job.recordings.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return SpacesPage {
            if groups.isEmpty {
                ListCard {
                    SpacesNoteRow(text: SpaceSortCopy.nothingFound, id: AX.SpaceSort.nothing)
                }
            }
            ForEach(groups) { group in
                SectionHeading(group.space.name, style: .list, id: AX.SpaceSort.group(AX.slug(group.space.name)))
                ListCard {
                    ForEach(group.people) { person in
                        SpacePersonRow(name: person.name, slot: slots[person.id] ?? 0,
                                       isOn: job.isIncluded(person: person.id),
                                       id: AX.SpaceSort.person(personIndex[person.id] ?? 0)) {
                            job.setIncluded(person: person.id, !job.isIncluded(person: person.id))
                        }
                    }
                    ForEach(group.recordings) { pick in
                        SortRecordingRow(title: pick.title,
                                         line: SpaceSortCopy.reason(pick.source, personNames: job.personNames),
                                         isOn: job.isIncluded(recording: pick.id),
                                         id: AX.SpaceSort.recording(recordingIndex[pick.id] ?? 0)) {
                            job.setIncluded(recording: pick.id, !job.isIncluded(recording: pick.id))
                        }
                    }
                }
                ListFootnote(SpaceSort.groupLine(group))
            }
            if job.staysCount > 0 {
                SectionHeading(SpaceSortCopy.stays, style: .list)
                ListCard {
                    SpacesNoteRow(text: Spaces.recordingsText(job.staysCount), id: AX.SpaceSort.group("none"))
                }
            }
            if job.noModel {
                ListFootnote(SpaceSortCopy.noModel, id: AX.SpaceSort.modelNote)
            } else if !job.modelsUsed.isEmpty {
                ListFootnote(SpaceSortCopy.modelLine(SpaceSortCopy.names(job.modelsUsed)), id: AX.SpaceSort.modelNote)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SpaceSort.review)
    }

    private func finishedStep(_ job: SpaceSortJob) -> some View {
        SpacesPage {
            ListCard {
                SpacesNoteRow(text: applied == nil && appliedLine.isEmpty ? SpaceSortCopy.nothing : appliedLine,
                              id: AX.SpaceSort.nothing)
                if let undo = applied, !undo.isEmpty {
                    SpacesActionRow(title: SpaceSortCopy.undo, systemImage: "arrow.uturn.backward", id: AX.SpaceSort.undo) {
                        undoSort(undo)
                    }
                }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        switch job?.phase ?? .ready {
        case .ready:
            ToolbarItem(placement: .cancellationAction) {
                Button(SpaceSortCopy.cancel) { dismiss() }
                    .accessibilityIdentifier(AX.SpaceSort.cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SpaceSortCopy.start) { start() }
                    .disabled(!(job?.canStart ?? false))
                    .accessibilityIdentifier(AX.SpaceSort.start)
            }
        case .working:
            ToolbarItem(placement: .cancellationAction) {
                Button(SpaceSortCopy.stop) { job?.stop() }
                    .accessibilityIdentifier(AX.SpaceSort.stop)
            }
        case .review:
            ToolbarItem(placement: .cancellationAction) {
                Button(SpaceSortCopy.cancel) { dismiss() }
                    .accessibilityIdentifier(AX.SpaceSort.cancel)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SpaceSortCopy.apply) { apply() }
                    .disabled(job.map { $0.chosenPeople.isEmpty && $0.chosenRecordings.isEmpty } ?? true)
                    .accessibilityIdentifier(AX.SpaceSort.apply)
            }
        case .finished:
            ToolbarItem(placement: .confirmationAction) {
                Button(SpaceSortCopy.close) { dismiss() }
                    .accessibilityIdentifier(AX.SpaceSort.cancel)
            }
        }
    }

    // MARK: Actions

    private func makeJob() {
        guard job == nil, let store = env.store as? LibraryStore else { return }
        let ranking = env.summaries?.ranking
        job = SpaceSortJob(store: store) {
            (ranking?.readyOwnInOrder() ?? []).map { row in
                SpaceSortJob.Model(name: row.name) { try row.provider.generator() }
            }
        }
    }

    private func start() {
        guard let job else { return }
        Task { await job.start() }
    }

    private func apply() {
        guard let job else { return }
        do {
            let undo = try job.apply()
            applied = undo
            appliedLine = SpaceSortCopy.applied(recordings: undo.recordings.count, people: undo.people.count)
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    private func undoSort(_ undo: SpaceSortUndo) {
        guard let store = env.store as? LibraryStore else { return }
        do {
            try store.undoSpaceSort(undo)
            applied = nil
            appliedLine = SpaceSortCopy.undone
        } catch {
            errorMessage = LibraryErrors.message(for: error)
        }
    }

    /// People per space (saved voices, not "You"), for the first step.
    private func memberCounts(_ spaces: [SpaceItem]) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        let ids = Set(spaces.map(\.id))
        for p in profiles where !p.isMe && !GoneModels.isGone(p) {
            for id in p.tagIDSet where ids.contains(id) { out[id, default: 0] += 1 }
        }
        return out
    }
}

/// A recording in the review: its title, why it goes there ("Karan spoke most"), a checkmark while it will be filed.
private struct SortRecordingRow: View {
    let title: String
    let line: String
    let isOn: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .modifier(SpacesRowTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(2)
                    Text(line)
                        .modifier(SpacesRowLineFont())
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isOn ? DS.Colour.accentText : DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .frame(minHeight: SpacesMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(line)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier(id)
    }
}

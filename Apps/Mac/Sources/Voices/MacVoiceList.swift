import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The middle column for People → Voices (redesign §3.9, as the iPhone's 2.5): saved voices, then the unnamed voices
/// in a collapsed "Unnamed voices · N" group (remembered per Mac), from the shared `VoicesListModel`. Nothing is
/// amber and nothing nags: an unnamed voice is a finished state. Selecting a saved voice shows its profile in the
/// detail column; "Name" opens the name sheet; "Speaker settings" opens Settings at the Recording tab. Once a saved
/// voice carries a tag (V11, `voice-tags.md`), a chip row under the search field filters by tag and the header's
/// toggle groups by tag, as the recordings list does (flat while searching; a selected tag hides the unnamed voices).
struct MacVoiceList: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    @Query private var profiles: [VoiceProfile]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var tagModels: [Tag]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var mergeRequest: MergeRequest?
    /// The selected tag chip (nil: All). Not remembered, as the iPhone's.
    @State private var tagFilter: UUID?

    /// Mac wording, sync-aware.
    private var macCopy: DeviceCopy { DeviceCopy(platform: .mac, syncOn: env.copy.syncOn, macAudio: env.macAudioAvailable) }

    var body: some View {
        let model = VoicesListModel(profiles: profiles, recordings: recordings, platform: .mac)
        let term = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let chipTags = VoiceTagGrouping.chipTags(model.saved, tags: tagModels.filter { !GoneModels.isGone($0) })
        // A chip that went (its last voice untagged, or the tag deleted) reads as All.
        let selected = tagFilter.flatMap { id in chipTags.contains { $0.id == id } ? id : nil }
        let grouped = env.settings.voicesGroupByTag && !chipTags.isEmpty && selected == nil && term.isEmpty
        let searched = term.isEmpty ? model.saved : model.saved.filter { $0.name.lowercased().contains(term) }
        let saved = VoiceTagGrouping.filtered(searched, tagID: selected)
        @Bindable var settings = env.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(count: model.saved.count, showsGroupToggle: !chipTags.isEmpty && selected == nil)
                searchField
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, chipTags.isEmpty ? 8 : 4)
                if !chipTags.isEmpty {
                    // The bar reads the chip that still exists, so All shows selected once a chosen tag went.
                    VoiceTagChipBar(tags: chipTags, selected: Binding(get: { selected }, set: { tagFilter = $0 }),
                                    groupByTag: $settings.voicesGroupByTag, showsGroupToggle: false)
                        .padding(.bottom, 6)
                }

                // After sync (§8.6): two voices with one name, and another device on a different build.
                ForEach(DuplicateVoiceBanner.duplicates(profiles), id: \.newer) { d in
                    DuplicateVoiceBanner(name: d.name) { mergeRequest = MergeRequest(id: d.newer) }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
                if env.sync?.otherDeviceNeedsUpdate == true {
                    UpdateOtherDevicesBanner()
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                if model.saved.isEmpty {
                    Text("No saved voices yet. Name a speaker in any transcript and Transcribe will recognise them next time.")
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier(AX.Voices.emptyState)
                } else if grouped {
                    groupedSaved(saved, chipTags: chipTags)
                        .padding(.horizontal, 8)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(saved) { row in
                            savedRow(row, isSelected: selection.voice == row.id)
                        }
                    }
                    .padding(.horizontal, 8)
                }

                if !model.waiting.isEmpty, selected == nil {
                    unnamedSection(model.waiting)
                        .padding(.horizontal, 8)
                        .padding(.top, 12)
                }

                footer
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
            }
            .padding(.bottom, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Mac.voiceList)
        .screenBackground()
        .sheet(item: $mergeRequest) { request in
            VoiceMergeSheet(profileID: request.id) { mergeRequest = nil }
                .sheetSizing(minWidth: 480, minHeight: 560)
        }
        .onChange(of: profiles.map(\.id)) { _, ids in
            if let id = selection.voice, !ids.contains(id) { selection.voice = nil }
            // Forgotten by sync while its Merge sheet is open: close the sheet.
            if let id = mergeRequest?.id, !ids.contains(id) { mergeRequest = nil }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: env.collapsedVoiceTagSections.set)
        .onChange(of: tagModels.map(\.id)) { _, ids in env.collapsedVoiceTagSections.prune(existing: ids) }
        // A tag chip on the voice profile beside this list ("Show Voices Tagged Work"): select that tag's chip.
        .onChange(of: router.voicesTagRequest, initial: true) { _, id in
            guard let id else { return }
            if tagModels.contains(where: { $0.id == id }) { tagFilter = id }
            router.voicesTagRequest = nil
        }
    }

    /// "Group by tag" (V11): a section per tag a saved voice carries, then "No tag"; a voice with several tags shows in
    /// each. Each section collapses on its own (remembered on this Mac, apart from the recordings' sections).
    private func groupedSaved(_ saved: [SavedVoiceRow], chipTags: [Tag]) -> some View {
        let collapsed = env.collapsedVoiceTagSections
        let sections = VoiceTagGrouping.sections(saved, tags: chipTags)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                let isCollapsed = collapsed.isCollapsed(section.tag?.id)
                VoiceTagSectionHeader(tag: section.tag, count: section.voices.count, isCollapsed: isCollapsed, index: i) {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { collapsed.toggle(section.tag?.id) }
                }
                if !isCollapsed {
                    ForEach(section.voices) { row in
                        savedRow(row, isSelected: selection.voice == row.id)
                    }
                }
            }
        }
    }

    // MARK: Header

    /// "Voices · 3 saved", then the group toggle while a saved voice carries a tag and no tag is selected.
    private func header(count: Int, showsGroupToggle: Bool) -> some View {
        @Bindable var settings = env.settings
        return HStack(alignment: .center, spacing: 8) {
            Text("Voices")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Text(count == 1 ? "1 saved" : "\(count) saved")
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
            Spacer(minLength: 4)
            if showsGroupToggle {
                IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag",
                                 isOn: $settings.voicesGroupByTag, diameter: 24)
                    .help("Group by tag")
                    .accessibilityIdentifier(AX.Voices.groupToggle)
            }
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Mac.listHeader)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField("Search voices", text: $searchText)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .accessibilityIdentifier(AX.Mac.voiceSearch)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
    }

    /// "Unnamed voices · 3", collapsed by default and remembered per Mac (`voices.unnamedExpanded`), last in the list.
    private func unnamedSection(_ waiting: [WaitingVoiceRow]) -> some View {
        @Bindable var settings = env.settings
        return DisclosureGroup(isExpanded: $settings.unnamedVoicesExpanded) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(waiting.enumerated()), id: \.element.id) { i, row in
                    waitingRow(row, index: i)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("Unnamed voices · \(waiting.count)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityIdentifier(AX.Voices.waitingSection)
        }
        .padding(.leading, 12)
        .padding(.trailing, 12)
    }

    /// The privacy sentence (sync-aware) and "Speaker settings".
    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(macCopy.voicesFooter)
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Voices.privacyCard)
            LinkButton("Speaker settings", font: DS.Typo.caption.weight(.semibold)) {
                navigator.tab = .recording
                openSettings()
            }
            .accessibilityHint("Opens Settings at Recording")
            .accessibilityIdentifier(AX.Voices.speakerSettingsLink)
        }
    }

    // MARK: Rows

    private func savedRow(_ row: SavedVoiceRow, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            VoiceAvatar(initial: row.initial, slot: row.slot, diameter: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(row.name)
                        .font(DS.Typo.listTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    if row.isMe { StatusPill("You", compact: true) }
                }
                Text(row.subtitle)
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(row.needsResample ? DS.Colour.warningText : DS.Colour.secondary)
                    // Wraps rather than cutting "named 18 Nov" off beside the voice's bars in the narrow column.
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            MiniBars(peaks: row.bars, color: SpeakerPalette.colour(slot: row.slot).dot, barWidth: 3, spacing: 2, maxHeight: 16)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? DS.Colour.accentFill : Color.clear)
        }
        .contentShape(Rectangle())
        .onTapGesture { selection.voice = row.id }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.name)\(row.isMe ? ", you" : ""). \(row.subtitle)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AX.Voices.profile(AX.slug(row.name)))
    }

    /// The other-device question for a suggested voice ("Karan was named on your iPhone. … Is this Karan?").
    private func askPrompt(_ row: WaitingVoiceRow) -> String? {
        guard row.isSuggested, let r = recordings.first(where: { $0.id == row.recordingID }),
              let id = r.speaker(row.key)?.suggestedProfileID else { return nil }
        return NameSpeakerModel.askPrompt(suggested: profiles.first { $0.id == id }, recordingChannel: r.captureChannel,
                                          copy: macCopy)
    }

    /// "Karan?" for a voice that sounds like a saved one, else "Speaker 2".
    private func displayName(_ row: WaitingVoiceRow) -> String {
        guard row.isSuggested, let r = recordings.first(where: { $0.id == row.recordingID }),
              let id = r.speaker(row.key)?.suggestedProfileID,
              let name = profiles.first(where: { $0.id == id })?.name else { return row.name }
        return "\(name)?"
    }

    private func waitingRow(_ row: WaitingVoiceRow, index i: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            waitingRowMain(row, index: i)
            if let ask = askPrompt(row) {
                Text(ask)
                    .font(DS.Typo.meta)
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 44)
                    .accessibilityIdentifier(AX.Voices.waitingAsk(i))
            }
        }
        .padding(.vertical, 6)
    }

    private func waitingRowMain(_ row: WaitingVoiceRow, index i: Int) -> some View {
        HStack(spacing: 10) {
            VoiceAvatar(initial: "", slot: row.slot, style: .unnamed, diameter: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(row))
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Text("\(row.dateText) · \(Text(row.durationText).font(DS.Typo.monoSmall)) recording")
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            LinkButton("Name", font: DS.Typo.listMeta.weight(.semibold)) {
                router.nameSpeaker(NameSpeakerContext(recordingID: row.recordingID, key: row.key))
            }
            .accessibilityLabel("Name \(displayName(row))")
            .accessibilityIdentifier(AX.Voices.waitingName(i))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Voices.waiting(i))
    }
}

import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Voices (redesign §2.5): the saved voices as plain rows, and the voices nobody has named yet folded away under
/// "Unnamed voices · 3" (collapsed by default, remembered per device), quiet and last: an unnamed voice is a finished
/// state, not a to-do. Then the privacy sentence and the Speaker settings link. Once a saved voice carries a tag
/// (V11, `voice-tags.md`), a chip row filters the saved voices by tag and its toggle groups them by tag, as the
/// Library does; a selected tag hides the unnamed voices, which carry none.
struct VoicesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var profiles: [VoiceProfile]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var tagModels: [Tag]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mergeRequest: MergeRequest?
    /// The selected tag chip (nil: All). Not remembered, as the Library's filter.
    @State private var tagFilter: UUID?

    /// Avatar 40 at a 16 pt inset, then 16 pt to the text: hairlines start under the name.
    private static let avatar: CGFloat = 40
    private static let textInset: CGFloat = 72

    var body: some View {
        let model = VoicesListModel(profiles: profiles, recordings: recordings)
        let chipTags = VoiceTagGrouping.chipTags(model.saved, tags: tagModels.filter { !GoneModels.isGone($0) })
        // A chip that went (its last voice untagged, or the tag deleted) reads as All.
        let selected = tagFilter.flatMap { id in chipTags.contains { $0.id == id } ? id : nil }
        let grouped = env.settings.voicesGroupByTag && !chipTags.isEmpty && selected == nil
        @Bindable var settings = env.settings
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // After sync (§8.6): two voices with one name, and another device on a different build.
                ForEach(DuplicateVoiceBanner.duplicates(profiles), id: \.newer) { d in
                    DuplicateVoiceBanner(name: d.name) { mergeRequest = MergeRequest(id: d.newer) }
                        .padding(.horizontal, DS.Space.screenInset)
                        .padding(.top, 12)
                }
                if env.sync?.otherDeviceNeedsUpdate == true {
                    UpdateOtherDevicesBanner()
                        .padding(.horizontal, DS.Space.screenInset)
                        .padding(.top, 12)
                }

                if model.saved.isEmpty {
                    emptyState.padding(.top, 20)
                } else {
                    if !chipTags.isEmpty {
                        // The bar reads the chip that still exists, so All shows selected once a chosen tag went.
                        VoiceTagChipBar(tags: chipTags, selected: Binding(get: { selected }, set: { tagFilter = $0 }),
                                        groupByTag: $settings.voicesGroupByTag, showsGroupToggle: true)
                            .padding(.top, 12)
                    }
                    if grouped {
                        groupedSaved(model.saved, chipTags: chipTags)
                            .padding(.top, 12)
                    } else {
                        SectionHeader("Saved")
                            .padding(.horizontal, 4)
                            .padding(.top, chipTags.isEmpty ? 20 : 12)
                            .padding(.bottom, 4)
                        HairlineStack(inset: Self.textInset) {
                            ForEach(VoiceTagGrouping.filtered(model.saved, tagID: selected)) { row in savedRow(row) }
                        }
                    }
                }

                if !model.waiting.isEmpty, selected == nil {
                    unnamedSection(model.waiting)
                        .padding(.top, 20)
                }

                footer.padding(.top, 28)
            }
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Voices.screen)
        .navigationTitle("Voices")
        .largeNavigationTitle()
        .screenBackground()
        .sheet(item: $mergeRequest) { request in
            VoiceMergeSheet(profileID: request.id) { mergeRequest = nil }
                .sheetSizing(minWidth: 480, minHeight: 560)
        }
        .animation(reduceMotion ? nil : .snappy, value: env.collapsedVoiceTagSections.set)
        .onChange(of: tagModels.map(\.id)) { _, ids in env.collapsedVoiceTagSections.prune(existing: ids) }
        // A tag chip on a voice profile ("Show voices tagged Work"): select that tag's chip.
        .onChange(of: router.voicesTagRequest, initial: true) { _, id in
            guard let id else { return }
            if tagModels.contains(where: { $0.id == id }) { tagFilter = id }
            router.voicesTagRequest = nil
        }
    }

    // MARK: Grouped by tag

    /// "Group by tag" (V11): a section per tag a saved voice carries, then "No tag"; a voice with several tags shows in
    /// each. Each section collapses on its own (remembered on this device, apart from the Library's sections).
    private func groupedSaved(_ saved: [SavedVoiceRow], chipTags: [Tag]) -> some View {
        let collapsed = env.collapsedVoiceTagSections
        let sections = VoiceTagGrouping.sections(saved, tags: chipTags)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                let isCollapsed = collapsed.isCollapsed(section.tag?.id)
                VoiceTagSectionHeader(tag: section.tag, count: section.voices.count, isCollapsed: isCollapsed, index: i) {
                    withAnimation(reduceMotion ? nil : .snappy) { collapsed.toggle(section.tag?.id) }
                }
                .padding(.top, i == 0 ? 0 : 8)
                if !isCollapsed {
                    HairlineStack(inset: Self.textInset) {
                        ForEach(section.voices) { row in savedRow(row) }
                    }
                }
            }
        }
    }

    /// The other-device question for a suggested voice ("Karan was named on your iPhone. … Is this Karan?").
    private func askPrompt(_ row: WaitingVoiceRow) -> String? {
        guard row.isSuggested, let r = recordings.first(where: { $0.id == row.recordingID }),
              let id = r.speaker(row.key)?.suggestedProfileID else { return nil }
        return NameSpeakerModel.askPrompt(suggested: profiles.first { $0.id == id }, recordingChannel: r.captureChannel,
                                          copy: env.copy)
    }

    /// "Karan?" for a suggested voice, else "Speaker 2".
    private func displayName(_ row: WaitingVoiceRow) -> String {
        guard row.isSuggested, let r = recordings.first(where: { $0.id == row.recordingID }),
              let id = r.speaker(row.key)?.suggestedProfileID,
              let name = profiles.first(where: { $0.id == id })?.name else { return row.name }
        return "\(name)?"
    }

    // MARK: Saved

    private func savedRow(_ row: SavedVoiceRow) -> some View {
        Button { router.path.append(.voice(row.id)) } label: {
            HStack(spacing: 16) {
                VoiceAvatar(initial: row.initial, slot: row.slot, diameter: Self.avatar)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(row.name)
                            .font(DS.Typo.listTitle)
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(1)
                        if row.isMe { StatusPill("You", compact: true) }
                    }
                    Text(row.subtitle)
                        .font(DS.Typo.listBody)
                        .foregroundStyle(row.needsResample ? DS.Colour.warningText : DS.Colour.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize {
                    MiniBars(peaks: row.bars, color: SpeakerPalette.colour(slot: row.slot).dot, barWidth: 3, spacing: 2,
                             maxHeight: 18)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.vertical, 8)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.name)\(row.isMe ? ", you" : ""). \(row.subtitle)")
        .accessibilityHint("Opens the voice profile")
        .accessibilityIdentifier(AX.Voices.profile(AX.slug(row.name)))
    }

    // MARK: Unnamed voices

    @ViewBuilder private func unnamedSection(_ rows: [WaitingVoiceRow]) -> some View {
        @Bindable var settings = env.settings
        let expanded = settings.unnamedVoicesExpanded
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { settings.unnamedVoicesExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Unnamed voices · \(rows.count)")
                        .font(DS.Typo.listMeta.weight(.semibold))
                        .foregroundStyle(DS.Colour.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colour.tertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 20)
                .frame(minHeight: DS.Space.hit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Unnamed voices, \(rows.count)")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Hides the unnamed voices" : "Shows the unnamed voices")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(AX.Voices.waitingSection)

            if expanded {
                HairlineStack(inset: Self.textInset) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        waitingRow(row, index: i)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func waitingRow(_ row: WaitingVoiceRow, index i: Int) -> some View {
        let name = displayName(row)
        // At accessibility text sizes the Name link moves under the row, so the name never breaks mid-word.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 0) {
            layout {
                Button { router.showTranscript(row.recordingID) } label: {
                    HStack(spacing: 16) {
                        VoiceAvatar(initial: "", slot: row.slot, style: .unnamed, diameter: Self.avatar)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name)
                                .font(DS.Typo.listTitle)
                                .foregroundStyle(DS.Colour.ink)
                                .lineLimit(1)
                            Text("\(row.dateText) · \(Text(row.durationText).font(DS.Typo.mono)) recording")
                                .font(DS.Typo.listBody)
                                .foregroundStyle(DS.Colour.secondary)
                                // At accessibility sizes "Name" has its own line, so the date may wrap rather than cut.
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .minimumScaleFactor(0.8)
                                .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(name), \(row.dateText), \(DisplayFormat.spokenDuration(row.duration)) recording")
                .accessibilityHint("Opens the transcript")
                .accessibilityIdentifier(AX.Voices.waiting(i))

                LinkButton("Name", font: DS.Typo.listBody.weight(.semibold)) {
                    router.nameSpeaker(NameSpeakerContext(recordingID: row.recordingID, key: row.key))
                }
                .frame(minHeight: DS.Space.hit)
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? Self.textInset - DS.Space.screenInset : 0)
                .accessibilityLabel("Name \(name)")
                .accessibilityIdentifier(AX.Voices.waitingName(i))
            }
            if let ask = askPrompt(row) {
                Text(ask)
                    .font(DS.Typo.meta)
                    .lineSpacing(2)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.textInset - DS.Space.screenInset)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier(AX.Voices.waitingAsk(i))
            }
        }
        .padding(.horizontal, DS.Space.screenInset)
    }

    // MARK: Footer and empty

    /// The privacy sentence (sync-aware) and the Speaker settings link, as plain text under the list.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(env.copy.voicesFooter)
                .font(DS.Typo.meta)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LinkButton("Speaker settings", systemImage: "chevron.right", font: DS.Typo.meta.weight(.semibold)) {
                openSettings()
            }
            .accessibilityIdentifier(AX.Voices.speakerSettingsLink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Voices.privacyCard)
    }

    private var emptyState: some View {
        Text("No saved voices yet. Name a speaker in any transcript and Transcribe will recognise them next time.")
            .font(DS.Typo.listBody)
            .lineSpacing(2)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .accessibilityIdentifier(AX.Voices.emptyState)
    }

    /// Back to Settings when the user came from there; otherwise push it (the Recording section, with the speaker
    /// switches, is near the top of the iPhone's Settings).
    /// "Speaker settings": on the iPhone the Settings root (back to it when it is already in the stack); on the Mac the
    /// Settings window at its Recording tab (`MacRootView` turns a pushed `settingsPage` into that tab).
    private func openSettings() {
        #if os(macOS)
        router.path.append(.settingsPage(.recording))
        #else
        if let i = router.path.lastIndex(of: .settings) {
            router.path.removeSubrange((i + 1)...)
        } else {
            router.path.append(.settings)
        }
        #endif
    }
}

/// Plain rows on the ground colour with 1 pt hairlines between them, inset from the leading edge.
private struct HairlineStack<Content: View>: View {
    let inset: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1).padding(.leading, inset)
                            .accessibilityHidden(true)
                    }
                    subview
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Plain card whose rows are separated by 1 pt dividers inset from the leading edge.
struct DividedCard<Content: View>: View {
    let dividerInset: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1).padding(.leading, dividerInset)
                            .accessibilityHidden(true)
                    }
                    subview
                }
            }
        }
        .frame(maxWidth: .infinity)
        .cardSurface(padding: EdgeInsets())
    }
}

/// The voice a duplicate-name banner merges away.
struct MergeRequest: Identifiable, Hashable { let id: UUID }

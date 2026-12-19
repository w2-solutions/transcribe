import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One row of the Mac timeline (board A2-Mac; `home-timeline.md` "A row" and "Mac home as built"): the gutter
/// (`TimelineRail`: the time, and under All the space) and the card (`TimelineCard`: no fill, the accent tint while
/// selected; a shared copy outlined and headed "From Sam"). The card holds the title and length, the preview, the
/// people stack and line with the first tag, and the inline ask ("Is this Priya?"). While words are typed the preview
/// gives way to the transcript's excerpt round the match (`home.row.<i>.excerpt`). Every word comes from
/// `TimelineRow`; the live status (processing, waiting, failed, recording) from `LibraryRowStatus` as the old rows.
///
/// A click selects the row (`onOpen`). Right-click: Open, Copy Transcript, Share…, Tags…, Move to Space ▸, Rename…,
/// Delete…; a shared copy: Open, Copy Transcript, Stop Receiving from Sam…. A finished recording drags out as its
/// transcript (`RecordingDragItem`), as the old rows did.
///
/// The row reads the selection itself, so a click redraws two rows, never the timeline.
struct MacTimelineRow: View {
    let row: TimelineRow
    /// Its place in the timeline, counted from 0 across sections: `AX.Home.row(index)`.
    let index: Int
    /// The stored recording of an own row (nil for a shared copy).
    let recording: Recording?
    let tagsByID: [UUID: Folder]
    let spaces: [SpaceItem]
    let keyword: String
    /// The people an own recording is shared with, by label (`SharingAsks.sharedNames`), for its VoiceOver summary
    /// (", shared with Sam"); empty for a shared copy or a recording shared with nobody.
    let sharedWith: [String]
    /// A shared copy's searchable text while words are typed (for its excerpt); nil otherwise.
    let sharedSearch: SearchSharedCopy?
    let actions: MacTimelineActions
    let onOpen: () -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection

    private var sharedKey: (key: String, ownerKey: String)? {
        if case .shared(let item, _) = row.item { return (item.key, item.ownerKey) }
        return nil
    }

    private var isSelected: Bool {
        if let shared = sharedKey {
            return selection.sidebar.sharedOwnerKey == shared.ownerKey && selection.sharedCopy == shared.key
        }
        guard let recording, selection.sidebar.libraryFilter != nil else { return false }
        return selection.recording == recording.id
    }

    private var status: LibraryRowStatus? {
        guard let recording, !GoneModels.isGone(recording) else { return nil }
        return LibraryRowStatus.make(stage: recording.stage, queueReason: recording.queueReason,
                                     hasUnseenResult: recording.hasUnseenResult,
                                     snapshot: env.monitor.snapshot(for: recording.id),
                                     setupFailed: env.models.hasFailed)
    }

    var body: some View {
        if let recording, GoneModels.isGone(recording) {
            // Deleted while the timeline still draws its old rows: every read of a deleted model traps.
            EmptyView()
        } else {
            liveRow
        }
    }

    private var liveRow: some View {
        let selected = isSelected
        // Board Main: no time column. The time, the length and the space are the card's last line.
        return TimelineCard(style: row.item.isShared ? .outlined : .filled, isSelected: selected) {
            cardLines
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        // macOS publishes no value for a role-less container: the tests read the kind from `home.row.<i>.state`.
        .macStateProbe(AX.Home.row(index) + ".state", value: row.kind)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.accessibilitySummary(tagNames: tagNames, sharedWith: sharedWith))
        .accessibilityValue(row.kind)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityAction(named: "Open", onOpen)
        .accessibilityIdentifier(AX.Home.row(index))
        .contextMenu { menu }
        .tint(DS.Colour.ink)
        .modifier(MacRowTagPicker(recordingID: recording?.id))
        .modifier(MacRowDragSource(recording: recording))
    }

    /// With words typed: the transcript's excerpt round the first match (a ready recording's through
    /// `KeywordExcerptCache`, a copy's within one turn), else nil and the row shows its preview. Worked out only for
    /// rows on screen (the timeline is lazy).
    private var excerpt: KeywordExcerpt? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        if let recording {
            guard recording.stage == .ready else { return nil }
            return KeywordExcerptCache.shared.excerpt(for: recording, keyword: term,
                                                      hideFillers: env.settings.removeFillers)
        }
        return sharedSearch?.excerpt(keyword: term)
    }

    private var tagNames: [String] {
        row.tagIDs.compactMap { tagsByID[$0] }.map { $0.title.isEmpty ? $0.displayEmoji : $0.title }
    }

    // MARK: The card

    @ViewBuilder private var cardLines: some View {
        if let sender = row.sender {
            HStack(spacing: 6) {
                PersonDisc(initial: sender.initial, slot: sender.slot, diameter: 18)
                Text(sender.marker)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SpeakerPalette.colour(slot: sender.slot).text)
                    .lineLimit(1)
                if row.isUnseen { UnseenDot(id: AX.Home.rowUnseen(index)) }
            }
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if row.isUnseen, row.sender == nil { UnseenDot(id: AX.Home.rowUnseen(index)) }
            Text(row.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityIdentifier(AX.Home.rowTitle(index))
                .staticTextOnMac()
            Spacer(minLength: 0)
        }
        // Behind the title, not a line of the card: as a line it and its gap added 6 pt under the last one, so a
        // row's words sat 17.5 pt above its lower edge and 13.5 pt under its upper one.
        .background(alignment: .topLeading) { statusProbe }
        if status == .recording {
            HStack(spacing: 6) {
                Circle().fill(DS.Colour.record).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(LibraryRowStatus.recordingText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colour.recordStrong)
            }
        } else if let status, let text = status.text {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(status == .failed ? DS.Colour.warningText : DS.Colour.secondary)
                .lineLimit(1)
        }
        if let excerpt {
            // While searching: the words round the first match, marked, in the preview's place (as Search's results
            // and the old Mac list's rows).
            MarkedText(text: excerpt.text, range: excerpt.matchRange, onSelectedRow: isSelected)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Match: \(excerpt.text)")
                .accessibilityIdentifier(AX.Home.rowExcerpt(index))
                .staticTextOnMac()
        } else if !row.preview.isEmpty {
            Text(row.preview)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Home.rowPreview(index))
                .staticTextOnMac()
        }
        if let pass = livePass {
            passLine(pass)
        } else {
            metaLine
        }
        if let ask = row.ask {
            InlineAskBar(question: ask.question, id: AX.Home.rowAsk(index), noID: AX.Home.rowAskNo(index),
                         yesID: AX.Home.rowAskYes(index),
                         onNo: { actions.answer(ask, .no, env: env) },
                         onYes: { actions.answer(ask, .yes, env: env) })
        }
    }

    /// The AI pass running on this recording ("Picking tags…", `redo-pass.md`), in the people line's place.
    private var livePass: AIPass? {
        guard let recording, let pass = env.summaries?.passes[recording.id], pass.isShown else { return nil }
        return pass
    }

    private func passLine(_ pass: AIPass) -> some View {
        let text = pass.current.map(AIPassCopy.running) ?? AIPassCopy.queued
        return HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .staticTextOnMac()
            Spacer(minLength: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier(AX.Home.rowPass(index))
    }

    /// The people's discs (read as "Karan and Liam"), "4:10 pm · 42 min · Work", and the primary tag at the right.
    private var metaLine: some View {
        HStack(spacing: 6) {
            if !row.people.isEmpty {
                PeopleStack(discs: row.people.enumerated().map { i, p in
                    PeopleStack.Disc(id: "\(i)", initial: p.isNamed ? p.initial : nil, slot: p.slot ?? 0)
                })
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.peopleLine)
                .accessibilityIdentifier(AX.Home.rowPeople(index))
                .staticTextOnMac()
                .help(row.peopleLine)
            }
            timeAndSpace
                .font(.system(size: 12))
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .layoutPriority(1)   // before the gap and the tag, so a short space name is never cut
            Spacer(minLength: 4)
            if let id = row.primaryTagID, let tag = tagsByID[id] {
                HStack(spacing: 4) {
                    TagChip(emoji: tag.displayEmoji, title: tag.title)
                    if row.moreTagCount > 0 {
                        Text("+\(row.moreTagCount)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.Colour.secondary)
                    }
                }
                .fixedSize()   // a long space name gives way, not the tag
                .accessibilityElement(children: .combine)
                .accessibilityLabel(tagNames.joined(separator: ", "))
                .accessibilityIdentifier(AX.Home.rowTags(index))
            }
        }
    }

    /// "4:10 pm · 42 min · Work": whole while it fits; else the space's name cut short, while at least 44 pt of it
    /// show; else without it (in a narrow list it was cut to "· …", which says nothing). Left out, its name stays for
    /// VoiceOver and the tests.
    @ViewBuilder private var timeAndSpace: some View {
        // Not while it is being recorded: the length is not known yet.
        let time = Text(row.duration.isEmpty || status == .recording ? row.time : row.time + " · " + row.duration)
            .monospacedDigit()
        if let space = row.spaceName {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    time.fixedSize()
                    Text(" · ").fixedSize().accessibilityHidden(true)
                    spaceName(space).fixedSize()
                }
                HStack(spacing: 0) {
                    time.fixedSize()
                    Text(" · ").fixedSize().accessibilityHidden(true)
                    spaceName(space)
                        .truncationMode(.tail)
                        .frame(minWidth: 44, idealWidth: 44, maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 0) {
                    time.fixedSize()
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityLabel("Space, \(space)")
                        .accessibilityIdentifier(AX.Home.rowSpace(index))
                }
            }
        } else {
            time.fixedSize()
        }
    }

    private func spaceName(_ space: String) -> some View {
        Text(space)
            .accessibilityLabel("Space, \(space)")
            .accessibilityIdentifier(AX.Home.rowSpace(index))
    }

    /// `home.row.<i>.status`: the old card status (new | ready | processing | waiting | failed | recording) as a
    /// value, for the tests; a shared copy reads new or ready.
    private var statusProbe: some View {
        let value = status?.accessibilityValue ?? (row.isUnseen ? "new" : "ready")
        return Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(status?.text ?? "")
            .accessibilityValue(value)
            .accessibilityIdentifier(AX.Home.rowStatus(index))
    }

    // MARK: The row's menu

    @ViewBuilder private var menu: some View {
        if let shared = sharedKey {
            sharedMenu(key: shared.key, ownerKey: shared.ownerKey)
        } else if let recording, !GoneModels.isGone(recording), recording.stage != .capturing {
            ownMenu(recording)
        }
    }

    @ViewBuilder private func ownMenu(_ recording: Recording) -> some View {
        let hasText = recording.stage == .ready && !recording.noSpeech && recording.transcriptData != nil
        Button("Open", systemImage: "doc.text", action: onOpen)
        if hasText {
            Button(RecordingRowMenuCopy.copyTranscript, systemImage: "doc.on.doc") {
                TranscriptCommands.copy(recording, style: .withSpeakersAndTimes, hideFillers: env.settings.removeFillers)
            }
        }
        if recording.stage == .ready, env.sync?.sharing != nil {
            Button(RecordingRowMenuCopy.share, systemImage: "person.2") {
                actions.shareRequest = ShareRequest(target: .recording(recording.id), title: recording.displayTitle)
            }
        } else if hasText {
            RowExportShareLink(recording: recording, tagsByID: tagsByID, hideFillers: env.settings.removeFillers)
        }
        Button(RecordingRowMenuCopy.tagsPicker, systemImage: "face.smiling") {
            // As ⌘T: the transcript's own "Add tag" picker once the pane shows it. Opened in the same update as the
            // menu closes and the pane swaps, the row's popover lost key status and closed at once (G4).
            let id = recording.id
            if TranscriptCommands.requestTags(recordingID: id) { return }
            selection.showLibraryRecording(id)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                if !TranscriptCommands.requestTags(recordingID: id) { selection.tagPickerRequest = id }
            }
        }
        if !spaces.isEmpty {
            Menu("Move to Space") {
                ForEach(spaces) { space in
                    Toggle(space.name, isOn: Binding(get: { recording.spaceID == space.id },
                                                     set: { if $0 { actions.move(recording.id, to: space.id, env: env) } }))
                }
                Divider()
                Toggle("No Space", isOn: Binding(get: { recording.spaceID == nil },
                                                 set: { if $0 { actions.move(recording.id, to: nil, env: env) } }))
            }
        }
        Button(RecordingRowMenuCopy.rename, systemImage: "pencil") {
            actions.rename(recording, selection: selection)
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { actions.pendingDelete = recording.id }
    }

    @ViewBuilder private func sharedMenu(key: String, ownerKey: String) -> some View {
        let copy = env.sharedWithMe?.copy(key: key)
        let sender = row.sender?.name ?? ""
        Button("Open", systemImage: "doc.text", action: onOpen)
        if let copy, copy.transcriptData != nil {
            Button(RecordingRowMenuCopy.copyTranscript, systemImage: "doc.on.doc") {
                SharedTranscriptCommands.copy(copy, style: .withSpeakersAndTimes, hideFillers: env.settings.removeFillers)
            }
        }
        Divider()
        Button(SharingCopy.stopReceivingFrom(sender), systemImage: "person.crop.circle.badge.minus", role: .destructive) {
            actions.leaving = MacTimelineActions.Leaving(ownerKey: ownerKey, name: sender)
        }
    }
}

/// Tags… on a row (the menu's, or ⌘T with no transcript of it showing): the tag picker hangs off the row.
private struct MacRowTagPicker: ViewModifier {
    let recordingID: UUID?
    @Environment(MacSelection.self) private var selection

    func body(content: Content) -> some View {
        if let id = recordingID {
            content.popover(isPresented: Binding(get: { selection.tagPickerRequest == id },
                                                 set: { if !$0, selection.tagPickerRequest == id { selection.tagPickerRequest = nil } }),
                            arrowEdge: .trailing) {
                TagPicker(mode: .apply(recordingID: id))
            }
        } else {
            content
        }
    }
}

/// A finished recording's row drags out as its transcript with speakers and times (worked out when the drag starts);
/// inside Transcribe it carries the recording's id. A recording being captured does not drag.
private struct MacRowDragSource: ViewModifier {
    let recording: Recording?
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        if let recording, !GoneModels.isGone(recording), recording.stage != .capturing {
            content.draggable(item(recording)) {
                Text(recording.displayTitle)
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
            }
        } else {
            content
        }
    }

    private func item(_ recording: Recording) -> RecordingDragItem {
        guard recording.stage == .ready, let document = recording.transcript else { return RecordingDragItem(id: recording.id) }
        let text = RecordingText.copy(recording, document: document, style: .withSpeakersAndTimes,
                                      hideFillers: env.settings.removeFillers)
        return RecordingDragItem(id: recording.id, text: text)
    }
}

/// "Share…" without sharing (sync off): the transcript as a text file with its header. A view of its own so the
/// transcript is decoded only when the menu is built.
private struct RowExportShareLink: View {
    let recording: Recording
    let tagsByID: [UUID: Folder]
    let hideFillers: Bool

    var body: some View {
        if let data = recording.transcriptData, let document = try? TranscriptDocument.decode(data) {
            let tags = recording.tags(resolvingIn: tagsByID).filter { !$0.isSpace }
            let export = RecordingText.export(recording, document: document, tags: tags, hideFillers: hideFillers)
            ShareLink(item: export, preview: SharePreview(export.fileName)) {
                Label(RecordingRowMenuCopy.share, systemImage: "square.and.arrow.up")
            }
        }
    }
}

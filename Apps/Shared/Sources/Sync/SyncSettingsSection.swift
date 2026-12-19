import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

extension AppEnvironment {
    /// Device wording with the sync and Sync audio switches, always-on (and, on the Mac, the Claude switch, the
    /// updater and Mac audio) applied ("Saved to your voices and synced with iCloud", "Delete from all your devices?",
    /// "This iPhone and your iCloud"). Shared views read their copy here so it follows them.
    var copy: DeviceCopy {
        DeviceCopy(syncOn: sync != nil && settings.syncEnabled, cloudCopyKept: sync?.keepsCloudCopy ?? false, claudeOn: claudeAccessOn,
                   updatesAvailable: updatesAvailable, audioSyncOn: sync != nil && settings.syncEnabled && settings.syncAudio,
                   macAudio: engine.systemAudioAvailable, alwaysOn: settings.alwaysOn,
                   modelsDownloaded: modelsDownloaded, sharingPeople: sync?.sharing?.peopleSharedWithCount ?? 0,
                   sharesAudio: sync?.sharing?.sharesAudio ?? false, receivesShares: sharedWithMe?.hasSenders ?? false,
                   alwaysOnWindow: settings.alwaysOnWindow)
    }

    /// This engine can record Mac audio (the Mac with a capture that supports it; never the iPhone). While false no
    /// source control shows and every recording captures the microphone.
    var macAudioAvailable: Bool { engine.systemAudioAvailable }

    /// What New Recording captures now: the chosen source, or the microphone where Mac audio is not available.
    var recordingSource: CaptureSources { settings.effectiveRecordingSource(systemAudioAvailable: macAudioAvailable) }
}

/// Settings → iCloud (§8.6): the "Sync with iCloud" switch (off by default), the "Sync audio" switch under it (on by
/// default, acting only while sync is on), what syncs, the status lines, Sync Now, Sync Audio Now and Remove iCloud
/// Copy…. (Copy sync log is in Troubleshooting.) Turning the switch off asks whether to keep the iCloud copy (`LeaveSyncDialog`); that dialog and Remove iCloud
/// Copy… first say how many recordings' audio is only in iCloud, and offer Download Audio First.
struct SyncSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var isLeaving = false
    @State private var isConfirmingRemove = false
    @State private var question: SyncQuestion?
    @State private var errorText: String?

    var body: some View {
        if let sync = env.sync {
            redesigned(sync)
        }
    }

    /// Ready recordings here whose audio is only in iCloud: what removing the iCloud copy would lose.
    private func cloudOnlyCount(_ sync: SyncCoordinator) -> Int { sync.audio?.cloudOnlyCount ?? 0 }

    /// Whether Download Audio First would download now (Sync audio on here, sync running and not paused).
    private func downloadAvailability(_ sync: SyncCoordinator) -> AudioDownloadAvailability {
        sync.audio?.downloadAvailability ?? .available
    }

    /// Download Audio First (remove and leave dialogs): fetches every cloud-only recording's audio on any network; the
    /// dialog closes and sync stays on, so the user removes the copy afterwards. Offered only while it can download;
    /// otherwise the message says why (Sync audio off, sync paused).
    @ViewBuilder
    private func downloadAudioFirstButton(_ sync: SyncCoordinator) -> some View {
        if let audio = sync.audio, audio.cloudOnlyCount > 0, audio.downloadAvailability == .available {
            Button(SyncCopy.downloadAudioFirst) { audio.downloadCloudOnlyAudio() }
                .accessibilityIdentifier(AX.Sync.downloadAudioFirst)
        }
    }

    static func symbol(_ status: SyncStatus) -> String {
        switch status {
        case .off: "icloud.slash"
        case .idle: "checkmark.icloud"
        case .joining, .syncing: "arrow.triangle.2.circlepath.icloud"
        case .paused: "exclamationmark.icloud"
        }
    }

    // MARK: Switching

    private func setOn(_ on: Bool, sync: SyncCoordinator) {
        errorText = nil
        if on {
            Task { await sync.enable() }
        } else {
            isLeaving = true
        }
    }

    /// Sync audio flipped: off cancels a transfer in flight (nothing is deleted anywhere); on resumes the backlog.
    private func setAudio(_ on: Bool, sync: SyncCoordinator) {
        env.settings.syncAudio = on
        sync.audio?.settingChanged()
    }

    private func disable(_ sync: SyncCoordinator, removeCloudCopy: Bool) {
        Task {
            do {
                try await sync.disable(removeCloudCopy: removeCloudCopy)
            } catch {
                errorText = removeCloudCopy
                    ? SyncCopy.removeFailed
                    : "Couldn't turn sync off: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - The redesign (board S-iPhone-iCloud, S-Mac-iCloud; `settings-redesign.md` "As built (tranche 2.10)")

extension SyncSettingsSection {
    /// The two switches in one card; the status, audio and review lines with Sync Now and Sync Audio Now (side by side
    /// under them on the iPhone, at the right of their lines on the Mac) in a second; the explanation cut with "More";
    /// Remove iCloud Copy… in a card of its own (on the Mac with what it does). Every control keeps its id.
    fileprivate func redesigned(_ sync: SyncCoordinator) -> some View {
        let on = env.settings.syncEnabled && sync.status != .paused(.zoneRemoved)
        let canRemove = on && sync.status != .paused(.accountChanged) && sync.status != .paused(.noAccount)
        let explanation = SyncCopy.explanation(audio: env.settings.syncAudio, platform: .current,
                                               sharesAudio: env.copy.sharesAudio, receivesShares: env.copy.receivesShares)
        return VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                SettingsListToggle(title: SyncCopy.toggleTitle, isOn: Binding(get: { on }, set: { setOn($0, sync: sync) }),
                                   subtitle: SyncWhatSyncs.masterDetail)
                    .accessibilityIdentifier(AX.Sync.master)
                SettingsListToggle(title: SyncCopy.audioToggleTitle,
                                   isOn: Binding(get: { env.settings.syncAudio }, set: { setAudio($0, sync: sync) }),
                                   isEnabled: on, subtitle: SyncWhatSyncs.audioDetail)
                    .accessibilityIdentifier(AX.Sync.audio)
            }
            .confirmationDialog(SyncCopy.leaveTitle, isPresented: $isLeaving, titleVisibility: .visible) {
                Button(SyncCopy.leaveKeep) { disable(sync, removeCloudCopy: false) }
                    .accessibilityIdentifier(AX.Sync.Leave.keep)
                if canRemove {
                    Button(SyncCopy.leaveRemove, role: .destructive) { disable(sync, removeCloudCopy: true) }
                        .accessibilityIdentifier(AX.Sync.Leave.remove)
                }
                downloadAudioFirstButton(sync)
                Button("Cancel", role: .cancel) {}
                    .accessibilityIdentifier(AX.Sync.Leave.cancel)
            } message: {
                Text(SyncCopy.leaveMessage(cloudOnly: cloudOnlyCount(sync), platform: .current,
                                           availability: downloadAvailability(sync),
                                           sharingPeople: canRemove && isLeaving
                                               ? sync.sharing?.peopleWithCopiesCount() ?? 0 : 0))
            }
            if env.settings.syncEnabled {
                #if os(macOS)
                // No space of its own: the page's spacing sets it from the card above, as on every other pane.
                SectionHeading(SyncWhatSyncs.nowHeading, style: .list)
                macStatusCard(sync, on: on)
                #else
                statusCard(sync, on: on)
                #endif
            }
            whatSyncs
            SettingsListFootnote(SettingsPagesModel.iCloudFootnote(explanation), id: AX.Sync.explanation)
            if let errorText {
                Text(errorText)
                    .modifier(SettingsListSubtitleFont())
                    .foregroundStyle(DS.Colour.destructive)
                    .padding(.horizontal, 4)
            }
            if env.settings.syncEnabled && canRemove {
                ListCard {
                    removeRow
                        .confirmationDialog(SyncCopy.removeTitle, isPresented: $isConfirmingRemove,
                                            titleVisibility: .visible) {
                            Button(SyncCopy.removeConfirm, role: .destructive) { disable(sync, removeCloudCopy: true) }
                                .accessibilityIdentifier(AX.Sync.removeCloudConfirm)
                            downloadAudioFirstButton(sync)
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text(SyncCopy.removeMessage(cloudOnly: cloudOnlyCount(sync), platform: .current,
                                                        availability: downloadAvailability(sync),
                                                        sharingPeople: isConfirmingRemove
                                                            ? sync.sharing?.peopleWithCopiesCount() ?? 0 : 0))
                        }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sync.section)
        .sheet(item: $question) { q in SyncQuestionSheet(question: q) }
    }

    /// "What syncs" (boards P-Set-iCloud and S-Mac-iCloud, glass build of 2026-12-19): what goes through the user's
    /// private iCloud while Sync with iCloud is on, each with a tick; on the Mac, "Stays on this Mac" beside it, each
    /// with a lock. Words on plain cards; shown whether sync is on or off, since it says what the switch would do.
    @ViewBuilder private var whatSyncs: some View {
        #if os(macOS)
        SectionHeading(SyncWhatSyncs.heading, style: .list)
        // The two cards as far apart as the page's cards are from each other (the board's 10).
        HStack(alignment: .top, spacing: SettingsListMetrics.pageSpacing) {
            SyncFactsCard(title: SyncWhatSyncs.syncsTitle, lines: SyncWhatSyncs.syncs, systemImage: "checkmark",
                          tint: DS.Colour.statusOn, note: nil, id: AX.PhoneSettings.whatSyncs)
            SyncFactsCard(title: SyncWhatSyncs.staysTitle, lines: SyncWhatSyncs.stays, systemImage: "lock",
                          tint: DS.Colour.secondary, note: SyncWhatSyncs.staysNote, id: AX.PhoneSettings.staysHere)
        }
        .fixedSize(horizontal: false, vertical: true)
        #else
        SectionHeading(SyncWhatSyncs.heading, style: .list)
            .padding(.top, 6)
        ListCard {
            ForEach(SyncWhatSyncs.phoneRows(audio: env.settings.syncAudio), id: \.title) { row in
                HStack(spacing: SettingsListMetrics.spacing) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colour.statusOn)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    SettingsListRow(row.title, subtitle: row.detail)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.PhoneSettings.whatSyncs)
        #endif
    }

    /// The status lines, the review row and the two pills, in one card.
    private func statusCard(_ sync: SyncCoordinator, on: Bool) -> some View {
        let audio: AudioSync? = on ? sync.audio : nil
        let audioShown = audio.map { env.settings.syncAudio || $0.summary.sharingOnly } ?? false
        let audioNowShown = audioShown && (audio?.summary.wait == .network || audio?.summary.wait == .lowPower)
        return ListCard {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let line = SyncCopy.statusLine(sync.status, now: env.clock.now, heldDeletes: sync.heldDeleteCount,
                                               problem: sync.lastError) ?? ""
                SettingsListStatus(text: line, systemImage: Self.symbol(sync.status),
                                   tint: sync.status.isPaused ? DS.Colour.warningText : DS.Colour.accentText)
                    .accessibilityIdentifier(AX.Sync.status)
            }
            if sync.status == .paused(.quotaFull), let quotaAudio = sync.audio,
               let line = SyncCopy.quotaAudioLine(bytes: quotaAudio.bytesInICloud) {
                SettingsListStatus(text: line, systemImage: "waveform", tint: DS.Colour.secondary, isSecondary: true)
                    .accessibilityIdentifier(AX.Sync.quotaAudio)
            }
            if audioShown, let audio, let line = SyncCopy.audioStatusLine(audio.summary, platform: .current) {
                SettingsListStatus(text: line, systemImage: "waveform", tint: DS.Colour.secondary, isSecondary: true)
                    .accessibilityIdentifier(AX.Sync.audioStatus)
            }
            if let q = SyncQuestion(sync.status) {
                Button { question = q } label: {
                    SettingsListRow(q.reviewTitle, accessory: .chevron, titleColour: DS.Colour.accentText)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Sync.review)
            }
            if on {
                HStack(spacing: 10) {
                    Button { Task { await sync.syncNow() } } label: { Text("Sync Now") }
                        .buttonStyle(SettingsPillButtonStyle())
                        .accessibilityIdentifier(AX.Sync.now)
                    if audioNowShown, let audio {
                        Button { audio.syncAudioNow() } label: { Text(SyncCopy.audioNow) }
                            .buttonStyle(SettingsPillButtonStyle())
                            .accessibilityIdentifier(AX.Sync.audioNow)
                    }
                    #if os(macOS)
                    Spacer(minLength: 0)
                    #endif
                }
                .padding(.vertical, 10)
            }
        }
    }

    /// "Remove iCloud Copy…": on the iPhone the action alone in red; on the Mac (board S-Mac-iCloud) the title with what
    /// it does under it, and the button at the right. The button carries the id; the caller puts the dialog on the row.
    @ViewBuilder private var removeRow: some View {
        #if os(macOS)
        HStack(spacing: SettingsListMetrics.spacing) {
            SettingsListRow(Self.removeButtonTitle, subtitle: Self.removeNote)
            Button(Self.removeButtonTitle) { isConfirmingRemove = true }
                .buttonStyle(SettingsPillButtonStyle(isDestructive: true))
                .accessibilityIdentifier(AX.Sync.removeCloud)
        }
        #else
        Button { isConfirmingRemove = true } label: {
            SettingsListAction(title: Self.removeButtonTitle, role: .destructive)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Sync.removeCloud)
        #endif
    }

    static let removeButtonTitle = "Remove iCloud Copy…"

    #if os(macOS)
    /// Under "Remove iCloud Copy…" on the Mac (board S-Mac-iCloud).
    static let removeNote = "Deletes the copy in iCloud. This Mac keeps its library and its audio."

    /// The Mac's status card (board S-Mac-iCloud): Sync Now at the right of the status line, Sync Audio Now at the
    /// right of the audio line, then the quota line and the review row. Same ids and actions as the iPhone's.
    private func macStatusCard(_ sync: SyncCoordinator, on: Bool) -> some View {
        let audio: AudioSync? = on ? sync.audio : nil
        let audioShown = audio.map { env.settings.syncAudio || $0.summary.sharingOnly } ?? false
        let audioNowShown = audioShown && (audio?.summary.wait == .network || audio?.summary.wait == .lowPower)
        let audioLine: String? = audioShown ? audio.flatMap { SyncCopy.audioStatusLine($0.summary, platform: .current) } : nil
        return ListCard {
            HStack(spacing: SettingsListMetrics.spacing) {
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    let line = SyncCopy.statusLine(sync.status, now: env.clock.now, heldDeletes: sync.heldDeleteCount,
                                                   problem: sync.lastError) ?? ""
                    SettingsListStatus(text: line, systemImage: Self.symbol(sync.status),
                                       tint: sync.status.isPaused ? DS.Colour.warningText : DS.Colour.accentText)
                        .accessibilityIdentifier(AX.Sync.status)
                }
                if on {
                    Button("Sync Now") { Task { await sync.syncNow() } }
                        .buttonStyle(SettingsPillButtonStyle())
                        .accessibilityIdentifier(AX.Sync.now)
                }
            }
            if sync.status == .paused(.quotaFull), let quotaAudio = sync.audio,
               let line = SyncCopy.quotaAudioLine(bytes: quotaAudio.bytesInICloud) {
                SettingsListStatus(text: line, systemImage: "waveform", tint: DS.Colour.secondary, isSecondary: true)
                    .accessibilityIdentifier(AX.Sync.quotaAudio)
            }
            if audioLine != nil || audioNowShown {
                HStack(spacing: SettingsListMetrics.spacing) {
                    if let audioLine {
                        SettingsListStatus(text: audioLine, systemImage: "waveform", tint: DS.Colour.secondary,
                                           isSecondary: true)
                            .accessibilityIdentifier(AX.Sync.audioStatus)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if audioNowShown, let audio {
                        Button(SyncCopy.audioNow) { audio.syncAudioNow() }
                            .buttonStyle(SettingsPillButtonStyle())
                            .accessibilityIdentifier(AX.Sync.audioNow)
                    }
                }
            }
            if let q = SyncQuestion(sync.status) {
                Button { question = q } label: {
                    SettingsListRow(q.reviewTitle, accessory: .chevron, titleColour: DS.Colour.accentText)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Sync.review)
            }
        }
    }
    #endif

}

/// The words of "What syncs" on Settings → iCloud (glass build of 2026-12-19; boards P-Set-iCloud, S-Mac-iCloud). Each
/// line restates a product rule of `CLAUDE.md` ("Sync is optional…", "Audio syncs as a compressed copy…", "Voices are
/// matched per microphone…"); change one only with the rule.
enum SyncWhatSyncs {
    #if os(macOS)
    static let heading = "What syncs, and what never does"
    static let masterDetail = "Your recordings and the people you’ve named, on all your devices, through your private iCloud."
    static let audioDetail = "A compressed copy, about 15 MB an hour, so a recording plays on your other devices."
    #else
    static let heading = "What syncs"
    static let masterDetail = "Through your private iCloud, to your other devices"
    static let audioDetail = "A compressed copy, about 15 MB an hour"
    #endif
    static let nowHeading = "Now"

    static let syncsTitle = "Syncs through your private iCloud"
    static let syncs = [
        "Transcripts, speaker labels and sections",
        "Summaries and automatic titles",
        "Tags, spaces and who you share with",
        "People you’ve named, with their voice samples",
        "Audio, on Wi-Fi or Ethernet only, while Sync audio is on",
        "The dictation word list and your model list",
    ]
    static let staysTitle = "Stays on this Mac"
    static let stays = [
        "Speech processing: every device does its own",
        "What you dictate, and its audio",
        "The Always-on last hour, until you save it",
        "Shortcuts, Record From and model server addresses",
    ]
    static let staysNote = "A voice learned on another device is asked about first (“Is this Karan?”) until you confirm it here."

    struct Row { let title: String; let detail: String }

    /// The iPhone's three rows; the Audio row only while this iPhone's Sync audio is on.
    static func phoneRows(audio: Bool) -> [Row] {
        var rows = [
            Row(title: "Transcripts, summaries and titles", detail: "With speaker labels, tags and spaces"),
            Row(title: "People and their voice profiles", detail: "A voice learned elsewhere is asked about first"),
        ]
        if audio {
            rows.append(Row(title: "Audio", detail: "On Wi-Fi. The last 30 days download by themselves"))
        }
        return rows
    }
}

#if os(macOS)
/// One of the two cards of "What syncs, and what never does" on the Mac: a title, then lines led by a small symbol,
/// then an optional note. A plain card; one VoiceOver element per line.
private struct SyncFactsCard: View {
    let title: String
    let lines: [String]
    let systemImage: String
    let tint: Color
    let note: String?
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surfaceCard(radius: DS.Radius.list)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}
#endif

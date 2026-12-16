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
                   sharesAudio: sync?.sharing?.sharesAudio ?? false, receivesShares: sharedWithMe?.hasSenders ?? false)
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
    /// The two switches in one card; the status, audio and review lines with Sync Now and Sync Audio Now side by side
    /// in a second; the explanation cut with "More"; Remove iCloud Copy… alone in a red card. Same controls, ids,
    /// dialogs and strings as `content(_:)`.
    fileprivate func redesigned(_ sync: SyncCoordinator) -> some View {
        let on = env.settings.syncEnabled && sync.status != .paused(.zoneRemoved)
        let canRemove = on && sync.status != .paused(.accountChanged) && sync.status != .paused(.noAccount)
        let explanation = SyncCopy.explanation(audio: env.settings.syncAudio, platform: .current,
                                               sharesAudio: env.copy.sharesAudio, receivesShares: env.copy.receivesShares)
        return VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                SettingsListToggle(title: SyncCopy.toggleTitle, isOn: Binding(get: { on }, set: { setOn($0, sync: sync) }))
                    .accessibilityIdentifier(AX.Sync.master)
                SettingsListToggle(title: SyncCopy.audioToggleTitle,
                                   isOn: Binding(get: { env.settings.syncAudio }, set: { setAudio($0, sync: sync) }),
                                   isEnabled: on)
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
                statusCard(sync, on: on)
            }
            SettingsListFootnote(SettingsPagesModel.iCloudFootnote(explanation), id: AX.Sync.explanation)
            if let errorText {
                Text(errorText)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.destructive)
                    .padding(.horizontal, 4)
            }
            if env.settings.syncEnabled && canRemove {
                ListCard {
                    Button { isConfirmingRemove = true } label: {
                        SettingsListAction(title: "Remove iCloud Copy…", role: .destructive)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Sync.removeCloud)
                    .confirmationDialog(SyncCopy.removeTitle, isPresented: $isConfirmingRemove, titleVisibility: .visible) {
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
}

import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

extension AppEnvironment {
    /// Where this recording's audio is (§3.5 "State for views"): audio sync's answer, which reads its `revision` so a
    /// view that asks redraws when a file lands; without audio sync (no transport), here or not.
    func audioState(_ recording: Recording) -> RecordingAudioState {
        sync?.audio?.state(of: recording)
            ?? .withoutAudioSync(hasLocalFile: store.hasLocalAudio(recording), channel: recording.captureChannel)
    }
}

/// A transcript whose audio is not on this device (not in iCloud, not downloaded yet, or not syncing here): the
/// transcript's bottom slot in place of the player (redesign §2.3.5), a glass rounded rectangle. It says where the
/// audio is and what happens next ("Audio is in iCloud (14 MB). It downloads on Wi-Fi."), shows a download's
/// progress, and offers Download Now or Try Again when audio sync can act (`DeviceCopy.audioBanner`, strings
/// unchanged). The player takes the slot when the file lands.
struct AudioBanner: View {
    let state: RecordingAudioState
    let recordingID: UUID

    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if let copy = env.copy.audioBanner(state) {
            AudioBannerContent(copy: copy, symbol: symbol, progress: progress) {
                env.sync?.audio?.downloadNow(recordingID)
            }
        }
    }

    /// A download in flight (0 to 1, nil while it has not reported yet): the bar under the words.
    private var progress: Double?? {
        if case .downloading(let fraction) = state { return .some(fraction) }
        return .none
    }

    /// iCloud while the audio is (or may be) there; the recording device's symbol while it is only there.
    private var symbol: String {
        switch state {
        case .local, .checking, .inICloud, .syncAudioOffHere(inICloud: true, _): "icloud"
        case .downloading: "icloud.and.arrow.down"
        case .failed: "exclamationmark.icloud"
        case .needsUpdate: "arrow.down.app"
        case .notInICloud(let channel), .syncAudioOffHere(inICloud: false, let channel), .syncOffHere(let channel):
            Self.symbol(channel)
        }
    }

    /// The symbol of the device a recording (or a voice sample) was heard on, from its capture channel.
    static func symbol(_ channel: String?) -> String {
        switch DevicePlatform(channel: channel) {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        case nil: "waveform.slash"
        }
    }
}

/// The audio banner's look (redesign §2.3.5), shared by a recording's `AudioBanner` and a shared copy's
/// `SharedAudioBanner`: a glass rounded rectangle with the symbol, the words (`transcript.audioElsewhere`), a download's
/// progress bar (`progress` is `.some` while downloading, its fraction nil before the first report) and the one button
/// that helps (Download Now or Try Again), which calls `onAction`.
struct AudioBannerContent: View {
    let copy: AudioBannerCopy
    let symbol: String
    var progress: Double?? = .none
    let onAction: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(copy.text)
                        .font(DS.Typo.callout14)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(copy.text)
                        .accessibilityValue(copy.text)
                        .accessibilityIdentifier(AX.Transcript.audioElsewhere)
                    if case .some(let fraction) = progress {
                        let percent = Int(((fraction ?? 0) * 100).rounded())
                        ProgressView(value: fraction ?? 0)
                            .progressViewStyle(.linear)
                            .tint(DS.Colour.accent)
                            .accessibilityLabel("Download progress")
                            .accessibilityValue("\(percent)%")
                            .accessibilityIdentifier(AX.Transcript.audioBannerProgress)
                    }
                }
            }
            if let action = copy.action {
                Button(action: onAction) {
                    Text(action.title)
                        .font(DS.Typo.callout14.weight(.semibold))
                        .foregroundStyle(DS.Colour.onInk)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(Capsule(style: .continuous).fill(DS.Colour.ink))
                        .contentShape(Capsule())
                        .frame(minHeight: DS.Space.hit)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 36 : 0)
                .accessibilityIdentifier(AX.Transcript.audioBannerAction)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// A shared copy's audio banner (`sharing-ui.md` "Player"): where the copy's audio is (`DeviceCopy.sharedAudioBanner`,
/// no "sync paused": receiving needs no sync switch), with Download Now or Try Again calling the recipient's
/// `downloadNow`, which takes any network.
struct SharedAudioBanner: View {
    let state: SharedAudioState
    let copyKey: String

    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if let copy = env.copy.sharedAudioBanner(state) {
            AudioBannerContent(copy: copy, symbol: symbol, progress: progress) {
                env.sharedWithMe?.downloadNow(copyKey: copyKey)
            }
        }
    }

    private var progress: Double?? {
        if case .downloading(let fraction) = state { return .some(fraction) }
        return .none
    }

    private var symbol: String {
        switch state {
        case .downloading: "icloud.and.arrow.down"
        case .failed: "exclamationmark.icloud"
        case .needsUpdate: "arrow.down.app"
        case .none, .local, .notArrived, .inICloud: "icloud"
        }
    }
}

/// "Audio now syncs with iCloud" (decision 24): shown once at the top of the Library to a device that already synced
/// before this version, while it has audio to upload or download. Turn Off turns Sync audio off on this device; OK
/// keeps it on. Compact (redesign §2.1, about 76 pt): the title, one or two lines of detail, and two small buttons,
/// on a quiet fill rather than a card.
struct AudioIntroCard: View {
    let audio: AudioSync

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let summary = audio.summary
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(SyncCopy.audioIntroTitle)
                    .font(DS.Typo.listMeta.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(SyncCopy.audioIntroBody(uploads: summary.uploadsLeft, bytes: summary.uploadBytesLeft, platform: .current))
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                smallButton(SyncCopy.audioIntroTurnOff, prominent: false) { audio.dismissIntro(turnOff: true) }
                    .accessibilityLabel("Turn off Sync audio")
                    .accessibilityIdentifier(AX.Sync.audioIntroTurnOff)
                smallButton(SyncCopy.audioIntroOK, prominent: true) { audio.dismissIntro(turnOff: false) }
                    .accessibilityIdentifier(AX.Sync.audioIntroOK)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DS.Colour.neutralFill))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SyncCopy.audioIntroTitle)
        .accessibilityIdentifier(AX.Sync.audioIntro)
    }

    private func smallButton(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typo.callout14.weight(.semibold))
                .foregroundStyle(prominent ? DS.Colour.onInk : DS.Colour.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background(Capsule(style: .continuous).fill(prominent ? DS.Colour.ink : DS.Colour.neutralFill))
                .contentShape(Capsule())
                .frame(minHeight: DS.Space.hit)
        }
        .buttonStyle(.plain)
    }
}

/// "Karan appears twice. Merge?" (D13): two saved voices share a name after sync. Never merged automatically; Merge
/// opens the existing merge sheet for the newer one.
struct DuplicateVoiceBanner: View {
    let name: String
    let onMerge: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                BannerIcon(systemImage: "person.2.badge.gearshape", tint: DS.Colour.warningText, fill: DS.Colour.neutralFill)
                Text(SyncCopy.duplicateTitle(name))
                    .font(.headline)
                    .tracking(-0.2)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(SyncCopy.duplicateMessage)
                .scaledFont(size: 14, relativeTo: .subheadline)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
            InkPillButton("Merge…", action: onMerge)
                .fixedSize()
                .accessibilityLabel("Merge the two voices called \(name)")
                .accessibilityIdentifier(AX.Voices.duplicateBannerMerge)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16), radius: DS.Radius.banner)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SyncCopy.duplicateTitle(name))
        .accessibilityIdentifier(AX.Voices.duplicateBanner)
    }

    /// Names shared by more than one saved voice (case-insensitive), with the voice to merge away: the newer one.
    static func duplicates(_ profiles: [VoiceProfile]) -> [(name: String, newer: UUID)] {
        let groups = Dictionary(grouping: profiles) { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }
        return groups.values.filter { $0.count > 1 }.compactMap { group in
            let sorted = group.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            guard let newer = sorted.last else { return nil }
            return (sorted[0].name, newer.id)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// "Update Transcribe on your other devices" (D17): a fetched record came from a build with another voice model or a
/// newer record format.
struct UpdateOtherDevicesBanner: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            BannerIcon(systemImage: "arrow.down.app", tint: DS.Colour.accentText, fill: DS.Colour.accentFill)
            Text(SyncCopy.updateOtherDevices)
                .scaledFont(size: 14, relativeTo: .subheadline)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardSurface(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 16), radius: DS.Radius.banner)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Voices.updateBanner)
    }
}

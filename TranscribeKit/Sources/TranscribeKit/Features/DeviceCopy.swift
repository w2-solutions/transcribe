import Foundation
import TranscribeCore

/// The kind of device the app runs on, for user-facing wording ("this iPhone", "this Mac").
public enum DevicePlatform: String, Sendable, Codable, CaseIterable {
    case iPhone, iPad, mac

    /// The platform this build runs on. `swift test` runs on a Mac host, where this is `.mac`, so tests that check
    /// iPhone wording pass `.iPhone` explicitly.
    public static let current: DevicePlatform = {
        #if os(macOS)
        .mac
        #else
        .iPhone
        #endif
    }()

    /// "iPhone", "iPad" or "Mac".
    public var noun: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
    }

    /// The platform of a capture channel ("iphone", "ipad", "mac"); nil for anything else.
    public init?(channel: String?) {
        switch channel {
        case "iphone": self = .iPhone
        case "ipad": self = .iPad
        case "mac": self = .mac
        default: return nil
        }
    }
}

/// Every user-facing string that names the device or a touch gesture. Shared code never spells out "iPhone"
/// itself: it asks this type, so the Mac app says "this Mac" and "Click", and sync can change the privacy wording.
public struct DeviceCopy: Sendable, Equatable {
    public var platform: DevicePlatform
    public var syncOn: Bool
    /// Sync is off but an iCloud copy was kept ("Keep the iCloud Copy"): transcripts and voices synced earlier are still
    /// in iCloud and on the other devices. Ignored while sync is on.
    public var cloudCopyKept: Bool
    /// Mac only: "Let Claude read transcripts" is on, so no privacy line may claim that nothing is shared (D20).
    public var claudeOn: Bool
    /// Mac only: the Sparkle updater runs in this build, so the privacy wording says the app contacts w2solutions.ai
    /// for updates. Ignored on the iPhone.
    public var updatesAvailable: Bool
    /// Mac only: this Mac can record Mac audio (calls and other apps' sound), so the privacy wording and the Voices
    /// footer say so. Ignored on the iPhone, which records the microphone only.
    public var macAudio: Bool
    /// Sync and this device's "Sync audio" are both on, so audio moves through iCloud too. Always false while sync is
    /// off (the switch acts only while sync is on).
    public var audioSyncOn: Bool
    /// Always-on listening is on on this device (`settings.alwaysOn`): the built-in microphone stays on and the last hour
    /// of sound is kept, so no privacy line may say the app listens only while recording.
    public var alwaysOn: Bool
    /// Mac only: how long always-on keeps sound ("Keep sound for", `settings.alwaysOnWindow`; issue #109), so the
    /// always-on sentence never says the last hour where this Mac keeps a day or 7 days. The iPhone keeps an hour.
    public var alwaysOnWindow: AlwaysOnWindow
    /// iPhone only: this build's speech models are not files in the app but a download from Apple (the asset pack,
    /// `.claude/rules/iphone-models-pack.md`), so no line may say that nothing is downloaded. Ignored on the Mac.
    public var modelsDownloaded: Bool
    /// How many people this account shares recordings with (`ShareOwnerCoordinator.peopleSharedWithCount`): each gets a
    /// copy on their own devices, so no privacy line may say nothing is shared. Counted while sync is on or an iCloud
    /// copy was kept (sharing needs sync; shares stay while a copy is kept); 0 otherwise.
    public var sharingPeople: Int
    /// Some recording is shared at the audio level (`ShareOwnerCoordinator.sharesAudio`): its audio goes through iCloud
    /// to those people even with Sync audio off. Only counted with `sharingPeople`.
    public var sharesAudio: Bool
    /// Someone shares recordings with this account (`SharedWithMeCoordinator.hasSenders`): the privacy wording says
    /// they are kept apart and download through iCloud.
    public var receivesShares: Bool

    public init(platform: DevicePlatform = .current, syncOn: Bool = false, cloudCopyKept: Bool = false, claudeOn: Bool = false,
                updatesAvailable: Bool = false, audioSyncOn: Bool = false, macAudio: Bool = false, alwaysOn: Bool = false,
                modelsDownloaded: Bool = false, sharingPeople: Int = 0, sharesAudio: Bool = false,
                receivesShares: Bool = false, alwaysOnWindow: AlwaysOnWindow = .hour) {
        self.platform = platform
        self.syncOn = syncOn
        self.cloudCopyKept = cloudCopyKept && !syncOn
        self.claudeOn = claudeOn
        self.updatesAvailable = updatesAvailable
        self.macAudio = macAudio
        self.audioSyncOn = audioSyncOn && syncOn
        self.alwaysOn = alwaysOn
        self.alwaysOnWindow = platform == .mac ? alwaysOnWindow : .hour
        self.modelsDownloaded = modelsDownloaded
        self.sharingPeople = syncOn || self.cloudCopyKept ? max(0, sharingPeople) : 0
        self.sharesAudio = sharesAudio && self.sharingPeople > 0
        self.receivesShares = receivesShares
    }

    private var noun: String { platform.noun }
    private var isMac: Bool { platform == .mac }

    // MARK: Package strings

    /// Processing panel, while running.
    public var processingDefault: String {
        isMac ? "This happens on your Mac. You can keep working." : "This happens on your \(noun). You can leave and come back."
    }

    /// Processing panel, while the speech models are not ready.
    public var processingModels: String {
        "Transcribe is getting ready on this \(noun). This recording is processed as soon as setup finishes."
    }

    /// Processing panel, when setup failed while this recording waits for it (the panel shows Try again).
    public var processingModelsFailed: String {
        "Transcribe couldn't get ready on this \(noun), so this recording is still waiting. \(isMac ? "Click" : "Tap") Try again to finish setup."
    }

    /// Processing panel's leave button. On iPhone it goes back to the list, and a recording waiting for setup is not
    /// processed in the background (setup itself carries on only for a short while there), so it says where it goes
    /// rather than promising background work. On the Mac it folds the panel away and processing carries on.
    public func processingLeaveButton(waitingForSetup: Bool) -> String {
        waitingForSetup && !isMac ? "Back to Home" : "Continue in background"
    }

    // MARK: Setup (the speech models getting ready after an install or update)

    /// Setup card and Speech models screen: the headline while setting up.
    public var setupHeadline: String { "Getting ready on this \(noun)" }

    /// The headline once setup has finished (shown briefly before the card goes).
    public var setupReadyHeadline: String { "Ready on this \(noun)" }

    /// Why setup is happening.
    public var setupOnce: String { "This happens once after installing or updating." }

    /// What the user can do meanwhile.
    public var setupRecordNow: String { "You can record now. Recordings are processed when setup finishes." }

    /// Under the bar on a first install, when this device has no times of its own yet (never a time left). No
    /// number: an iPhone 15 takes about 20 s, other iPhones and the Mac have not been measured.
    public var setupTypicalTime: String { "This can take a little while." }

    /// While setup runs on the iPhone. True with and without Background Inference (`TranscribeBackgroundInference`):
    /// with it, setup carries on for iOS's short allowance (about 27 s) after the user leaves and finishes the rest on
    /// return; without it, it pauses once the step running then ends. Either way it may pause, and it finishes when
    /// the app is opened again. Nil on the Mac, which never pauses it.
    public var setupKeepOpen: String? {
        isMac ? nil : "If you leave Transcribe, setup may pause after a short while. It finishes when you come back."
    }

    /// Recordings made during setup wait for it.
    public func setupWaiting(count: Int) -> String {
        count == 1 ? "1 recording will be processed when setup finishes."
            : "\(count) recordings will be processed when setup finishes."
    }

    /// Setup paused while the app is in the background (iPhone).
    public var setupPaused: String { "Paused while Transcribe is in the background. It carries on when you open it." }

    /// Back after leaving the app mid-setup.
    public var setupResumed: String { "Carrying on where it left off." }

    /// Name sheet: the help under "Remember this voice".
    public func rememberHelp(who: String) -> String {
        syncOn
            ? "Saved to your voices and synced with iCloud. Used to label \(who) automatically next time."
            : "Saved on this \(noun) only. Used to label \(who) automatically next time."
    }

    /// Voices list and voice profile: a profile whose embedding model changed.
    public var needsSample: String { "Needs a new sample on this \(noun)" }

    /// Library card preview of the recording still being captured.
    public var capturingPreview: String { "\(isMac ? "Click" : "Tap") to go back to the recording." }

    // MARK: App strings

    /// The privacy note under the Voices list.
    public var voicesFooter: String {
        let callAudio = hasMacAudio
        if syncOn {
            return callAudio
                ? "Voice profiles sync with iCloud. Each device learns how a voice sounds through its own microphone, and this Mac also learns how voices sound through call audio."
                : "Voice profiles sync with iCloud. Each device learns how a voice sounds through its own microphone."
        }
        if cloudCopyKept { return "Not syncing. Voice profiles synced earlier remain in your iCloud until you remove them." }
        if callAudio { return "Voice profiles are stored on this Mac only, including how voices sound through call audio." }
        return isMac
            ? "Voice profiles are stored on this Mac only."
            : "Voice profiles never leave this \(noun). Each device learns voices from its own microphone."
    }

    /// The Mac records Mac audio here (`macAudio` on a Mac).
    private var hasMacAudio: Bool { macAudio && isMac }

    /// The Mac sidebar's footer.
    public var sidebarFooter: String {
        if syncOn { return claudeOn ? "On-device · synced with iCloud · AI apps can read" : "Transcribed on-device · synced with iCloud" }
        if cloudCopyKept {
            return claudeOn ? "Not syncing · a copy remains in iCloud · AI apps can read" : "Not syncing. A copy remains in your iCloud."
        }
        return claudeOn ? "On-device. AI apps can read transcripts and summaries." : "On-device. Nothing is uploaded."
    }

    /// Asking about a voice that was named on another device.
    public func askFromOtherDevice(name: String, other: DevicePlatform) -> String {
        "\(name) was named on your \(other.noun). Each microphone hears a voice a little differently, so Transcribe asks once here. Is this \(name)?"
    }

    /// The transcript's audio banner (audio sync §1.3): where the recording's audio is and what happens next, with the
    /// one button that can help. Nil when the audio is here.
    public func audioBanner(_ state: RecordingAudioState) -> AudioBannerCopy? {
        switch state {
        case .local:
            return nil
        case .checking:
            return AudioBannerCopy(text: "Checking iCloud for the audio…")
        case .downloading(let fraction):
            guard let fraction else { return AudioBannerCopy(text: "Downloading audio…") }
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
            return AudioBannerCopy(text: "Downloading audio… \(percent)%")
        case .inICloud(let bytes, let wait):
            let size = AudioCopy.size(bytes)
            switch wait {
            case .queued:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)) and downloads shortly.", action: .downloadNow)
            case .network:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)). It downloads on \(unmeteredNetwork).",
                                       action: .downloadNow)
            case .lowPower:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)). It downloads when Low Power Mode is off.",
                                       action: .downloadNow)
            case .lowStorage:
                return AudioBannerCopy(text: "There isn't enough storage on this \(noun) to download the audio (\(size)).",
                                       action: .tryAgain)
            case .syncPaused:
                return AudioBannerCopy(text: "Audio is in iCloud (\(size)). It downloads when iCloud sync resumes.")
            }
        case .failed:
            return AudioBannerCopy(text: "Couldn't download the audio. Check your connection and try again.", action: .tryAgain)
        case .notInICloud(let channel):
            return AudioBannerCopy(text: notInICloud(channel: channel))
        case .syncAudioOffHere(inICloud: true, _):
            return AudioBannerCopy(text: "Audio is in iCloud. Turn on Sync audio in Settings to play it here.")
        case .syncAudioOffHere(inICloud: false, let channel):
            return AudioBannerCopy(text: "Audio is on \(recordedOn(channel)). Sync audio is off on this \(noun).")
        case .syncOffHere(let channel):
            return AudioBannerCopy(text: "Audio is on \(recordedOn(channel)). Sync is off on this \(noun).")
        case .needsUpdate:
            return AudioBannerCopy(text: "Update Transcribe to play this audio.")
        }
    }

    /// The network automatic transfers wait for on this device: "Wi-Fi", or "Wi-Fi or Ethernet" on the Mac.
    private var unmeteredNetwork: String { isMac ? "Wi-Fi or Ethernet" : "Wi-Fi" }

    /// The device that recorded a recording (its capture `channel`): "your iPhone", "your other Mac" when it was
    /// another device of this kind, and "the device that recorded it" when the channel is unknown.
    private func recordedOn(_ channel: String?) -> String {
        guard let other = DevicePlatform(channel: channel) else { return "the device that recorded it" }
        return other == platform ? "your other \(other.noun)" : "your \(other.noun)"
    }

    /// `.notInICloud`: the audio is still on the recording device, and when that device uploads it. An iPhone or iPad
    /// uploads only on Wi-Fi; the Mac's network is not named.
    private func notInICloud(channel: String?) -> String {
        guard let other = DevicePlatform(channel: channel) else {
            return "Audio is on the device that recorded it and isn't in iCloud yet."
        }
        let wifi = other == .mac ? "" : ", on Wi-Fi,"
        if other == platform {
            return "Audio is on your other \(other.noun) and isn't in iCloud yet. It uploads when Transcribe is open there\(wifi) with Sync audio on."
        }
        return "Audio is on your \(other.noun) and isn't in iCloud yet. It uploads when Transcribe is open on your \(other.noun)\(wifi) with Sync audio on."
    }

    /// A voice sample whose clip is in a recording whose audio is not on this device and not known to be in iCloud
    /// (not uploaded yet, or not syncing here), in the place of its waveform; `channel` is the recording's: "Audio is on your iPad", "Audio is on your other Mac" when it was another device of
    /// this kind, and "Audio is on another device" when the channel is unknown.
    public func sampleAudioElsewhere(channel: String?) -> String {
        guard let other = DevicePlatform(channel: channel) else { return "Audio is on another device" }
        return other == platform ? "Audio is on your other \(other.noun)" : "Audio is on your \(other.noun)"
    }

    // MARK: Summaries

    /// Another device as the summary wording names it: "your other Mac" when it is of this device's kind, else "your
    /// iPhone".
    private func yourOther(_ other: DevicePlatform) -> String {
        other == platform ? "your other \(other.noun)" : "your \(other.noun)"
    }

    /// Another device as the summary wording names it: the list's label (D19) when it has one, else "your other Mac"
    /// when it is of this device's kind, else "your iPhone".
    private func device(_ info: DeviceInfo) -> String { info.label ?? yourOther(info.platform) }

    /// The text with its first letter in capitals ("your Mac" → "Your Mac").
    private func capitalised(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// The Summary section's line while another device or a higher row makes the summary, or none can
    /// (`SummaryWait`, `model-providers.md` §8 "Wording elsewhere"). The model is named as the list names it, never
    /// capitalised ("qwen3:14b", "Apple's model"), the device by its label. `now` is the app's clock; "last active" is
    /// relative to it ("2 hours ago", "yesterday") and left out when the device's clock ran ahead of this one. `.here`
    /// (never shown: this device then reports its own hold) reads as the in-line hold.
    public func summaryWait(_ wait: SummaryWait, now: Date, locale: Locale = .current) -> String {
        switch wait {
        case .here:
            return SummaryCopy(platform: platform).hold(.inLine)
        case .elsewhere(let info, let model, _):
            return "\(model) on \(device(info)) will make this summary soon."
        case .working(let info, _):
            return capitalised("\(device(info)) is making this summary.")
        case .waitingHigher(let info, let model, let until):
            let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
            let place = info.map(device) ?? "this \(noun)"
            return "Waiting up to \(SummaryCopy.waitDuration(minutes)) for \(model) on \(place) before using the next model that's ready."
        case .notOpen(let info, let model):
            let start = "\(model) on \(device(info)) will make this summary when Transcribe is open there"
            guard info.activeAt < now else { return start + "." }
            let f = RelativeDateTimeFormatter()
            f.locale = locale
            f.dateTimeStyle = .named
            f.unitsStyle = .full
            return start + "; last active \(f.localizedString(for: info.activeAt, relativeTo: now))."
        case .offElsewhere(let info):
            return "Summaries are off on \(device(info)). Turn them on in Transcribe's Settings there."
        case .aiOffElsewhere(let info):
            return capitalised(device(info)) + " can make the summary once Apple Intelligence is turned on there."
        case .preparingElsewhere(let info):
            return "Apple Intelligence is still getting ready on \(device(info)). The summary is made when it's done."
        case .needsSync:
            return "This \(noun) can't make summaries. Turn on Sync with iCloud to get them from a Mac or iPhone that can."
        case .noModel:
            return "No model is ready to make this summary. Summaries start when one is."
        }
    }

    /// The provenance line under an expanded summary (`model-providers.md` §8): "Made by qwen3:14b on this Mac." when
    /// `device` is this device's id (`selfDeviceID`, the derived device id), "… on your other Mac." for another device of
    /// this kind, "… on your iPhone." otherwise (its `channel`, or its list label when given), "… on another device."
    /// for a channel this build does not know; then " Check important details in the transcript." Without a model
    /// (a provider this build does not know) it reads "Made on this Mac.".
    public func summaryMadeOn(device: UUID, channel: String, selfDeviceID: UUID?, model: String? = nil,
                              label: String? = nil) -> String {
        summaryMadeBy(device: device, channel: channel, selfDeviceID: selfDeviceID, model: model, label: label)
            + SummaryCopy.checkDetails
    }

    /// Where a summary was made, as the provenance names it: "this Mac" for this device, else its list label when
    /// given, "your other Mac" for another device of this kind, "your iPhone" for another kind, "another device" for a
    /// channel this build does not know.
    public func summaryPlace(device: UUID, channel: String, selfDeviceID: UUID?, label: String? = nil) -> String {
        if device == selfDeviceID { return "this \(noun)" }
        if let label { return label }
        if let other = DevicePlatform(channel: channel) { return yourOther(other) }
        return "another device"
    }

    /// The provenance as a sentence, for VoiceOver and the old line: "Made by qwen3:14b on this Mac.", or "Made on
    /// this Mac." without a model (a provider this build does not know).
    public func summaryMadeBy(device: UUID, channel: String, selfDeviceID: UUID?, model: String? = nil,
                              label: String? = nil) -> String {
        let place = summaryPlace(device: device, channel: channel, selfDeviceID: selfDeviceID, label: label)
        return model.map { "Made by \($0) on \(place)." } ?? "Made on \(place)."
    }

    /// The Summary section's provenance line (Liam, 2026-12-11), shown with every ready summary, collapsed too: the
    /// exact model and the place, "qwen3:14b · this Mac", "Apple's model · your iPhone"; "Made on your Mac" without a
    /// model.
    public func summaryProvenance(device: UUID, channel: String, selfDeviceID: UUID?, model: String? = nil,
                                  label: String? = nil) -> String {
        let place = summaryPlace(device: device, channel: channel, selfDeviceID: selfDeviceID, label: label)
        return model.map { SummaryCopy.provenance(model: $0, place: place) } ?? "Made on \(place)"
    }

    /// A shared transcript's provenance line: the recipient's own summary as `summaryProvenance` says it; the sender's
    /// ("Apple's model · Sam's Mac") names the sender's device kind from its channel, since the sender's device id is
    /// never sent ("Sam's device" for a channel this build does not know).
    public func sharedSummaryProvenance(_ by: RecordingSummary.Provenance, sender: String?,
                                        selfDeviceID: UUID?) -> (line: String, spoken: String) {
        let model = Self.madeByModel(by)
        guard let sender else {
            return (summaryProvenance(device: by.device, channel: by.channel, selfDeviceID: selfDeviceID, model: model),
                    summaryMadeBy(device: by.device, channel: by.channel, selfDeviceID: selfDeviceID, model: model))
        }
        let place = "\(sender)'s \(DevicePlatform(channel: by.channel)?.noun ?? "device")"
        return (model.map { SummaryCopy.provenance(model: $0, place: place) } ?? "Made on \(place)",
                model.map { "Made by \($0) on \(place)." } ?? "Made on \(place).")
    }

    /// The model a summary's `by` names, as the model list names it: "Apple's model" for Apple's (or the fake engine's),
    /// the model id for a model server's, "Claude Opus 5.5" for Claude's; nil for a provider this build does not know.
    public static func madeByModel(_ by: RecordingSummary.Provenance) -> String? {
        switch LanguageProviderKind(rawValue: by.provider) {
        case .apple?, .fake?: ModelList.displayModel(.apple)
        case .localServer?: by.model.isEmpty ? nil : by.model
        case .remoteAPI?: by.model.isEmpty ? nil : ClaudeModels.displayName(by.model)
        case nil: nil
        }
    }

    /// Settings → Acknowledgements, first line.
    public var attributionsIntro: String { "Transcribe runs these models and libraries on your \(noun)." }

    /// Settings → Privacy row value.
    public var privacyValue: String {
        if sharingPeople > 0 { return "This \(noun), your iCloud and people you share with" }
        if audioSyncOn || cloudCopyKept { return "This \(noun) and your iCloud" }
        return syncOn || claudeOn ? "Audio on this \(noun) only" : "On this \(noun) only"
    }

    /// The update sentence of the privacy explanation (Mac with the updater only). It always comes before a branch's
    /// closing absolute ("shares nothing else", "never shared"), never after it.
    private var updateLine: String {
        updatesAvailable && isMac
            ? " Transcribe contacts w2solutions.ai only to check for updates and download them, and sends no recordings, transcripts or names."
            : ""
    }

    /// The Mac audio sentence of the privacy explanation (a Mac that records Mac audio). Like `updateLine`, it always
    /// comes before a branch's closing absolute, right after the branch's first statement.
    private var macAudioLine: String {
        guard hasMacAudio else { return "" }
        // The recording's audio file holds the Mac audio mixed in, so it syncs whenever Sync audio does.
        return audioSyncOn
            ? " When you record Mac audio, the sound of calls and other apps is recorded too and syncs with the recording's audio."
            : " When you record Mac audio, the sound of calls and other apps is recorded too and stays on this Mac."
    }

    /// The always-on sentence of the privacy explanation (always-on on). Like `macAudioLine`, it comes right after the
    /// branch's first statement (after the Mac audio sentence), before any closing absolute. Keep going counts as saving.
    private var alwaysOnLine: String {
        guard alwaysOn else { return "" }
        let kept = AlwaysOnCopy.windowNoun(alwaysOnWindow)
        return " With always-on, the built-in microphone stays on and the last \(kept) of sound \(alwaysOnWindow == .week ? "are" : "is") kept on this \(noun) only. Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it. Unsaved sound is never transcribed, synced or shared; what you save, including what Keep going saves, becomes a normal recording."
    }

    /// The summaries sentence of the privacy explanation, in every branch, right after the always-on sentence and before
    /// any closing statement: summaries, automatic titles and chat answers are made on a device, and chats are not kept.
    private var summaryLine: String {
        " Summaries, automatic titles and chat answers are made on-device; chats are never saved."
    }

    /// The sharing sentence of the privacy explanation (`sharing-ui.md` "Wording"), right after the always-on sentence:
    /// who gets copies, and, while sync is off with the iCloud copy kept, that earlier shares stay.
    private var sharingLine: String {
        guard sharingPeople > 0 else { return "" }
        let people = sharingPeople == 1 ? "1 person" : "\(sharingPeople) people"
        let line = " You share some recordings with \(people): each gets a copy on their own devices through iCloud. Stopping removes those copies, but they may keep what they've already seen or copied."
        if cloudCopyKept {
            return line + " Recordings you shared earlier stay with those people until you stop sharing or remove the iCloud copy."
        }
        // With Sync audio off the base sentence says new audio stays on this device: not for audio-level shares.
        return sharesAudio && !audioSyncOn
            ? line + " Recordings you share with their audio send it through your iCloud too, even with Sync audio off."
            : line
    }

    /// The receiving sentence of the privacy explanation, after the sharing sentence.
    private var receivingLine: String {
        guard receivesShares else { return "" }
        let line = " Recordings others share with you are kept apart from your own; they download through iCloud."
        return claudeOn ? line + " AI apps can read them too." : line
    }

    /// The first statement of the privacy explanation while nothing syncs and no iCloud copy was kept.
    private var localOnly: String { "Audio, transcripts, summaries and voice profiles are stored only on this \(noun)." }

    /// Settings → Privacy explanation.
    public var privacyDetail: String {
        let claudeLine = " AI apps on this Mac can read your transcripts, summaries, tags and speaker names, and what they read is sent to the companies behind them."
        if syncOn {
            let base = (audioSyncOn
                ? "Audio, transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud. Speech is processed on each device."
                : "Transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud. With Sync audio off, new audio stays on this \(noun); any audio synced earlier stays in your private iCloud until you remove it. Speech is processed on each device.")
                + macAudioLine + alwaysOnLine + sharingLine + receivingLine + summaryLine
            if claudeOn { return base + claudeLine + updateLine + " Transcribe shares nothing else." }
            if isMac {
                return base + updateLine + (sharingPeople > 0 ? " Nothing else is shared." : " Nothing is shared with anyone else.")
            }
            // The iPhone cannot see the Mac's switch, and synced transcripts can be read there.
            return base + " If you let AI apps read transcripts on your Mac, synced transcripts and summaries can be read there too."
        }
        if cloudCopyKept {
            return "Sync is off. Transcripts, summaries, speaker labels, tags, voice profiles and any audio synced earlier remain in your private iCloud and on your other devices until you remove them."
                + macAudioLine + alwaysOnLine + sharingLine + receivingLine + summaryLine + (claudeOn ? claudeLine : "")
                + updateLine
        }
        if claudeOn {
            return localOnly + macAudioLine + alwaysOnLine + receivingLine + summaryLine + claudeLine
                + updateLine
                + " Audio and voice samples are never shared."
        }
        return localOnly + macAudioLine + alwaysOnLine + receivingLine + summaryLine + updateLine
            + " Voice profiles are never synced or shared."
    }

    /// The line under the Voices title.
    public var voicesIntro: String {
        syncOn ? "People Transcribe can recognise. Synced with your iCloud."
            : cloudCopyKept ? "People Transcribe can recognise. Not syncing; a copy remains in your iCloud."
            : "People Transcribe can recognise. Stored only on this device."
    }

    /// Speech models screen, intro. On a Mac that updates itself the models do arrive over the network, inside an app
    /// update, so it says that instead of "Nothing is downloaded". An iPhone build whose models are an asset pack
    /// downloads them from Apple, once, and says so.
    public var modelsIntro: String {
        if modelsDownloaded && !isMac {
            return "These download once from Apple, with Transcribe or the first time it opens. After that, speech and speakers are processed on this \(noun), even offline. They download again only when the models change."
        }
        return updatesAvailable && isMac
            ? "These come with Transcribe. Speech and speakers are processed on this Mac, even offline. They are never downloaded on their own; they change only with an app update."
            : "These come with Transcribe. Speech and speakers are processed on this \(noun), even offline. Nothing is downloaded."
    }

    /// Speech models screen, ready status.
    public var modelsReady: String { "Ready. Everything runs on this \(noun), even offline." }

    /// Recording stopped because storage ran out.
    public var lowStorageStop: String { "Recording stopped — \(noun) storage is almost full" }

    /// Processing panel footnote.
    public var nothingLeaves: String { syncOn || claudeOn ? "Processed on this \(noun)" : "Nothing leaves this \(noun)" }

    /// Microphone denied sheet. While audio syncs, audio synced earlier is still in iCloud, or a recording is shared
    /// with its audio (a tag rule shares new recordings too; final review), it does not claim that audio stays here.
    public var micDeniedBody: String {
        audioSyncOn || cloudCopyKept || sharesAudio
            ? "Transcribe needs the microphone to record. Speech is processed on this \(noun)."
            : "Transcribe needs the microphone to record. Audio stays on this \(noun)."
    }

    /// Delete confirmation title on a transcript.
    public var deleteTranscriptTitle: String { syncOn ? "Delete from all your devices?" : "Delete this recording?" }

    /// Delete confirmation on a transcript.
    public var deleteTranscriptMessage: String {
        syncOn
            ? "The transcript and its audio are removed from all your devices and from iCloud. Saved voices are kept."
            : "The audio and transcript are removed from this \(noun). Saved voices are kept."
    }

    /// Delete confirmation title in the Library.
    public var deleteRecordingTitle: String { syncOn ? "Delete from all your devices?" : "Delete recording?" }

    /// Delete confirmation in the Library.
    public var deleteRecordingMessage: String {
        syncOn
            ? "The transcript and its audio are removed from all your devices and from iCloud."
            : "The audio and transcript are removed from this \(noun)."
    }

    /// "Forget Karan?" confirmation.
    public func forgetVoiceMessage(_ name: String) -> String {
        syncOn ? "\(name) is forgotten on all your devices. Past transcripts keep the name." : "Past transcripts keep the name."
    }

    /// Library empty state.
    public var libraryEmptyHint: String {
        isMac
            ? "Click the record button or press ⌘N to record a conversation. Speakers are separated when you stop."
            : "Tap the record button to record a conversation. Speakers are separated when you stop."
    }

    /// A tag filter that matches no recording. A recording can have many tags, so this says how to add one, not move
    /// anything; it names no gesture, since the tag picker opens from several places on both platforms.
    public func emptyTag(_ name: String) -> String {
        "Nothing tagged \(name) yet. Add tags from a recording's menu or its transcript."
    }

    /// Voice profile with no recordings.
    public var notInAnyRecording: String { syncOn ? "Not in any recording yet." : "Not in any recording on this \(noun) yet." }
}

/// The transcript's audio banner: its text and its one button, if any.
public struct AudioBannerCopy: Equatable, Sendable {
    public var text: String
    public var action: AudioBannerAction?

    public init(text: String, action: AudioBannerAction? = nil) {
        self.text = text
        self.action = action
    }
}

/// The audio banner's button. Both download the recording's audio now, on any network (`AudioSync.downloadNow`).
public enum AudioBannerAction: String, Sendable {
    case downloadNow, tryAgain

    public var title: String {
        switch self {
        case .downloadNow: "Download Now"
        case .tryAgain: "Try Again"
        }
    }
}

/// Wording shared by the audio banner and the iCloud settings.
public enum AudioCopy {
    /// A transfer size: "under 1 MB", "14 MB" (whole megabytes, rounded) below 1 GB, then "1.7 GB" (one decimal, always
    /// a full stop). Decimal units, as iCloud storage is shown.
    public static func size(_ bytes: Int64) -> String {
        if bytes < 1_000_000 { return "under 1 MB" }
        if bytes < 1_000_000_000 { return "\(Int((Double(bytes) / 1e6).rounded())) MB" }
        return String(format: "%.1f GB", Double(bytes) / 1e9)
    }
}

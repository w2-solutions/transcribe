import Foundation
import os
import TranscribeCore

/// Shared audio downloads (`sharing.md` "Audio download"): one at a time, of copies at the audio level whose `xa.` is
/// in iCloud and not here. Automatic downloads follow `AudioPolicy` (the Mac everything, the iPhone the last 30 days;
/// Wi-Fi or Ethernet only, not in Low Power Mode, room on the disk; not while recording or processing; the iPhone in
/// front only), and back off per copy with `AudioPolicy.backoff`. Download Now runs on any network. On the iPhone no
/// download starts out of the front, Download Now included (as audio sync's `mayStartLoop`): one in flight when the app
/// leaves holds a short background task, and an asked one waits, still asked, for the front. Each file is fetched
/// by id with its scalars into `SharedIncoming/`, checked against `sha256` and size by the transport, then moved to
/// `SharedAudio/<derived>.m4a` and saved on the copy; one that ends between the move and the save is deleted at the next
/// launch (`SharingStore.launchCleanUp`).
extension SharedWithMeCoordinator {
    /// Download Now: the copy's audio on any network, first in line.
    public func downloadNow(copyKey: String) {
        if !askedDownloads.contains(copyKey) { askedDownloads.append(copyKey) }
        audioFailures[copyKey] = nil
        audioRetryAt[copyKey] = nil
        pumpDownloads()
    }

    /// The shared transcript of a copy was opened: its audio downloads by itself, on the usual networks, whatever
    /// its age (the iPhone's 30-day window holds only for copies not opened; as audio sync's `transcriptOpened`).
    /// Kept for the launch.
    public func transcriptOpened(copyKey: String) {
        openedCopies.insert(copyKey)
        pumpDownloads()
    }

    /// Where a copy's audio is, for the shared transcript's player and banner (`SharedAudioState`): reads `revision`
    /// and the download in flight, so a view that asks redraws when a download moves or lands. `.none` for a copy that
    /// is gone or another pair's. Why an automatic download waits (which reads the free space) is worked out only
    /// when the banner says it: never while the file is here or a download runs.
    public func audioState(copyKey: String) -> SharedAudioState {
        _ = revision
        guard let c = copy(key: copyKey) else { return .none }
        let file = c.audioFileName.map { paths.sharedAudioURL(fileName: $0) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let progress = downloadProgress[copyKey], failed = audioFailures[copyKey] != nil
        let waits = c.level == .audio && file == nil && progress == nil && c.audioInCloud && !failed
        return SharedAudioState.make(level: c.level, audioInCloud: c.audioInCloud, bytes: c.audioBytes, file: file,
                                     format: c.audioFormat, progress: progress, failed: failed,
                                     wait: waits ? automaticWait(for: c) : .network)
    }

    /// The file a copy's audio is played from once downloaded (`SharingStore.audioFileName(copyKey:)`), whether or not
    /// it is here: the views compare it with the player's loaded file.
    public func audioURL(copyKey: String) -> URL {
        paths.sharedAudioURL(fileName: SharingStore.audioFileName(copyKey: copyKey))
    }

    /// Why a copy's audio does not download by itself now: the network, then Low Power Mode, then room on this
    /// device. The iPhone's 30-day window never shows here: the banner is read only on the copy's open transcript,
    /// and an opened copy downloads whatever its age (`transcriptOpened`).
    func automaticWait(for c: SharedCopy) -> SharedAudioState.Wait {
        switch AudioPolicy.automaticWait(network: conditions.network, lowPower: conditions.lowPowerMode) {
        case .lowPower?: return .lowPower
        case .some: return .network
        case nil: break
        }
        let free = conditions.freeBytes(at: paths.sharedAudioDirectory, opportunistic: true)
        return AudioPolicy.hasRoom(free: free, bytes: c.audioBytes, userInitiated: false) ? .network : .room
    }

    /// Starts the download loop if it is not running; while it runs, it looks again after.
    public func pumpDownloads() {
        guard downloadTask == nil else { downloadAgain = true; return }
        downloadAgain = false
        downloadStoppedForBackground = false
        downloadTask = Task { [weak self] in
            await self?.downloadLoop()
            guard let self else { return }
            self.downloadTask = nil
            self.endBackgroundTime()
            if self.downloadAgain { self.pumpDownloads() }
        }
    }

    /// The iPhone left the front with a download in flight: it holds a short background task, and is cancelled when
    /// that ends. The Mac always counts as in front.
    func holdDownloadInBackground() {
        guard platform != .mac, downloadTask != nil, let background, backgroundToken == nil else { return }
        Task { [weak self] in
            let granted = await background.beginShortTask(name: "Shared audio", onExpire: {
                Task { @MainActor in self?.backgroundTimeEnded() }
            })
            guard let self else { return }
            if self.downloadTask != nil, self.backgroundToken == nil {
                self.backgroundToken = granted
            } else if let granted {
                await background.end(granted, success: true)
            }
        }
    }

    /// The short background time ended: the download in flight is cancelled (no failure; it runs again in front).
    func backgroundTimeEnded() {
        backgroundToken = nil
        guard let task = downloadTask, !inFront else { return }
        log.notice("shared audio: stopped, the background time ended")
        downloadStoppedForBackground = true
        task.cancel()
    }

    func endBackgroundTime() {
        guard let token = backgroundToken, let background else { return }
        backgroundToken = nil
        Task { await background.end(token, success: true) }
    }

    /// The copy's audio is expected here and is not: audio level, in iCloud, a known sha256, no file.
    func needsAudio(_ c: SharedCopy) -> Bool {
        c.level == .audio && c.audioInCloud && c.audioFileName == nil && c.audioSHA256 != nil && !c.newerFormat
    }

    /// Why automatic downloads wait now; nil when one may start.
    var automaticDownloadWait: String? {
        if isBusy() { return "busy" }
        if platform != .mac, !isInFront() { return "not in front" }
        if let wait = AudioPolicy.automaticWait(network: conditions.network, lowPower: conditions.lowPowerMode) {
            return String(describing: wait)
        }
        return nil
    }

    func downloadLoop() async {
        var tried = Set<String>()
        while !Task.isCancelled, let (key, byHand) = nextDownload(excluding: tried) {
            tried.insert(key)
            await download(key, userInitiated: byHand)
        }
    }

    /// The next copy to download: Download Now first, then (only while automatic downloads may run) the copies whose
    /// transcript was opened, then the visible pair's copies newest first, within the platform's window (an opened one
    /// whatever its age) and past their backoff. None on the iPhone out of the front: nothing would hold background
    /// time for it (Download Now stays asked for the front).
    func nextDownload(excluding tried: Set<String>) -> (String, Bool)? {
        if platform != .mac, !isInFront() {
            if !askedDownloads.isEmpty || copies().contains(where: needsAudio) {
                log.notice("shared audio waits: not in front")
            }
            return nil
        }
        for key in askedDownloads where !tried.contains(key) {
            if let c = copy(key: key), needsAudio(c) { return (key, true) }
            askedDownloads.removeAll { $0 == key }
        }
        if let wait = automaticDownloadWait {
            if copies().contains(where: needsAudio) { log.notice("shared audio waits: \(wait, privacy: .public)") }
            return nil
        }
        let now = clock.now
        let candidates = copies().filter { needsAudio($0) && !tried.contains($0.key) }
        for c in candidates where openedCopies.contains(c.key) {
            if let retry = audioRetryAt[c.key], retry > now { continue }
            return (c.key, false)
        }
        for c in candidates {
            guard AudioPolicy.autoDownloads(platform: platform, createdAt: c.createdAt, now: now) else { continue }
            if let retry = audioRetryAt[c.key], retry > now { continue }
            return (c.key, false)
        }
        return nil
    }

    func download(_ key: String, userInitiated: Bool) async {
        guard let c = copy(key: key), let scope,
              let sender = try? sharingStore.sender(scope, ownerKey: c.ownerKey, zoneName: c.zoneName),
              let zone = try? zoneID(of: sender) else { return }
        let id = c.recordingID, expected = c.audioSHA256, bytes = c.audioBytes
        let fileName = SharingStore.audioFileName(copyKey: key)
        let free = conditions.freeBytes(at: paths.sharedAudioDirectory, opportunistic: !userInitiated)
        guard AudioPolicy.hasRoom(free: free, bytes: bytes, userInitiated: userInitiated) else {
            log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public) skipped: storage low")
            askedDownloads.removeAll { $0 == key }
            return
        }
        let incoming = paths.sharedIncomingDirectory.appendingPathComponent("\(UUID().uuidString).m4a", isDirectory: false)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: incoming) }
        downloadProgress[key] = 0
        let result: SharedAudioDownload
        do {
            try fm.createDirectory(at: paths.sharedIncomingDirectory, withIntermediateDirectories: true)
            result = try await transport.downloadSharedAudio(
                zone, recordingID: id, to: incoming,
                options: AudioTransferOptions(userInitiated: userInitiated, allowsMetered: userInitiated, expectedBytes: bytes),
                progress: { [weak self] p in Task { @MainActor in self?.setDownloadProgress(p, key: key) } })
        } catch {
            downloadProgress[key] = nil
            let e = (error as? ShareTransportError) ?? .other(code: (error as NSError).code)
            // Cancelled (the background time ended, or a relaunch): no failure and no backoff; Download Now stays asked.
            if downloadStoppedForBackground || e == .cancelled || Task.isCancelled {
                log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): cancelled; again later")
                revision += 1
                return
            }
            askedDownloads.removeAll { $0 == key }
            log.error("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public) failed: \(String(describing: e), privacy: .public)")
            let failures = (audioFailures[key] ?? 0) + 1
            audioFailures[key] = failures
            audioRetryAt[key] = clock.now.addingTimeInterval(AudioPolicy.backoffDelay(failures: failures))
            // A zone or record gone: the next fetch sees why (and removes only on a server signal).
            if e == .zoneMissing || e == .notFound { requestFetch() }
            revision += 1
            return
        }
        downloadProgress[key] = nil
        // The copy may have gone, dropped below audio, or got new audio while the file came: then it is not saved.
        guard let now = copy(key: key), now.audioFileName == nil, now.level == .audio, now.audioSHA256 == expected,
              result.sha256 == expected else {
            log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): changed while downloading; not kept")
            revision += 1
            return
        }
        let destination = paths.sharedAudioURL(fileName: fileName)
        do {
            try fm.createDirectory(at: paths.sharedAudioDirectory, withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: incoming, to: destination)
            try sharingStore.inOneSave {
                now.audioFileName = fileName
                if now.audioBytes != result.bytes { now.audioBytes = result.bytes }
                if now.audioFormat != result.format { now.audioFormat = result.format }
                now.updatedAt = clock.now
            }
        } catch {
            log.error("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): saving failed")
            return
        }
        askedDownloads.removeAll { $0 == key }
        audioFailures[key] = nil
        audioRetryAt[key] = nil
        log.notice("shared audio \(zone.logName, privacy: .public)/xa.\(id, privacy: .public): \(String(format: "%.1f MB", Double(result.bytes) / 1_000_000), privacy: .public)")
        revision += 1
    }

    func setDownloadProgress(_ p: Double, key: String) {
        guard downloadProgress[key] != nil else { return }
        downloadProgress[key] = p
    }
}

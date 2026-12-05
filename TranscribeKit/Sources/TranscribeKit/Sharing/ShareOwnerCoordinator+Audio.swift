import Foundation
import os
import TranscribeCore

/// Shared audio (`sharing.md` "Per person P", step 7): for each recording shared at the audio level whose `xr.` copy is
/// in the zone, a second copy of its audio as `xa.<id>`: the local WAV encoded to AAC, or a downloaded `.m4a` as it is.
/// One transfer at a time, never beside an audio sync transfer, gated as audio uploads are (not while recording or
/// processing, in front on the iPhone, on Wi-Fi or Ethernet and not in Low Power Mode, room for the encode).
/// Create-only: a record already there is adopted. An owner device without the audio uploads nothing; one that has it
/// does.
extension ShareOwnerCoordinator {
    /// Why shared audio waits now; nil when an upload may start.
    var audioWait: String? {
        if sync?.audio?.isTransferring == true { return "audio sync transferring" }
        if isBusy() { return "busy" }
        if dependencies.platform != .mac, !isInFront() { return "not in front" }
        let conditions = dependencies.conditions
        if let wait = AudioPolicy.automaticWait(network: conditions.network, lowPower: conditions.lowPowerMode) {
            return String(describing: wait)
        }
        return nil
    }

    func uploadAudio(_ projections: [ShareZoneProjection], scope: SharingScope, isLocal: (UUID) -> Bool,
                     epoch e: Int) async {
        for projection in projections {
            let zone = projection.zoneName
            for id in projection.audioRecordingIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard alive(e) else { return }
                if let until = (try? sharingStore.ownedZone(scope, zoneName: zone))?.quotaBlockedUntil, until > clock.now {
                    break
                }
                let held = copies(scope, zone)
                guard let copy = held[ShareRecordName.recording(id).name], !copy.tombstone else { continue }
                let existing = held[ShareRecordName.audio(id).name]
                if let existing, !existing.tombstone { continue }   // create-only: it is there
                if let retry = audioRetryAt[id], retry > clock.now { continue }
                if let wait = audioWait {
                    log.notice("share audio waits: \(wait, privacy: .public)")
                    return
                }
                guard let r = try? store.recording(id), r.stage == .ready, store.hasLocalAudio(r) else { continue }
                // Removed (not by this device's user) and wanted again: contested, within the per-launch cap.
                if existing?.tombstone == true, !isLocal(id), !admitContested(scope, zone: zone, name: .audio(id), target: "audio") {
                    continue
                }
                await uploadOne(r, projection: projection, scope: scope, epoch: e)
            }
        }
    }

    private func uploadOne(_ r: Recording, projection: ShareZoneProjection, scope: SharingScope, epoch e: Int) async {
        let id = r.id, zone = projection.zoneName, name = ShareRecordName.audio(id).name
        let estimate = AudioPolicy.estimatedBytes(duration: r.duration)
        guard estimate <= AudioPolicy.maxUploadBytes else { return }
        let outgoing = paths.shareOutgoingDirectory
        let free = dependencies.conditions.freeBytes(at: outgoing, opportunistic: false)
        guard AudioPolicy.hasRoom(free: free, bytes: estimate, userInitiated: true) else {
            log.notice("share audio \(zone, privacy: .public)/\(name, privacy: .public) skipped: storage low")
            return
        }
        let source = paths.audioURL(fileName: r.audioFileName)
        let ext = source.pathExtension.lowercased()
        let staged = outgoing.appendingPathComponent("xa-\(id.uuidString).\(ext == "wav" ? "m4a" : ext)", isDirectory: false)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: staged) }
        let descriptor: AudioDescriptor
        do {
            try fm.createDirectory(at: outgoing, withIntermediateDirectories: true)
            try? fm.removeItem(at: staged)
            if ext == "wav" {
                descriptor = try await dependencies.encoder.encode(wav: source, to: staged, recordingID: id)
            } else if AudioFormat(fileExtension: ext) != nil {
                try fm.copyItem(at: source, to: staged)
                descriptor = try await dependencies.encoder.describe(staged, recordingID: id)
            } else {
                throw AudioEncodingError.unsupportedFormat
            }
        } catch {
            guard alive(e) else { return }
            log.error("share audio \(zone, privacy: .public)/\(name, privacy: .public) encode failed: \(String(describing: type(of: error)), privacy: .public)")
            audioBackoff(id)
            return
        }
        guard alive(e), descriptor.bytes <= AudioPolicy.maxUploadBytes else { return }
        // The encode can take long: the person may no longer have the recording at the audio level (a level drop, an
        // untag, a removed rule), so the share is read again before anything is uploaded.
        guard project()?.first(where: { $0.personID == projection.personID })?.audioRecordingIDs.contains(id) == true
        else {
            log.notice("share audio \(zone, privacy: .public)/\(name, privacy: .public): no longer shared at the audio level, not uploaded")
            return
        }
        let record = ShareProjector.audioRecord(
            recordingID: id,
            audio: SharedAudioFile(url: staged, bytes: descriptor.bytes, sha256: descriptor.sha256,
                                   format: descriptor.format.rawValue, duration: descriptor.duration),
            writer: projection.info.writer)
        let outcome: ShareAudioUploadOutcome
        do {
            outcome = try await transport.uploadAudio(zone, record: record,
                                                      options: AudioTransferOptions(userInitiated: false, allowsMetered: false,
                                                                                    expectedBytes: descriptor.bytes),
                                                      progress: { _ in })
        } catch {
            if case ShareTransportError.zoneMissing = error {
                await zoneWentMissing(projection.personID, scope: scope, epoch: e)
                return
            }
            noteFailure(error, zone: zone, what: "audio \(name)")
            if (error as? ShareTransportError) != .quotaExceeded { audioBackoff(id) }
            return
        }
        // The upload went through (or met the record already there): recorded whatever the epoch, since it is what
        // the server holds now.
        switch outcome {
        case .uploaded:
            try? sharingStore.recordOwnedCopy(scope, zoneName: zone, recordName: name, contentHash: record.contentHash,
                                              writer: record.writer, pv: Int(record.pv))
            log.notice("share audio \(zone, privacy: .public)/\(name, privacy: .public): \(String(format: "%.1f MB", Double(descriptor.bytes) / 1_000_000), privacy: .public)")
        case .alreadyThere(let server):
            try? sharingStore.recordOwnedCopy(scope, zoneName: zone, recordName: name,
                                              contentHash: server.contentHash ?? "", writer: server.writer ?? "",
                                              pv: Int(server.pv ?? 0))
            log.notice("share audio \(zone, privacy: .public)/\(name, privacy: .public): already there, adopted")
        }
        audioFailures[id] = nil
        audioRetryAt[id] = nil
        wentThrough(scope, zone: zone)
    }

    private func audioBackoff(_ id: UUID) {
        let failures = (audioFailures[id] ?? 0) + 1
        audioFailures[id] = failures
        audioRetryAt[id] = clock.now.addingTimeInterval(AudioPolicy.backoffDelay(failures: failures))
    }
}

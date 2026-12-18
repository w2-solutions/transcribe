import Foundation
import SwiftData
import TranscribeCore

// Filing a recording into a space (decision 2, `spaces.md` "Filing a new recording"): reads the recording into a
// `SpaceFiling.Input`, asks the pure `SpaceFiling.decide`, and writes the result with `Recording.setSpace(_:byHand: false)`
// only when it changes something. A space set by hand is never touched. Filing runs only on the device that made the
// recording, when it becomes ready and after a naming in it; recordings that arrived by sync are never filed here.
//
// What filing writes:
// - a space chosen by the rules that differs from the current one → `setSpace(id, byHand: false)`;
// - on `.ready`, while at least one space exists, a recording whose space fields were never written gets
//   `spaceSetByHand = false` even when no space is chosen. That marks it as filed by this device, so a later naming may
//   file it, while a recording from before V11 (fields nil) is never filed by a naming. With no space at all nothing is
//   written, so a library without spaces syncs exactly as before.
public extension LibraryStore {
    /// Files one recording (see the file comment) and saves when anything changed (an automatic write). Returns the
    /// decision; `.unchanged` also when the recording was made on another device or set by hand.
    @discardableResult
    func fileIntoSpace(recordingID: UUID, trigger: SpaceFiling.Trigger) throws -> SpaceFiling.Decision {
        let r = try recording(recordingID)
        let (decision, changed) = applyFiling(to: r, trigger: trigger)
        if changed { try saveAutomatically() }
        return decision
    }

    /// Why the recording is in its space now: the reason line of the transcript's space control
    /// (`SpaceFiling.Explanation.line`).
    func spaceExplanation(recordingID: UUID) throws -> SpaceFiling.Explanation {
        let r = try recording(recordingID)
        var input = filingInput(for: r, trigger: .ready, spaces: filingSpaces())
        input.madeOnThisDevice = isOwnCapture(r)   // the device line only on the device that made it
        var names: [UUID: String] = [:]
        for s in r.speakers {
            if let p = s.profile { names[p.id] = p.name }
        }
        return SpaceFiling.explain(input, personNames: names, deviceName: filingDeviceName())
    }
}

extension LibraryStore {
    /// Files `r` without saving: for the hooks inside a store write that saves itself (`applyMatches`,
    /// `finishWithoutMatching`, `nameSpeaker`). Returns the decision and whether anything was written.
    @discardableResult
    func applyFiling(to r: Recording, trigger: SpaceFiling.Trigger) -> (decision: SpaceFiling.Decision, changed: Bool) {
        let spaces = filingSpaces()
        guard !spaces.isEmpty, !r.isSpaceSetByHand else { return (.unchanged, false) }
        let input = filingInput(for: r, trigger: trigger, spaces: spaces)
        let decision = SpaceFiling.decide(input)
        var changed = false
        if case .file(let id, _) = decision, id != r.spaceID {
            r.setSpace(id, byHand: false)
            changed = true
        } else if trigger == .ready, input.madeOnThisDevice, r.spaceSetByHand == nil {
            r.setSpace(r.spaceID, byHand: false)
            changed = true
        }
        return (decision, changed)
    }

    /// The spaces, in space order.
    func filingSpaces() -> [SpaceItem] {
        let folders = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        return Spaces.items(folders)
    }

    /// What `SpaceFiling.decide` reads for `r`.
    func filingInput(for r: Recording, trigger: SpaceFiling.Trigger, spaces: [SpaceItem]) -> SpaceFiling.Input {
        let spaceIDs = Set(spaces.map(\.id))
        let speakers = r.sortedSpeakers.map { s -> SpaceFiling.Speaker in
            let tags = s.profile?.tagIDs ?? []
            return SpaceFiling.Speaker(profileID: s.profile?.id, label: s.label, isDiscarded: s.isDiscarded,
                                       seconds: s.totalSeconds, spaceIDs: Set(tags).intersection(spaceIDs))
        }
        let me = r.speakers.compactMap(\.profile).first(where: { $0.isMe })?.id
        return SpaceFiling.Input(speakers: speakers, meProfileID: me, deviceID: deviceRecordID?.uuidString ?? "",
                                 spaces: spaces, spaceSetByHand: r.isSpaceSetByHand, currentSpaceID: r.spaceID,
                                 trigger: trigger, madeOnThisDevice: trigger == .ready || isOwnCapture(r),
                                 spaceFieldsWritten: r.spaceSetByHand != nil)
    }

    /// Whether `r` was made on this device (its own capture, import or always-on save): its audio is this device's own
    /// WAV (`AppPaths.newAudioFileName`; audio sync's downloaded copies are `.m4a`, and a recording that arrived by
    /// sync names a `.wav` that is not here) on this device's channel. Processing only ever runs on such a recording,
    /// so `.ready` does not ask.
    func isOwnCapture(_ r: Recording) -> Bool {
        guard r.audioFileName.lowercased().hasSuffix(".wav"), hasLocalAudio(r) else { return false }
        return r.captureChannel.map { $0 == localChannel } ?? true
    }

    /// This device's name for the device line: the name its device report carries, else "this iPhone" / "this Mac".
    func filingDeviceName() -> String {
        if let id = deviceRecordID {
            var d = FetchDescriptor<LibraryDevice>(predicate: #Predicate { $0.id == id })
            d.fetchLimit = 1
            if let device = try? context.fetch(d).first,
               let name = ModelRowCodec.decodeReport(device.modelsData)?.name?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty {
                return name
            }
        }
        let platform = DevicePlatform(channel: localChannel) ?? .current
        return "this \(platform.noun)"
    }
}

// A space picked by the model for tags and spaces (`claude-summaries.md` "Tags and spaces"): asked only after the rules
// left a recording without a space, and written only while that is still so.
public extension LibraryStore {
    /// The spaces the model may pick from for the recording, in space order; empty when it must not be asked: no
    /// spaces, the recording made on another device, already in a space, or set by hand.
    func spaceSuggestionChoices(recordingID: UUID) throws -> [SpaceItem] {
        let r = try recording(recordingID)
        guard r.spaceID == nil, !r.isSpaceSetByHand, isOwnCapture(r) else { return [] }
        return filingSpaces()
    }

    /// Puts the recording in the picked space (not by hand, so a later rule may move it), only while it is still in no
    /// space and not set by hand, and the space exists. Returns whether it was written.
    @discardableResult
    func applySuggestedSpace(_ spaceID: UUID, toRecording recordingID: UUID) throws -> Bool {
        let r = try recording(recordingID)
        guard r.spaceID == nil, !r.isSpaceSetByHand, filingSpaces().contains(where: { $0.id == spaceID }) else {
            return false
        }
        r.setSpace(spaceID, byHand: false)
        try saveAutomatically()
        return true
    }
}

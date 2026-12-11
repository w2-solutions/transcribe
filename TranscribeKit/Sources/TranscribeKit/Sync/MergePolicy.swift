import Foundation
import TranscribeCore

/// The three-way merge per field group (§8.4, decision D5), against the base hashes last agreed with the server.
///
/// - A group this device has not changed since the base takes the server's value.
/// - A group this device has changed keeps the local value (the device saving now wins), and is sent again.
/// - The speaker's `rejected` group, changed on both sides, becomes the union of both sides.
/// - The recording's `tags` group (V6), changed on both sides, becomes the union of both tag sets, so two devices
///   tagging one recording never lose a tag. Only base hashes are kept, not base values, so a union cannot tell "removed
///   here" from "never had": a tag removed on one device while another device changed the same recording's tags in the
///   same sync window comes back (a resurrection, never a loss). A removal with no concurrent tag change on the other
///   side takes the normal path and reaches every device.
/// - The speaker's `stats` group, changed on both sides, keeps the local counts, and its `captureSource` becomes the
///   join of both sides (`SpeakerSource.joined`): a "Same as" on another device that made the speaker mixed is never
///   lost to a local recount.
/// - A dictation word, changed on both sides, is merged whole (`DictationWordRules.merged`): the aliases of both
///   sides, and the spelling of the newer edit. A word both devices added independently counts as changed on both.
/// - The recording's `summary` group (V8), changed on both sides with a summary on the server, takes the server's
///   copy: the first summary to reach iCloud is kept, so a summary made on two devices settles on one without a clock.
///   A ready summary still beats a declined one for the same inputs, but that compares values, so it lives in
///   `RemoteApplier.merge` (`keepsLocalSummary`), beside the rule that a server copy without the field never clears it.
/// - A device record (V8) that is not this device's own always takes the server's copy: only that device writes it,
///   and this device never sends it. This device's own record follows the default rules: changed here, it keeps its
///   values (a stale server copy met after `clearSyncState` never replaces the live row); changed only on the server
///   (a Mac cloned with Migration Assistant, which shares the install id), it takes the server's, so two clones never
///   send the record back and forth on every fetch.
/// - A received summary (V9), changed on two of the recipient's devices, takes the server's copy: the first to reach
///   iCloud is kept, as for a recording's summary.
///
/// No clocks decide which side wins a group, so the result never depends on clock skew; only a dictation word's
/// spelling compares its two edit times, and its aliases keep the oldest learned first.
enum MergePolicy {
    enum Action: Equatable {
        /// Local and server already agree.
        case same
        /// Take the server's value for this group.
        case takeServer
        /// Keep the local value; it is re-sent.
        case keepLocal
        /// Both sides changed a speaker's `rejected` group, or a recording's or a saved voice's (V11) `tags` group:
        /// write the union.
        case union
        /// Both sides changed a speaker's `stats` group: keep the local counts and join the two sources.
        case keepLocalJoinSource
        /// Both sides changed a dictation word: write `DictationWordRules.merged` of the two.
        case mergeWord
    }

    /// The stored `captureSource` after joining two sides. A missing value (nil) is unknown, not the microphone: a
    /// speaker of a recording that captured Mac audio always stores its source ("mic" included), and every speaker of
    /// a microphone-only recording stores nil, so nil against a value only comes from an older build (0.3.3 and
    /// earlier drop the field) or a device that fetched the speaker before it upgraded. The known side is kept then;
    /// only two values are joined.
    static func joinedSource(local: String?, server: String?) -> String? {
        guard let local else { return server }
        guard let server else { return local }
        let l = SpeakerSource(stored: local), s = SpeakerSource(stored: server)
        let joined = SpeakerSource.joined(l, s)
        return joined == l ? local : joined.rawValue
    }

    /// One decision per group of `type`. `base` empty means the record was never agreed with the server, so every
    /// local group counts as changed (a local entity meeting a server copy it never saw keeps its own values).
    /// `ownDevice`: for a `.device` record, whether it is this device's own (ignored for every other type).
    static func decide(type: SyncRecordType, local: [String: String], base: [String: String],
                       server: [String: String], ownDevice: Bool = false) -> [String: Action] {
        var out: [String: Action] = [:]
        for g in SyncSchema.groupNames(type) {
            let l = local[g], s = server[g], b = base[g]
            if l == s {
                out[g] = .same
            } else if type == .device, !ownDevice {
                out[g] = .takeServer
            } else if l == b {
                out[g] = .takeServer
            } else if g == SyncSchema.Group.rejected, type == .speaker, s != b {
                out[g] = .union
            } else if g == SyncSchema.Group.tags, type == .recording || type == .profile, s != b {
                out[g] = .union
            } else if g == SyncSchema.Group.stats, type == .speaker, s != b {
                out[g] = .keepLocalJoinSource
            } else if g == SyncSchema.Group.summary, type == .recording, s != b, s != nil {
                out[g] = .takeServer
            } else if type == .receivedSummary, s != b, s != nil {
                out[g] = .takeServer
            } else if type == .dictationWord, s != b {
                out[g] = .mergeWord
            } else {
                out[g] = .keepLocal
            }
        }
        return out
    }
}

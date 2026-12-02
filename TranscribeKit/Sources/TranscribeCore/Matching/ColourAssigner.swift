import Foundation

/// Stored colour slots (§5.4). Default assignment only ever gives slots `0..<slotCount` (the app icon's six colours,
/// `SpeakerSlots.defaultCount`); a profile's own slot may be any of the palette's `0..<paletteCount` (12, chosen by the
/// user) and is kept as is. What a speaker is drawn in is decided at display time by `SpeakerColours`.
public enum ColourAssigner {
    /// Slot per speaker for one recording.
    ///
    /// 1. Speakers with a `profileSlot`, in ordinal order, take that slot while it is still free.
    /// 2. Every remaining speaker, in ordinal order, takes the lowest free default slot (`0..<slotCount`); once all
    ///    default slots are used it takes `(ordinal − 1) % slotCount`.
    ///
    /// Ordinal ties are broken by key, so the result does not depend on the order of `requests`. A repeated key
    /// is placed only once, using its first request in that order. Profile slots outside `0..<paletteCount` are
    /// wrapped into the palette.
    public static func assign(_ requests: [ColourRequest], slotCount: Int = SpeakerSlots.defaultCount,
                              paletteCount: Int = SpeakerSlots.paletteCount) -> [SpeakerKey: Int] {
        guard slotCount > 0 else { return Dictionary(requests.map { ($0.key, 0) }, uniquingKeysWith: { a, _ in a }) }
        let palette = max(paletteCount, slotCount)
        var seen = Set<SpeakerKey>()
        let ordered = requests
            .sorted { a, b in a.ordinal != b.ordinal ? a.ordinal < b.ordinal : a.key < b.key }
            .filter { seen.insert($0.key).inserted }
        var result: [SpeakerKey: Int] = [:]
        var used = Set<Int>()

        for r in ordered where result[r.key] == nil {
            guard let raw = r.profileSlot else { continue }
            let slot = wrap(raw, palette)
            if used.insert(slot).inserted { result[r.key] = slot }
        }
        for r in ordered where result[r.key] == nil {
            let slot = lowestFree(used, slotCount) ?? wrap(r.ordinal - 1, slotCount)
            used.insert(slot)
            result[r.key] = slot
        }
        return result
    }

    /// Speaker `key` takes `profileSlot`; any other speaker holding it moves to the lowest free default slot.
    ///
    /// When no default slot is free (more speakers than slots), a displaced speaker takes the slot `key` gave up, or
    /// keeps sharing `profileSlot` if `key` had none. Displaced speakers are moved in key order.
    public static func reassign(key: SpeakerKey, toProfileSlot profileSlot: Int, current: [SpeakerKey: Int],
                                slotCount: Int = SpeakerSlots.defaultCount,
                                paletteCount: Int = SpeakerSlots.paletteCount) -> [SpeakerKey: Int] {
        guard slotCount > 0 else { var c = current; c[key] = profileSlot; return c }
        let target = wrap(profileSlot, max(paletteCount, slotCount))
        let vacated = current[key]
        var result = current
        result[key] = target

        let holders = current.filter { $0.key != key && $0.value == target }.map(\.key).sorted()
        var used = Set(result.filter { !holders.contains($0.key) }.values)
        var spare = vacated.flatMap { $0 != target ? $0 : nil }
        for holder in holders {
            if let slot = lowestFree(used, slotCount) {
                result[holder] = slot; used.insert(slot)
            } else if let slot = spare {
                result[holder] = slot; used.insert(slot); spare = nil
            }
            // Otherwise the holder keeps sharing `target`: every slot is already in use.
        }
        return result
    }

    /// Slot for a brand-new profile created from a speaker: the speaker's slot when it is a default slot no other
    /// profile owns, else the lowest default slot no profile owns; when every default slot is owned, the speaker's
    /// slot again (brought into the default range), so the person's colour does not change at the moment they are
    /// named. Always a default slot (`0..<slotCount`): only the user picks the others.
    public static func slotForNewProfile(speakerSlot: Int, profileSlots: Set<Int>,
                                         slotCount: Int = SpeakerSlots.defaultCount) -> Int {
        guard slotCount > 0 else { return speakerSlot }
        let owned = Set(profileSlots.filter { (0..<slotCount).contains($0) })
        let own = (0..<slotCount).contains(speakerSlot) ? speakerSlot : nil
        if let own, !owned.contains(own) { return own }
        return lowestFree(owned, slotCount) ?? own ?? wrap(speakerSlot, slotCount)
    }

    // MARK: - Helpers

    private static func lowestFree(_ used: Set<Int>, _ slotCount: Int) -> Int? {
        (0..<slotCount).first { !used.contains($0) }
    }

    private static func wrap(_ value: Int, _ slotCount: Int) -> Int {
        ((value % slotCount) + slotCount) % slotCount
    }
}

/// One speaker of a recording, as `SpeakerColours.displaySlots` sees it.
public struct SpeakerColourInput: Sendable, Equatable {
    public var key: SpeakerKey
    public var ordinal: Int
    /// The speaker's own stored slot (`RecordingSpeaker.colourSlot`).
    public var ownSlot: Int
    /// The linked profile's slot (`VoiceProfile.colourSlot`) when the speaker is named or auto-labelled; nil for an
    /// unnamed or suggested speaker.
    public var profileSlot: Int?

    public init(key: SpeakerKey, ordinal: Int, ownSlot: Int, profileSlot: Int?) {
        self.key = key; self.ordinal = ordinal; self.ownSlot = ownSlot; self.profileSlot = profileSlot
    }
}

/// The colour each speaker of a recording is drawn in (redesign round 2, D4). Pure, and never written back: changing a
/// person's colour rewrites no recording (a bulk rewrite of `RecordingSpeaker.colourSlot` would queue every recording
/// for sync).
public enum SpeakerColours {
    /// - A named or auto-labelled speaker (`profileSlot` set) is drawn in its person's colour, wherever it is.
    /// - An unnamed or suggested speaker keeps its own slot, unless a named speaker of the same recording is drawn in
    ///   it: it then moves, in ordinal order, to the lowest default slot (0 to 5) nobody in the recording uses, else the
    ///   lowest free extra slot (6 to 11), else keeps its own.
    /// Every slot is brought into the palette (`SpeakerSlots.wrapped`). Ties in ordinal are broken by key.
    public static func displaySlots(_ speakers: [SpeakerColourInput]) -> [SpeakerKey: Int] {
        let ordered = speakers.sorted { $0.ordinal != $1.ordinal ? $0.ordinal < $1.ordinal : $0.key < $1.key }
        var result: [SpeakerKey: Int] = [:]
        var named = Set<Int>()
        for s in ordered where result[s.key] == nil {
            guard let p = s.profileSlot else { continue }
            let slot = SpeakerSlots.wrapped(p)
            result[s.key] = slot
            named.insert(slot)
        }
        var used = named
        var colliding: [SpeakerColourInput] = []
        for s in ordered where result[s.key] == nil && s.profileSlot == nil {
            let own = SpeakerSlots.wrapped(s.ownSlot)
            if named.contains(own) { colliding.append(s) } else { result[s.key] = own; used.insert(own) }
        }
        for s in colliding where result[s.key] == nil {
            let free = (0..<SpeakerSlots.paletteCount).first { !used.contains($0) }
            let slot = free ?? SpeakerSlots.wrapped(s.ownSlot)
            result[s.key] = slot
            used.insert(slot)
        }
        return result
    }

    /// The one speaker's slot without the rest of its recording: its person's colour when named or auto-labelled,
    /// else its own slot.
    public static func displaySlot(ownSlot: Int, profileSlot: Int?) -> Int {
        SpeakerSlots.wrapped(profileSlot ?? ownSlot)
    }
}

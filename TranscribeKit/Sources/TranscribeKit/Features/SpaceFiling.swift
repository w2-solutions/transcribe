import Foundation
import TranscribeCore

// Filing a new recording into a space (decision 2, `spaces.md` "Filing a new recording"; board Spaces-How): the space
// of whoever spoke most among recognised people, never counting the user ("You"); a tie or nobody recognised → the
// device rule (a space whose rules list this device); else no space. A space set by hand is never changed by filing.
// The store reads a recording into an `Input` and writes the decision (`LibraryStore+Filing.swift`); the reason line
// shown on the transcript's space control is `SpaceFiling.explain` (`SpaceFiling+Reason.swift`).
public enum SpaceFiling {
    /// One speaker of the recording, as filing reads it.
    public struct Speaker: Equatable, Sendable {
        /// The saved voice, for a named or auto-labelled speaker; nil otherwise.
        public var profileID: UUID?
        public var label: SpeakerLabelState
        public var isDiscarded: Bool
        /// `RecordingSpeaker.totalSeconds`.
        public var seconds: Double
        /// The spaces the speaker's voice is in (`VoiceProfile.tagIDs` that are spaces). Ids that name no space in
        /// `Input.spaces` (a tag, a deleted space, one not arrived yet) are ignored.
        public var spaceIDs: Set<UUID>

        public init(profileID: UUID?, label: SpeakerLabelState, isDiscarded: Bool = false, seconds: Double,
                    spaceIDs: Set<UUID> = []) {
            self.profileID = profileID; self.label = label; self.isDiscarded = isDiscarded; self.seconds = seconds
            self.spaceIDs = spaceIDs
        }
    }

    /// When filing runs (`spaces.md` "When filing runs").
    public enum Trigger: Sendable, Equatable {
        /// The recording became ready on this device (after matching, or finished without it).
        case ready
        /// The user named, confirmed or corrected a speaker in it.
        case naming
    }

    /// Everything one decision reads.
    public struct Input: Equatable, Sendable {
        public var speakers: [Speaker]
        /// The user's own voice ("You", `isMe`), which never counts.
        public var meProfileID: UUID?
        /// This device's `LibraryDevice` id (uuidString), for the device rule.
        public var deviceID: String
        /// Every space, in space order, with its rules.
        public var spaces: [SpaceItem]
        /// `Recording.spaceSetByHand`: nothing changes when true.
        public var spaceSetByHand: Bool
        /// The recording's space now (a later run that finds nobody never moves it to no space).
        public var currentSpaceID: UUID?
        /// Why filing runs. A naming files only a recording filing already ran on (`spaceFieldsWritten`).
        public var trigger: Trigger
        /// The recording was made on this device (its own capture, import or always-on save). Filing never touches a
        /// recording that arrived by sync, so two devices never fight over one.
        public var madeOnThisDevice: Bool
        /// The recording's space fields were written before (`Recording.spaceSetByHand` is not nil): filing ran when it
        /// became ready, or the user chose its space. False for every recording made before V11 (and every one made
        /// while no space existed), which a naming never files.
        public var spaceFieldsWritten: Bool

        public init(speakers: [Speaker], meProfileID: UUID?, deviceID: String, spaces: [SpaceItem],
                    spaceSetByHand: Bool, currentSpaceID: UUID? = nil, trigger: Trigger = .ready,
                    madeOnThisDevice: Bool = true, spaceFieldsWritten: Bool = true) {
            self.speakers = speakers; self.meProfileID = meProfileID; self.deviceID = deviceID; self.spaces = spaces
            self.spaceSetByHand = spaceSetByHand; self.currentSpaceID = currentSpaceID
            self.trigger = trigger; self.madeOnThisDevice = madeOnThisDevice; self.spaceFieldsWritten = spaceFieldsWritten
        }
    }

    /// Why a space was chosen (the transcript's reason line, `SpaceFiling.explain`).
    public enum Reason: Equatable, Sendable {
        /// The recognised person who spoke most is in the space.
        case person(profileID: UUID)
        /// The space's rules list this device.
        case device(deviceID: String)
    }

    /// What filing does: leave the recording as it is, or put it in a space. `.file` may name the space the recording
    /// is already in (with the reason); the store then writes nothing.
    public enum Decision: Equatable, Sendable {
        case unchanged
        case file(spaceID: UUID, reason: Reason)
    }

    /// The decision for `input`. Pure.
    ///
    /// 1. Set by hand, made on another device, no space at all, or a naming on a recording filing never ran on →
    ///    unchanged.
    /// 2. The person rule (`personRule`): the space of the recognised person (not "You") who spoke most.
    /// 3. A tie or nobody → the device rule: the first space, in space order, whose rules list this device.
    /// 4. Else unchanged (a recording already in a space stays there).
    public static func decide(_ input: Input) -> Decision {
        guard !input.spaceSetByHand, input.madeOnThisDevice, !input.spaces.isEmpty else { return .unchanged }
        if input.trigger == .naming, !input.spaceFieldsWritten { return .unchanged }
        if let byPerson = personRule(input) { return byPerson }
        return deviceRule(input)
    }

    /// The space filing puts the recording in, or nil when it leaves it as it is.
    public static func space(for input: Input) -> UUID? {
        if case .file(let id, _) = decide(input) { return id }
        return nil
    }

    // MARK: The rules

    /// A recognised person of the recording: their speakers' seconds added up, and the known spaces they are in.
    struct Candidate: Equatable {
        var profileID: UUID
        var seconds: Double
        var spaceIDs: Set<UUID>
    }

    /// The candidates, most seconds first (equal seconds by profile id, so the order never depends on input order):
    /// speakers that are auto-labelled or named with a saved voice, not discarded, not "You", and in at least one
    /// space of `input.spaces`. Speakers of one person are added together.
    static func candidates(_ input: Input) -> [Candidate] {
        let known = Set(input.spaces.map(\.id))
        var byProfile: [UUID: Candidate] = [:]
        for s in input.speakers {
            guard s.label == .autoLabelled || s.label == .named, !s.isDiscarded, let id = s.profileID,
                  id != input.meProfileID else { continue }
            let spaces = s.spaceIDs.intersection(known)
            guard !spaces.isEmpty else { continue }
            let seconds = s.seconds.isFinite ? Swift.max(0, s.seconds) : 0
            if var c = byProfile[id] {
                c.seconds += seconds
                c.spaceIDs.formUnion(spaces)
                byProfile[id] = c
            } else {
                byProfile[id] = Candidate(profileID: id, seconds: seconds, spaceIDs: spaces)
            }
        }
        return byProfile.values.sorted { a, b in
            if a.seconds != b.seconds { return a.seconds > b.seconds }
            return a.profileID.uuidString < b.profileID.uuidString
        }
    }

    /// Seconds compared as whole seconds (rounded), so a fraction of a second never decides between two people.
    static func whole(_ seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int(seconds.rounded())
    }

    /// The person rule, or nil when it does not decide (nobody, a tie, or equal space scores).
    ///
    /// - Any other candidate speaking the same whole seconds as the top one while not in exactly the same spaces is a
    ///   tie. Every such candidate counts, not only the second: candidates of equal seconds are ordered by profile id,
    ///   so looking at the second alone would make a three-way tie depend on the ids.
    /// - The top candidate in one space → that space. In several → each of those spaces scores the seconds of every
    ///   candidate in it; the highest wins (equal whole-second scores → nil).
    static func personRule(_ input: Input) -> Decision? {
        let cands = candidates(input)
        guard let first = cands.first else { return nil }
        let top = whole(first.seconds)
        if cands.dropFirst().contains(where: { whole($0.seconds) == top && $0.spaceIDs != first.spaceIDs }) {
            return nil
        }
        let reason = Reason.person(profileID: first.profileID)
        // The first candidate's spaces, in space order.
        let theirs = input.spaces.filter { first.spaceIDs.contains($0.id) }
        if theirs.count == 1, let only = theirs.first { return .file(spaceID: only.id, reason: reason) }
        let scored = theirs.map { space -> (id: UUID, score: Int) in
            let seconds = cands.filter { $0.spaceIDs.contains(space.id) }.reduce(0.0) { $0 + $1.seconds }
            return (space.id, whole(seconds))
        }
        guard let best = scored.max(by: { $0.score < $1.score }) else { return nil }
        if scored.filter({ $0.score == best.score }).count > 1 { return nil }
        return .file(spaceID: best.id, reason: reason)
    }

    /// The device rule: the first space, in space order, whose rules list `input.deviceID`; else unchanged.
    static func deviceRule(_ input: Input) -> Decision {
        guard !input.deviceID.isEmpty,
              let space = input.spaces.first(where: { $0.rules.files(deviceID: input.deviceID) }) else { return .unchanged }
        return .file(spaceID: space.id, reason: .device(deviceID: input.deviceID))
    }
}

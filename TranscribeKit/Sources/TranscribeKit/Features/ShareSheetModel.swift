import Foundation
import TranscribeCore

// The new share sheet (redesign of 2026-12-16, `contact-sharing.md` "The share sheet"; boards SH-iPhone-ShareSheet and
// SH-iPhone-Paired): one "They get" level for everyone ticked, people to tick (paired, invited, not invited, paused),
// one button whose title says what happens. Pure: the sheet (`ShareWithSheet`, tranche 2.15) holds one of these as
// state, edits it with `setLevel`, `toggle` and `add`, and on Share writes `plan` through `ShareOwnerCoordinator`
// after `confirmation(index:target:)`. Nothing changes until Share is pressed. The words are in
// `ShareSheetModel+Copy.swift` (`SharingCopy`); building one from the sharing index is `ShareSheetModel+Index.swift`.

/// Where a person you share with stands (`SharePersonStatus`, as the sheet words it).
public enum SharePairing: String, Sendable, CaseIterable {
    /// Their share zone's participant has accepted: gets it straight away.
    case paired
    /// Invited, not yet accepted: gets it once they accept.
    case invited
    /// Never invited: gets an invite when the user shares.
    case notInvited
    /// Sync is off, iCloud is full, or the invitation was changed outside Transcribe: nothing new reaches them until
    /// that is fixed.
    case paused

    public init(_ status: SharePersonStatus) {
        switch status {
        case .accepted: self = .paired
        case .invited: self = .invited
        case .notInvited: self = .notInvited
        case .paused: self = .paused
        }
    }

    /// Row order: paired first, then invited, then not invited, then paused.
    var rank: Int {
        switch self {
        case .paired: 0
        case .invited: 1
        case .notInvited: 2
        case .paused: 3
        }
    }
}

/// One rule the sheet writes when Share is pressed: the person's own rule on the target goes `from` → `to` (nil
/// `from`: a new rule; nil `to`: the rule is deleted).
public struct ShareSheetWrite: Equatable, Sendable {
    public var personID: UUID
    public var name: String
    public var from: ShareLevel?
    public var to: ShareLevel?

    public init(personID: UUID, name: String, from: ShareLevel?, to: ShareLevel?) {
        self.personID = personID; self.name = name; self.from = from; self.to = to
    }

    /// A new rule.
    public var isAdd: Bool { from == nil && to != nil }
    /// The rule goes.
    public var isRemoval: Bool { from != nil && to == nil }
    /// A removal or a lower level: asks first when the person really loses something (`confirmation`).
    public var takesSomethingAway: Bool {
        guard let from else { return false }
        guard let to else { return true }
        return to < from
    }
}

/// What Share does, in row order: the rules to add, change or delete (`ShareOwnerCoordinator.setShare` with `to`),
/// then the people to invite (`prepareInvite` and the system invitation, one at a time) once the writes are saved.
public struct ShareSheetPlan: Equatable, Sendable {
    public var writes: [ShareSheetWrite]
    /// Ticked people who were never invited.
    public var invites: [UUID]

    public init(writes: [ShareSheetWrite] = [], invites: [UUID] = []) {
        self.writes = writes; self.invites = invites
    }

    public var isEmpty: Bool { writes.isEmpty && invites.isEmpty }
    public var adds: [ShareSheetWrite] { writes.filter(\.isAdd) }
    public var removals: [ShareSheetWrite] { writes.filter(\.isRemoval) }
    /// An existing rule moved to another level.
    public var levelChanges: [ShareSheetWrite] { writes.filter { $0.from != nil && $0.to != nil } }
}

/// What the sheet's button does: share (it names who gets it), update (only levels change or people are unticked),
/// or stop sharing (everyone was unticked; red, asks first).
public enum ShareSheetButtonRole: String, Sendable, CaseIterable {
    case share, update, stop
}

public struct ShareSheetModel: Equatable, Sendable {
    /// One row of People.
    public struct Person: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var pairing: SharePairing
        /// The level of this person's own rule on this target, if any (they start ticked).
        public var currentLevel: ShareLevel?
        /// The tag's or space's name when they get this recording through that rule ("Work", "💼 Ideas").
        public var viaRuleName: String?
        /// The level that rule gives (the highest, when several do).
        public var viaLevel: ShareLevel?
        /// The rule's target, for "Change in Work’s sharing" (opens that tag's or space's share sheet).
        public var viaTarget: ShareTarget?
        /// Their linked voice's colour slot (`SharePerson.linkedVoiceProfileID`), nil = grey.
        public var slot: Int?
        /// The voice this person is linked to (`SharePerson.linkedVoiceProfileID`).
        public var voiceProfileID: UUID?
        /// When they accepted, from the share's participant; nil when not known.
        public var acceptedOn: Date?
        /// Their linked voice speaks in this recording (set by the model from its speakers).
        public var isInRecording: Bool

        public init(id: UUID, name: String, pairing: SharePairing, currentLevel: ShareLevel? = nil,
                    viaRuleName: String? = nil, viaLevel: ShareLevel? = nil, viaTarget: ShareTarget? = nil,
                    slot: Int? = nil, voiceProfileID: UUID? = nil, acceptedOn: Date? = nil,
                    isInRecording: Bool = false) {
            self.id = id; self.name = name; self.pairing = pairing; self.currentLevel = currentLevel
            self.viaRuleName = viaRuleName; self.viaLevel = viaLevel; self.viaTarget = viaTarget; self.slot = slot
            self.voiceProfileID = voiceProfileID; self.acceptedOn = acceptedOn; self.isInRecording = isInRecording
        }

        /// They get this recording through a tag's or space's rule.
        public var hasViaRule: Bool { viaLevel != nil }
        /// Only through a rule: drawn ticked, cannot be unticked here, and Share writes nothing for them.
        public var isLockedByRule: Bool { currentLevel == nil && viaLevel != nil }
    }

    /// A named speaker of the recording who is not the user and whose voice no person you share with is linked to
    /// ("In this recording", release 2 on the iPhone: Invite… links a contact and invites them).
    public struct Speaker: Equatable, Sendable, Identifiable {
        public var voiceProfileID: UUID
        public var name: String
        public var slot: Int
        public var isMe: Bool
        /// The linked contact's full name, read live from Contacts (release 2); nil = no contact.
        public var contactName: String?

        public var id: UUID { voiceProfileID }

        public init(voiceProfileID: UUID, name: String, slot: Int, isMe: Bool = false, contactName: String? = nil) {
            self.voiceProfileID = voiceProfileID; self.name = name; self.slot = slot; self.isMe = isMe
            self.contactName = contactName
        }

        /// "Speaker · not linked to a contact", or "Karan Mehta · in Contacts".
        public var line: String { SharingCopy.sheetSpeakerLine(contactName: contactName) }
    }

    /// What is shared ("Site handover with Karan", a tag's or space's name).
    public var targetTitle: String
    /// Paired first, then invited, not invited and paused; each group in the order given (people oldest first).
    public private(set) var people: [Person]
    /// "In this recording": unlinked named speakers, not the user, once each.
    public private(set) var speakers: [Speaker]
    /// "They get": one level for everyone ticked.
    public private(set) var level: ShareLevel
    /// The people Share writes a rule for. Never holds a person who has it only through a rule.
    public private(set) var ticked: Set<UUID>
    /// The level the sheet opened at: the highest own rule of anyone ticked, else Transcript.
    public private(set) var startLevel: ShareLevel
    /// The user moved the level control: everyone ticked gets `level`. Until then people who already have a rule
    /// keep their own level and only newly ticked people get `level`.
    public private(set) var levelChanged: Bool
    /// Release 2 on the iPhone: "In this recording" with Invite… and "Add from Contacts…". Off in release 1 and on
    /// the Mac (decision 6).
    public var contactInvites: Bool
    /// Sync with iCloud is on and sharing is available: off, the level and ticks are disabled and nothing is shared.
    public var canEdit: Bool

    public init(targetTitle: String, people: [Person], speakers: [Speaker] = [], contactInvites: Bool = false,
                canEdit: Bool = true) {
        let linked = Set(people.compactMap(\.voiceProfileID))
        let heard = Set(speakers.filter { !$0.isMe }.map(\.voiceProfileID))
        var seen = Set<UUID>()
        var unlinked: [Speaker] = []
        for s in speakers where !s.isMe && !linked.contains(s.voiceProfileID) && !seen.contains(s.voiceProfileID) {
            seen.insert(s.voiceProfileID)
            unlinked.append(s)
        }
        let marked: [Person] = people.map { p in
            var p = p
            if let v = p.voiceProfileID, heard.contains(v) { p.isInRecording = true }
            return p
        }
        let start = Set(people.filter { $0.currentLevel != nil }.map(\.id))
        let startLevel = people.compactMap(\.currentLevel).max() ?? SharingCopy.defaultLevel
        self.targetTitle = targetTitle
        self.people = ShareSheetModel.ordered(marked)
        self.speakers = unlinked
        self.level = startLevel
        self.ticked = start
        self.startLevel = startLevel
        self.levelChanged = false
        self.contactInvites = contactInvites
        self.canEdit = canEdit
    }

    static func ordered(_ people: [Person]) -> [Person] {
        people.enumerated().sorted { a, b in
            a.element.pairing.rank != b.element.pairing.rank
                ? a.element.pairing.rank < b.element.pairing.rank : a.offset < b.offset
        }.map { $0.element }
    }

    // MARK: Editing

    /// The row's checkbox: a person ticked here, or one who has it through a rule.
    public func isTicked(_ person: Person) -> Bool {
        person.isLockedByRule || ticked.contains(person.id)
    }

    /// The row toggles (not one that has it only through a rule, and nothing while sync is off).
    public func canToggle(_ person: Person) -> Bool {
        canEdit && !person.isLockedByRule
    }

    public mutating func toggle(_ personID: UUID) {
        guard let person = people.first(where: { $0.id == personID }), canToggle(person) else { return }
        if ticked.contains(personID) { ticked.remove(personID) } else { ticked.insert(personID) }
    }

    /// The level control. Moving it applies the new level to everyone ticked from then on (`levelChanged`).
    public mutating func setLevel(_ new: ShareLevel) {
        guard canEdit, new != level else { return }
        level = new
        levelChanged = true
    }

    /// Add Person… made `person` here: they join People, ticked.
    public mutating func add(_ person: Person) {
        var next = people.filter { $0.id != person.id }
        next.append(person)
        people = Self.ordered(next)
        if !person.isLockedByRule { ticked.insert(person.id) }
    }

    /// The level Share gives the person's own rule (nil: no rule, or the rule goes).
    public func targetLevel(for person: Person) -> ShareLevel? {
        guard !person.isLockedByRule, ticked.contains(person.id) else { return nil }
        if levelChanged { return level }
        return person.currentLevel ?? level
    }

    // MARK: What Share does

    /// The difference between how the sheet opened and how it is now. People who have it only through a rule are
    /// never in it.
    public var plan: ShareSheetPlan {
        var writes: [ShareSheetWrite] = []
        var invites: [UUID] = []
        for p in people where !p.isLockedByRule {
            let to = targetLevel(for: p)
            if to != p.currentLevel {
                writes.append(ShareSheetWrite(personID: p.id, name: p.name, from: p.currentLevel, to: to))
            }
            if to != nil, p.pairing == .notInvited { invites.append(p.id) }
        }
        return ShareSheetPlan(writes: writes, invites: invites)
    }

    /// The people Share gives it to for the first time (a new rule, or an invitation), in row order.
    public var recipients: [Person] {
        let plan = self.plan
        let ids = Set(plan.adds.map(\.personID)).union(plan.invites)
        return people.filter { ids.contains($0.id) }
    }

    public var buttonRole: ShareSheetButtonRole {
        let plan = self.plan
        if ticked.isEmpty, !plan.writes.isEmpty { return .stop }
        return recipients.isEmpty && !plan.isEmpty ? .update : .share
    }

    /// The button's title: "Share" (nothing to do), "Share with Sam", "Share with Sam and Priya", "Share with 3
    /// people", "Update Sharing", "Stop Sharing".
    public var buttonTitle: String {
        switch buttonRole {
        case .stop: return SharingCopy.stopSharing
        case .update: return SharingCopy.sheetUpdateSharing
        case .share:
            let names = recipients.map(\.name)
            return names.isEmpty ? SharingCopy.sheetShare : SharingCopy.sheetShareWith(names)
        }
    }

    /// Something would change, and sync is on.
    public var isButtonEnabled: Bool { canEdit && !plan.isEmpty }

    /// The line under the level control: "The transcript and summary. Not the audio."
    public var levelLine: String { SharingCopy.sheetLevelLine(level) }

    /// The row's state line: "Paired · gets it straight away", "Invited · gets it once Priya accepts", "Not invited ·
    /// gets an invite when you share", "Has the transcript", "Has the summary through Work", "Has the transcript ·
    /// changes to the audio when you share", "Has the transcript · removed when you share", …
    public func stateLine(for person: Person) -> String {
        let to = targetLevel(for: person)
        let via: (level: ShareLevel, name: String)? = person.viaLevel.map { (level: $0, name: person.viaRuleName ?? "") }
        switch person.pairing {
        case .paired, .paused:
            let paused = person.pairing == .paused
            guard let current = person.currentLevel else {
                if let via { return SharingCopy.sheetHas(via.level, through: via.name, paused: paused) }
                return paused ? SharingCopy.sheetPausedLine : SharingCopy.sheetPairedLine
            }
            let has: String
            if let via, via.level > current {
                has = SharingCopy.sheetHas(via.level, through: via.name, paused: paused)
            } else {
                has = SharingCopy.sheetHas(current, through: nil, paused: paused)
            }
            if let to { return to == current ? has : has + SharingCopy.sheetChangesTo(to) }
            if let via { return has + SharingCopy.sheetKeeps(via.level, through: via.name) }
            return has + SharingCopy.sheetRemovedSuffix
        case .invited, .notInvited:
            let invited = person.pairing == .invited
            guard person.currentLevel != nil || via != nil else {
                return invited ? SharingCopy.sheetInvitedLine(person.name) : SharingCopy.sheetNotInvitedLine
            }
            if let to {
                if let via, via.level >= to {
                    return SharingCopy.sheetGets(via.level, through: via.name, invited: invited, name: person.name)
                }
                return SharingCopy.sheetGets(to, through: nil, invited: invited, name: person.name)
            }
            if let via { return SharingCopy.sheetGets(via.level, through: via.name, invited: invited, name: person.name) }
            return SharingCopy.personStatus(invited ? .invited : .notInvited) + SharingCopy.sheetRemovedSuffix
        }
    }

    /// The note over the button, when it helps: "No invite needed: Sam accepted on 2 Dec." (everyone it shares with is
    /// paired), "Priya gets it after accepting the invitation.", "Dana gets an invite first." (on the Mac with the
    /// iPhone fallback), "Sam gets it once sharing resumes." Nil when the button does nothing or stops sharing.
    public func note(platform: DevicePlatform = .current, locale: Locale = .current,
                     timeZone: TimeZone = .current) -> String? {
        guard isButtonEnabled else { return nil }
        let role = buttonRole
        guard role != .stop else { return nil }
        let plan = self.plan
        let acting = Set(plan.writes.filter { $0.to != nil }.map(\.personID)).union(plan.invites)
        let who = people.filter { acting.contains($0.id) }
        guard !who.isEmpty else { return nil }
        var parts: [String] = []
        let notInvited = who.filter { $0.pairing == .notInvited }.map(\.name)
        let invited = who.filter { $0.pairing == .invited }.map(\.name)
        let paused = who.filter { $0.pairing == .paused }.map(\.name)
        if !notInvited.isEmpty { parts.append(SharingCopy.sheetInviteFirst(notInvited, platform: platform)) }
        if !invited.isEmpty { parts.append(SharingCopy.sheetAfterAccepting(invited)) }
        if !paused.isEmpty { parts.append(SharingCopy.sheetOnceResumed(paused)) }
        if !parts.isEmpty { return parts.joined(separator: " ") }
        // Everyone it acts for is paired: worth saying only when it shares (not for a level change).
        guard role == .share else { return nil }
        if who.count == 1 {
            let on = who[0].acceptedOn.map { DisplayFormat.dayMonth($0, locale: locale, timeZone: timeZone) }
            return SharingCopy.sheetNoInviteNeeded(who[0].name, acceptedOn: on)
        }
        return SharingCopy.sheetNoInviteNeeded(who.map(\.name))
    }

    /// The toast after Share: "Shared with Sam" (names who got it for the first time), else "Sharing updated".
    public var doneToast: String {
        let names = recipients.map(\.name)
        return names.isEmpty ? SharingCopy.sheetSharingUpdated : SharingCopy.sheetSharedWith(names)
    }

    /// "In this recording" shows (release 2 on the iPhone, a recording with unlinked named speakers).
    public var showsInThisRecording: Bool { contactInvites && !speakers.isEmpty }

    /// What Share asks before writing, from the index read now (`ShareOwnerCoordinator.freshIndex()`), never from how
    /// the sheet opened: `.apply` when nobody loses anything (no removal or lowering, or other rules keep every level);
    /// `.ask` with today's wording that names who loses a copy or part of one (`ShareLevelPrompt`), combined when
    /// several people do; `.refuse` when something would be taken away and the index could not be read (a removal
    /// never applies without asking).
    public func confirmation(index: SharingIndex?, target: ShareTarget) -> ShareLevelPrompt.Decision {
        let losing = plan.writes.filter(\.takesSomethingAway)
        guard !losing.isEmpty else { return .apply }
        guard let index else { return .refuse }
        var asked: [(name: String, prompt: ShareLevelPrompt)] = []
        for w in losing {
            if let prompt = ShareLevelPrompt.make(index: index, personID: w.personID, name: w.name, target: target,
                                                  title: targetTitle, to: w.to) {
                asked.append((name: w.name, prompt: prompt))
            }
        }
        guard let first = asked.first else { return .apply }
        if asked.count == 1 { return .ask(first.prompt) }
        let copiesGo = asked.filter { $0.prompt.removesCopies }.map { $0.name }
        let title = copiesGo.isEmpty
            ? SharingCopy.shareLessTitle(SharingCopy.names(asked.map { $0.name }))
            : SharingCopy.unshareTitle(targetTitle, SharingCopy.names(copiesGo))
        let message = asked.map { $0.prompt.message }.filter { !$0.isEmpty }.joined(separator: " ")
        return .ask(ShareLevelPrompt(title: title, message: message,
                                     confirm: copiesGo.isEmpty ? SharingCopy.shareLess : SharingCopy.stopSharing,
                                     removesCopies: !copiesGo.isEmpty))
    }
}

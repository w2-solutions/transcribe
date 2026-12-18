import Foundation
import TranscribeCore

/// Every string of sharing's interface (`sharing-ui.md` "Wording"): Settings → Sharing, Add Person, the person detail,
/// the share sheet, the prompts that name who loses a copy, accepting, the recipient's lists and the shared transcript.
/// The one home of these strings; the views never spell one out. Names come in as the person's label or the sender's
/// name; strings that name the device or its network take them from `platform` ("this iPhone", "Wi-Fi"). Mac buttons
/// and menu items are in title case. No string says "end-to-end".
public struct SharingCopy: Sendable, Equatable {
    public var platform: DevicePlatform

    public init(platform: DevicePlatform = .current) {
        self.platform = platform
    }

    private var noun: String { platform.noun }
    private var isMac: Bool { platform == .mac }

    // MARK: Levels

    /// A level menu's option: "Not shared" for nil.
    public static func level(_ level: ShareLevel?) -> String {
        switch level {
        case nil: "Not shared"
        case .summary?: "Summary only"
        case .transcript?: "Transcript and summary"
        case .audio?: "Audio, transcript and summary"
        }
    }

    /// The short form ("Summary", "Transcript", "Audio"), for lists.
    public static func levelShort(_ level: ShareLevel) -> String {
        switch level {
        case .summary: "Summary"
        case .transcript: "Transcript"
        case .audio: "Audio"
        }
    }

    /// The level a new share starts at (`sharing-ui.md`; summary only leaves little to read).
    public static let defaultLevel = ShareLevel.transcript
    public static let audioNote = "Audio is kept once in your iCloud, however many people you share it with."

    // MARK: Entries

    /// "Share with…" (Mac "Share With…"): the row menu, the Copy menu, the toolbar.
    public var shareWith: String { isMac ? "Share With…" : "Share with…" }
    /// A tag's own share item.
    public static let tagShare = "Share…"
    /// A shared tag's row value (the Mac sidebar), and what the tag picker's row adds to its value (", shared").
    public static let sharedValue = "Shared"
    public static let settingsTitle = "Sharing"

    /// The Settings root row's value: how many people this account shares with, else who shares with it, else "None".
    public static func settingsValue(people: Int, senders: [String]) -> String {
        if people > 0 { return peopleCount(people) }
        if !senders.isEmpty { return "Receiving from \(names(senders))" }
        return "None"
    }

    /// "1 person", "2 people".
    public static func peopleCount(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }

    // MARK: Settings → Sharing

    public static let peopleHeader = "People you share with"
    public static let sharedWithMeHeader = "Shared with me"
    public static let addPersonButton = "Add Person…"
    public static let pasteInviteLink = "Paste Invite Link…"
    public static let stopReceivingButton = "Stop Receiving…"
    /// The shared transcript's ⋯ item (M25).
    public static func stopReceivingFrom(_ name: String) -> String { "Stop Receiving from \(name)…" }
    public static let openICloudSettings = "Open iCloud Settings"
    /// A person row's subtitle when no recording or tag is shared with them yet.
    public static let nothingSharedYet = "Nothing shared yet"
    /// A sender whose name has not arrived yet.
    public static let someone = "Someone"

    /// A person row's subtitle: "3 recordings · 💼 Work", at most two tag names then "+N".
    public static func personSubtitle(recordings: Int, tags: [String]) -> String {
        var parts: [String] = []
        if recordings > 0 { parts.append(recordings == 1 ? "1 recording" : "\(recordings) recordings") }
        if !tags.isEmpty {
            let shown = tags.prefix(2).joined(separator: ", ")
            parts.append(tags.count > 2 ? "\(shown) +\(tags.count - 2)" : shown)
        }
        return parts.isEmpty ? nothingSharedYet : parts.joined(separator: " · ")
    }

    /// A person's status value.
    public static func personStatus(_ status: SharePersonStatus) -> String {
        switch status {
        case .notInvited: "Not invited"
        case .invited: "Invited"
        case .accepted: "Accepted"
        case .paused: "Paused"
        }
    }

    // MARK: Status lines

    public static let syncNeeded = "Turn on Sync with iCloud to share recordings."
    public static let paused = "Sharing is paused while Sync with iCloud is off. The people you share with still see what you shared; changes reach them when sync is back on."
    public static let quotaPaused = "Sharing paused: iCloud storage is full."
    public static func inviteLine(_ name: String) -> String { "Invite \(name) to see what you share." }
    public static func waitingLine(_ name: String) -> String { "Waiting for \(name) to accept." }
    public static func sendingLine(_ name: String) -> String { "Sending to \(name)…" }
    /// "Audio waits for Wi-Fi." ("Wi-Fi or Ethernet" on the Mac, the owner's audio wording).
    public var audioWaits: String { "Audio waits for \(isMac ? "Wi-Fi or Ethernet" : "Wi-Fi")." }
    public static let sent = "Sent"
    /// The pause stops new copies only: the share is zone-wide, so whoever was added (or holds a public link) can read
    /// every copy already in the zone, and the line says so (final review).
    public static func changedOutside(_ name: String) -> String {
        "Sharing with \(name) is paused: the invitation was changed outside Transcribe. Anyone added to it, or with its link, can see what you share with \(name); remove them in Manage Invitation… to carry on."
    }
    public static let manageInvitation = "Manage Invitation…"
    /// The share side reads no account yet (iCloud still starting, or offline, with no account cached): said gently,
    /// never "signed out" (`sharing-status.md` "Not yet verified").
    public static let accountNotReady = "Checking iCloud… Sharing carries on once iCloud is ready."

    public static let footnote = "Each person gets a copy of what you share, on their own devices, through iCloud. Voices are never shared; speaker names go as text. Shared audio is kept once in your iCloud, even when Sync audio is off. When you stop sharing, the copies are removed from their devices, but they may keep what they've already seen or copied. Update Transcribe on all your devices before you share."
    public static let receivingFootnote = "Recordings shared with you are kept apart from your own: they're never used to learn voices, and they're removed when the sender stops sharing. If you let AI apps read transcripts on a Mac, they can read these too. They reach every device signed in to your Apple Account that has accepted or has Sync with iCloud on."

    // MARK: Add Person

    public static let addPersonTitle = "Add Person"
    public static let theirName = "Their name"
    public static let yourName = "Your name"
    public static let theirNameHelp = "Only you see this name."
    public static func yourNameHelp(_ name: String?) -> String {
        "Shown to \(name.flatMap { $0.isEmpty ? nil : $0 } ?? "them") with what you share."
    }
    public static let create = "Create"
    public static let cancel = "Cancel"
    public static func nameTooLong(_ max: Int) -> String { "Use \(max) characters or fewer." }
    public static let couldntAddPerson = "Couldn't add this person. Try again."
    /// Add Person's error under the fields: a name the store refused (`StoreError.invalidName`) is too long, anything
    /// else (a failed save) is "Couldn't add this person." (final review: every failure said the name was too long).
    public static func addPersonError(_ error: any Error, limit: Int) -> String {
        (error as? StoreError) == .invalidName ? nameTooLong(limit) : couldntAddPerson
    }

    // MARK: Person detail

    public static func yourNameAs(_ name: String) -> String { "Your name as \(name) sees it" }
    public static func invite(_ name: String) -> String { "Invite \(name)…" }
    public static let sendInviteAgain = "Send Invite Again…"
    /// The person page's invite button (board S-iPhone-Person): "Invite Sam…" until anyone is invited, then "Manage
    /// Invitation…" (the system's sharing screen, where the invitation can be sent again), and always "Manage
    /// Invitation…" when the invitation was changed outside Transcribe.
    public static func inviteButton(_ name: String, status: SharePersonStatus, changedOutside: Bool) -> String {
        status == .notInvited && !changedOutside ? invite(name) : manageInvitation
    }
    public static let copyInviteLink = "Copy Invite Link"
    public static let linkNote = "The link works only for the people you invited."
    public static let preparingInvitation = "Preparing invitation…"
    public static let linkCopied = "Link copied"
    public static let inviteFailed = "Couldn't prepare the invitation. Check your connection and try again."
    public static func inviteOnIPhone(_ name: String) -> String {
        "This Mac couldn't open the invitation window. Invite \(name) from Transcribe on your iPhone."
    }
    public static func stopSharingWith(_ name: String) -> String { "Stop Sharing with \(name)…" }
    public static func stopSharingTitle(_ name: String) -> String { "Stop sharing with \(name)?" }
    public static func stopSharingMessage(_ name: String) -> String {
        "\(name) loses everything you shared, with any summaries \(name) made of it. What \(name) has already seen or copied can't be taken back."
    }
    public static let stopSharing = "Stop Sharing"
    public static let couldntStopSharing = "Couldn't stop sharing. Check your connection and try again."
    /// The rule groups of the person detail: "Tags", "Recordings".
    public static let tagsHeader = "Tags"
    public static let recordingsHeader = "Recordings"

    // MARK: The share sheet

    public static func shareTitle(_ name: String) -> String { "Share “\(name)”" }
    /// "Also shared through 💼 Work: Transcript and summary".
    public static func alsoThrough(_ tag: String, _ level: ShareLevel) -> String {
        "Also shared through \(tag): \(Self.level(level))"
    }
    public static func stillThrough(_ tag: String) -> String { "Still shared through \(tag)." }
    public static let done = "Done"
    public static func unshareTitle(_ title: String, _ name: String) -> String { "Stop sharing “\(title)” with \(name)?" }
    public static func unshareMessage(_ name: String) -> String {
        "It's removed from \(name)'s devices, with any summary \(name) made of it."
    }
    public static func unshareTagMessage(count: Int, tag: String, _ name: String) -> String {
        let what = count == 1 ? "The 1 recording tagged \(tag) is" : "The \(count) recordings tagged \(tag) are"
        return "\(what) removed from \(name)'s devices, unless you share \(count == 1 ? "it" : "them") another way."
    }
    /// Not shared on a tag when other rules keep some of its recordings: "2 of the 5 recordings tagged 💼 Work are
    /// removed from Sam's devices. The others are still shared another way."
    public static func unshareTagSomeMessage(count: Int, of total: Int, tag: String, _ name: String) -> String {
        let what = "\(count) of the \(total) recordings tagged \(tag) \(count == 1 ? "is" : "are")"
        let rest = total - count == 1 ? "The other is" : "The others are"
        return "\(what) removed from \(name)'s devices. \(rest) still shared another way."
    }
    public static func shareLessTitle(_ name: String) -> String { "Share less with \(name)?" }
    /// What lowering a share takes away: the audio (audio to transcript), the transcript (transcript to summary), or
    /// the transcript and audio (audio to summary). Nil when nothing is lost.
    public static func shareLessMessage(_ name: String, from: ShareLevel, to: ShareLevel) -> String? {
        guard to < from else { return nil }
        return shareLessMessage(name, losesAudio: from == .audio, losesTranscript: to == .summary)
    }
    /// The same over several recordings' drops (a tag's): what any of them loses.
    public static func shareLessMessage(_ name: String, losses: [ShareLoss]) -> String? {
        let lowered = losses.compactMap { l in l.to.map { (from: l.from, to: $0) } }.filter { $0.to < $0.from }
        guard !lowered.isEmpty else { return nil }
        return shareLessMessage(name, losesAudio: lowered.contains { $0.from == .audio },
                                losesTranscript: lowered.contains { $0.to == .summary })
    }
    /// After a tag's Not shared removes some copies, what the copies it keeps lose through their own lower rules:
    /// "Sam's copy of the other loses the audio.", "Sam's copies of the others lose the transcript.", "Sam's copy of one
    /// of them loses the audio.", "Sam's copies of 2 of them lose the transcript and audio." `kept`: how many of the
    /// tag's recordings stay shared. Nil when none of them loses anything.
    public static func othersLoseMessage(_ name: String, losses: [ShareLoss], kept: Int) -> String? {
        let lowered = losses.compactMap { l in l.to.map { (from: l.from, to: $0) } }.filter { $0.to < $0.from }
        guard !lowered.isEmpty else { return nil }
        let what = lostParts(losesAudio: lowered.contains { $0.from == .audio },
                             losesTranscript: lowered.contains { $0.to == .summary })
        let n = lowered.count
        let whose = kept <= 1 ? "\(name)'s copy of the other loses"
            : n >= kept ? "\(name)'s copies of the others lose"
            : n == 1 ? "\(name)'s copy of one of them loses"
            : "\(name)'s copies of \(n) of them lose"
        return "\(whose) \(what)."
    }
    private static func shareLessMessage(_ name: String, losesAudio: Bool, losesTranscript: Bool) -> String {
        "\(name)'s copy loses \(lostParts(losesAudio: losesAudio, losesTranscript: losesTranscript))."
    }
    private static func lostParts(losesAudio: Bool, losesTranscript: Bool) -> String {
        switch (losesTranscript, losesAudio) {
        case (true, true): "the transcript and audio"
        case (true, false): "the transcript"
        default: "the audio"
        }
    }
    public static let shareLess = "Share Less"
    /// A level change that could not be saved, or whose effect could not be read to ask first.
    public static let couldntChangeLevel = "Couldn't change what you share. Try again."
    /// "Your name as Sam sees it" could not be saved.
    public static let couldntSaveName = "Couldn't save your name. Try again."

    // MARK: Untag, merge, delete and remove

    /// "Removing 💼 Work stops sharing “Weekly sync” with Sam." (several people named as a list).
    public static func untagMessage(tag: String, title: String, people: [String]) -> String {
        "Removing \(tag) stops sharing “\(title)” with \(names(people))."
    }
    public static let removeTag = "Remove Tag"
    /// Added to a tag merge's confirmation when the losing tag has rules.
    public static func mergeKeepsShares(_ tag: String) -> String {
        " What you share through “\(tag)” moves to the merged tag."
    }
    /// Added to a delete confirmation: " It's also removed from Sam's devices."
    public static func deleteAlsoRemoves(_ people: [String]) -> String {
        guard !people.isEmpty else { return "" }
        return " It's also removed from \(possessive(people)) devices."
    }
    /// Added to a tag delete's confirmation: " Sam stops seeing the recordings shared through this tag."
    public static func deleteTagStops(_ people: [String]) -> String {
        guard !people.isEmpty else { return "" }
        return " \(names(people)) \(people.count == 1 ? "stops" : "stop") seeing the recordings shared through this tag."
    }
    /// Added to Remove iCloud Copy and the leave dialog's "Also Remove from iCloud".
    public static func removeCloudPeople(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return " This also stops sharing with \(peopleCount(count)). They lose the recordings you shared."
    }

    // MARK: Held removals

    public static func heldTitle(count: Int, name: String) -> String {
        "Stop sharing \(count) \(count == 1 ? "recording" : "recordings") with \(name)?"
    }
    public static func heldOneTitle(title: String, name: String) -> String { "Stop sharing “\(title)” with \(name)?" }
    /// Why it asks, from `ShareOwnerCoordinator.heldCauses`: the brake held the owner's own removals (they were
    /// over half of the person's copies at once), nobody here made them (another device, an older build, or a change
    /// made here while sync was off), or both. `count` picks "It was" or "They were".
    public static func heldMessage(_ cause: ShareHeldCause, count: Int, name: String) -> String {
        let notHere = "untagged, deleted or merged on another device or while sync was off."
        switch cause {
        case .brake: return "That's more than half of what \(name) can see, so Transcribe checks first."
        case .notHere: return (count == 1 ? "It was " : "They were ") + notHere
        case .both:
            return "Some were \(notHere.dropLast()), and together they're more than half of what \(name) can see."
        }
    }
    public static let keepSharing = "Keep Sharing"

    // MARK: Accepting

    public static let acceptTitle = "Accept shared recordings?"
    public static func acceptMessage(_ name: String?) -> String {
        let who = name.flatMap { $0.isEmpty ? nil : $0 }
        let start = who.map { "\($0) invited you" } ?? "Someone invited you"
        let until = who ?? "they"
        let marked = who.map { "marked From \($0)" } ?? "marked with who shared them"
        return "\(start) to see recordings they share from Transcribe. They appear in your timeline, \(marked), on every device signed in to your Apple Account, and stay until \(until) \(who == nil ? "stop" : "stops") sharing."
    }
    public static let accept = "Accept"
    public static let notNow = "Not Now"
    public static let couldntAccept = "Couldn't accept"
    /// The accept error's wording.
    public static func acceptError(_ error: ShareAcceptError) -> String {
        switch error {
        case .notAShare: "That isn't a Transcribe invitation link."
        case .unavailable: "This invitation has ended, or it's for another Apple Account."
        case .ownShare: "This is your own share."
        case .notSignedIn: "Sign in to iCloud in Settings to accept this invitation."
        case .offline: "You're offline. Try again when you're connected."
        }
    }
    /// The toast after an accept (board SH-iPhone-Accept; "Shared with me" is a Show filter, not a place).
    public static func accepted(_ name: String) -> String { "\(name)'s recordings now show in Recordings." }
    public static let pasteTitle = "Paste Invite Link"
    public static let inviteLinkField = "Invite link"
    /// Paste Invite Link's button: it reads the link, then "Accept shared recordings?" asks (final review).
    public static let pasteContinue = "Continue"

    // MARK: Lists

    public var sharedWithMe: String { isMac ? "Shared with Me" : "Shared with me" }
    /// The entry row's summary: "From Sam", "From Sam and Priya", "From Sam, Priya and 1 other".
    public static func from(_ names: [String]) -> String { "From \(Self.names(names))" }
    public static func nothingYet(_ name: String) -> String { "Nothing shared by \(name) yet." }
    public static let updateNeeded = "Update needed"
    public static let signedOut = "Signed out of iCloud. Shared recordings won't update until you sign in."
    /// The Mac list's header: "From Sam · 3 recordings".
    public static func listHeader(_ name: String, count: Int) -> String {
        "From \(name) · \(count == 1 ? "1 recording" : "\(count) recordings")"
    }

    // MARK: Removals

    public static func removedOne(_ name: String, title: String) -> String { "\(name) stopped sharing “\(title)”." }
    /// A whole sender gone: worded so it also fits the user's own Stop Receiving on another of their devices, which
    /// reaches this one as the same signal (M25; `sharing-recipient.md` "Leave").
    public static func removedAll(_ name: String) -> String { "Recordings from \(name) are no longer shared with you." }
    public static func removedHere(_ name: String) -> String { "\(name) stopped sharing this recording." }
    /// Stop Receiving's question (the dialog's title; `leaveMessage` is its message).
    public static func leaveTitle(_ name: String) -> String { "Stop receiving recordings from \(name)?" }
    public func leaveMessage(_ name: String) -> String {
        "They're removed from this \(noun) and your other devices, with any summaries you made of them."
    }
    public static let stopReceiving = "Stop Receiving"
    public static func left(_ name: String) -> String { "You stopped receiving recordings from \(name)." }
    public static let couldntLeave = "Couldn't stop receiving. Check your connection and try again."

    // MARK: The shared transcript

    /// "From Sam · Wed 18 Nov · 2:29 pm".
    public static func fromLine(_ name: String, date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        "From \(name) · " + DisplayFormat.cardDate(date, locale: locale, timeZone: timeZone)
    }
    public static func summaryOnlyNote(_ name: String) -> String { "\(name) shared the summary only." }
    public static let yourSummary = "Your summary"
    public static func sendersSummary(_ name: String) -> String { "\(name)'s summary" }
    public static func summaryFrom(_ name: String) -> String { "Summary from \(name)" }
    public static func summaryPending(_ name: String) -> String {
        "Summary pending. It appears here when \(name)'s devices make it."
    }
    public static func noSenderSummary(_ name: String) -> String { "\(name) hasn't made a summary of this recording." }
    public static func senderDeclined(_ name: String) -> String { "\(name)'s devices couldn't summarise this recording." }
    public static let summaryNewer = "Update Transcribe to read this summary."
    public static let ownDeclined = "Transcribe couldn't summarise this recording."
    public static let summarise = "Summarise"
    public static let summariseAgain = "Summarise Again"
    public static let summarising = "Summarising…"
    public static let tooShort = "Too short to summarise."
    public var cannotSummarise: String { "This \(noun) can't make summaries." }
    public var notReadyYet: String { "Summaries aren't ready on this \(noun) yet. Try again later." }
    /// The own summary waits for a removed one's delete while sync is paused for the mass-delete hold (the lead's
    /// default, 2026-12-04, for Liam to confirm): it can't be made until the hold is dealt with in Settings → iCloud.
    public static let summarySyncPaused =
        "Sync with iCloud is paused, so your summary can't be made yet. Check Settings → iCloud."
    public static let audioNotArrived = "The audio hasn't arrived yet."
    public static let newerFormat = "Update Transcribe to see the latest version of this recording."

    // MARK: The fake invite sheet (DEBUG test runs)

    public static let fakeInviteTitle = "Invite (test)"
    public static let fakeSend = "Send Invite"
    public static let fakeSendAndAccept = "Send and Accept"

    // MARK: Lists of names

    /// "Sam", "Sam and Priya", "Sam, Priya and 1 other", "Sam, Priya and 2 others".
    public static func names(_ list: [String]) -> String {
        switch list.count {
        case 0: return someone.lowercased()
        case 1: return list[0]
        case 2: return "\(list[0]) and \(list[1])"
        default:
            let more = list.count - 2
            return "\(list[0]), \(list[1]) and \(more) \(more == 1 ? "other" : "others")"
        }
    }

    /// "Sam's", "Sam and Priya's", "Sam, Priya and 1 other's".
    static func possessive(_ list: [String]) -> String { names(list) + "'s" }

    /// The transcript's sharing line: "Shared with Sam", "…and Priya", "…, Priya and 1 other", with " · Sending…" or
    /// " · Paused".
    public static func sharedLine(_ people: [String], sending: Bool = false, paused: Bool = false) -> String {
        "Shared with \(names(people))" + (paused ? " · Paused" : sending ? " · Sending…" : "")
    }
}

/// What a level menu asks before a change that takes something away from a person (`sharing-ui.md`: "anything that
/// removes something asks first"; `SharingIndex` decides who is affected). Built from the person's effective levels
/// before and after the change, so it states only what the person really loses: nothing (no prompt, the change applies
/// at once), part of a copy ("Share less with Sam?"), or copies ("Stop sharing … with Sam?").
public struct ShareLevelPrompt: Equatable, Sendable {
    public var title: String
    public var message: String
    /// The confirm button: "Stop Sharing" when copies go, else "Share Less".
    public var confirm: String
    /// Copies are removed from the person's devices (with any summary they made of them).
    public var removesCopies: Bool

    public init(title: String, message: String, confirm: String, removesCopies: Bool) {
        self.title = title; self.message = message; self.confirm = confirm; self.removesCopies = removesCopies
    }

    /// What the level menu does with a pick: apply it at once, ask first, or refuse.
    public enum Decision: Equatable, Sendable {
        case apply
        case ask(ShareLevelPrompt)
        /// The index could not be read, so what the person would lose is unknown: nothing changes and the detail says
        /// `SharingCopy.couldntChangeLevel` (a removal never applies without asking).
        case refuse
    }

    /// A pick in a level menu, decided from the person's rule on `target` as `index` holds it now, never from the
    /// level the menu showed (it may be stale: another device or window may have added or raised a rule since the
    /// menu was drawn). No rule there: applies at once (a new rule never lowers anything). With one: `decide(from:)`.
    /// With no index: only the highest level applies (it can lower nothing); any other pick is refused.
    public static func decide(index: SharingIndex?, personID: UUID, name: String, target: ShareTarget, title: String,
                              to level: ShareLevel?) -> Decision {
        guard let index else { return level == ShareLevel.allCases.max() ? .apply : .refuse }
        guard let from = index.ruleLevel(personID: personID, target: target) else { return .apply }
        return decide(index: index, personID: personID, name: name, target: target, title: title, from: from, to: level)
    }

    /// A raise (or the same level) applies at once: it never takes anything away. A lowering or Not shared asks when
    /// the person loses something (`make`), applies at once when they lose nothing, and is refused when `index` is nil.
    public static func decide(index: SharingIndex?, personID: UUID, name: String, target: ShareTarget, title: String,
                              from: ShareLevel, to level: ShareLevel?) -> Decision {
        if let level, level >= from { return .apply }
        guard let index else { return .refuse }
        return make(index: index, personID: personID, name: name, target: target, title: title, to: level)
            .map(Decision.ask) ?? .apply
    }

    /// - Parameters:
    ///   - title: the target as shown ("Weekly sync", "💼 Work").
    ///   - level: the level chosen (nil: Not shared).
    /// - Returns: nil when nothing the person has drops: the change applies at once.
    public static func make(index: SharingIndex, personID: UUID, name: String, target: ShareTarget, title: String,
                            to level: ShareLevel?) -> ShareLevelPrompt? {
        let losses = index.affectedBy(setting: personID, target: target, to: level)
        guard !losses.isEmpty else { return nil }
        let removed = losses.filter { $0.to == nil }
        switch target {
        case .recording(let id):
            if !removed.isEmpty {
                return ShareLevelPrompt(title: SharingCopy.unshareTitle(title, name), message: SharingCopy.unshareMessage(name),
                                        confirm: SharingCopy.stopSharing, removesCopies: true)
            }
            var message = SharingCopy.shareLessMessage(name, losses: losses) ?? ""
            // Not shared on the recording, but a tag keeps it: say which.
            if level == nil, let via = index.badges(recordingID: id).first(where: { $0.personID == personID })?
                .via.max(by: { $0.level < $1.level }) {
                message += " " + SharingCopy.stillThrough(via.tagName)
            }
            return ShareLevelPrompt(title: SharingCopy.shareLessTitle(name), message: message,
                                    confirm: SharingCopy.shareLess, removesCopies: false)
        case .tag(let tagID):
            if !removed.isEmpty {
                let total = index.readyCount(taggedWith: tagID)
                var message = removed.count >= total
                    ? SharingCopy.unshareTagMessage(count: removed.count, tag: title, name)
                    : SharingCopy.unshareTagSomeMessage(count: removed.count, of: total, tag: title, name)
                // Copies kept by the person's own lower rules lose part of what the tag gave: say that too.
                if let rest = SharingCopy.othersLoseMessage(name, losses: losses, kept: total - removed.count) {
                    message += " " + rest
                }
                return ShareLevelPrompt(title: SharingCopy.unshareTitle(title, name), message: message,
                                        confirm: SharingCopy.stopSharing, removesCopies: true)
            }
            return ShareLevelPrompt(title: SharingCopy.shareLessTitle(name),
                                    message: SharingCopy.shareLessMessage(name, losses: losses) ?? "",
                                    confirm: SharingCopy.shareLess, removesCopies: false)
        }
    }
}

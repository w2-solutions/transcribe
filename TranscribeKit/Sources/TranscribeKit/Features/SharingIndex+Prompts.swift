import Foundation
import TranscribeCore

/// Where one person's copy of one recording stands, for the share sheet's status line and the transcript's sharing
/// line (`sharing-ui.md` "Share sheet": not invited, awaiting accept, sending, audio waiting, sent, paused). Read from
/// the person's zone as this device last saw it (`ShareOwnerCoordinator.copyState`).
public enum ShareCopyState: String, Sendable, Equatable, CaseIterable {
    case notInvited, awaitingAccept, sending, audioWaiting, sent, paused, quotaPaused

    /// - Parameters:
    ///   - status: the person's status (`SharePersonStatus.make`; "Paused" with sync off or a share changed outside).
    ///   - level: the person's effective level of the recording; nil (not shared) has no state.
    ///   - hasCopy: the zone holds the recording's `xr.` (a pass wrote it, or a fetch saw it).
    ///   - hasAudio: the zone holds its `xa.`.
    public static func make(status: SharePersonStatus, quotaPaused: Bool, level: ShareLevel?, hasCopy: Bool,
                            hasAudio: Bool) -> ShareCopyState? {
        guard let level else { return nil }
        switch status {
        case .paused: return .paused
        case .notInvited: return .notInvited
        case .invited, .accepted:
            if quotaPaused { return .quotaPaused }
            if status == .invited { return .awaitingAccept }
            if !hasCopy { return .sending }
            if level == .audio, !hasAudio { return .audioWaiting }
            return .sent
        }
    }

    /// The line under the person's level menu: "Invite Sam to see what you share.", "Waiting for Sam to accept.",
    /// "Sending to Sam…", "Audio waits for Wi-Fi.", "Sent", "Paused", "Sharing paused: iCloud storage is full."
    public func line(name: String, copy: SharingCopy) -> String {
        switch self {
        case .notInvited: SharingCopy.inviteLine(name)
        case .awaitingAccept: SharingCopy.waitingLine(name)
        case .sending: SharingCopy.sendingLine(name)
        case .audioWaiting: copy.audioWaits
        case .sent: SharingCopy.sent
        case .paused: SharingCopy.personStatus(.paused)
        case .quotaPaused: SharingCopy.quotaPaused
        }
    }

    /// The transcript's sharing line says " · Paused" while any copy is paused, else " · Sending…" while any is on
    /// its way (`SharingCopy.sharedLine`).
    public static func lineFlags(_ states: [ShareCopyState]) -> (sending: Bool, paused: Bool) {
        (sending: states.contains { $0 == .sending || $0 == .audioWaiting },
         paused: states.contains { $0 == .paused || $0 == .quotaPaused })
    }
}

/// A question asked before a change that takes something from the people a recording is shared with: its title and
/// message (the buttons are the caller's: "Remove Tag", "Delete", "Cancel").
public struct SharingRemovalPrompt: Equatable, Sendable {
    public var title: String
    public var message: String

    public init(title: String, message: String) { self.title = title; self.message = message }
}

/// The words of the prompts that name who loses a copy (`sharing-ui.md` "Removals that ask"), from the index as it is
/// now. Each is empty or nil when nobody loses anything, so the change goes ahead as before.
public extension SharingIndex {
    /// The people a ready recording is shared with, by label, in people order: the row marker's and the sharing line's
    /// names.
    func sharedNames(recordingID: UUID) -> [String] {
        badges(recordingID: recordingID).map(\.name)
    }

    /// Removing `tagID` from one recording (the tag picker's apply mode, the row menu's tag toggle, the transcript tag
    /// chip's Remove Tag). Nil when no person loses anything (another rule keeps every level). The title says whose
    /// copy goes ("Removing 💼 Work stops sharing “Weekly sync” with Sam."); a person whose copy only drops a level
    /// gets "Sam's copy loses the audio." in the message (and, with no copy going, the title "Share less with Sam?").
    func untagPrompt(tagID: UUID, recordingID: UUID, title: String) -> SharingRemovalPrompt? {
        let losses = affectedBy(untagging: tagID, from: [recordingID])
        guard !losses.isEmpty else { return nil }
        let tagName = tags[tagID]?.name ?? ""
        let removed = people(of: losses.filter { $0.to == nil }).map(\.label)
        let lowered = people(of: losses.filter { $0.to != nil })
        let lines = lowered.compactMap { p in
            SharingCopy.shareLessMessage(p.label, losses: losses.filter { $0.personID == p.id })
        }
        let heading = removed.isEmpty
            ? SharingCopy.shareLessTitle(SharingCopy.names(lowered.map(\.label)))
            : SharingCopy.untagMessage(tag: tagName, title: title, people: removed)
        return SharingRemovalPrompt(title: heading, message: lines.joined(separator: " "))
    }

    /// Added to a recording's delete confirmation (the row, the transcript, the Mac list's dialog): " It's also removed
    /// from Sam's devices."; empty when the recordings are shared with nobody.
    func deleteSuffix(recordingIDs: [UUID]) -> String {
        SharingCopy.deleteAlsoRemoves(people(of: affectedBy(deleting: recordingIDs)).map(\.label))
    }

    /// Added to a tag's delete confirmation: " Sam stops seeing the recordings shared through this tag."; empty when
    /// nobody loses a copy (no rules on the tag, or other rules keep every level).
    func deleteTagSuffix(tagID: UUID) -> String {
        SharingCopy.deleteTagStops(people(of: affectedBy(deletingTag: tagID)).map(\.label))
    }

    /// Added to a tag merge's confirmation when the losing tag shares anything: " What you share through “Work” moves
    /// to the merged tag." (the core moves the rules, so nobody loses anything). `loserTitle` as the merge names it.
    func mergeSuffix(loser: UUID, into survivor: UUID, loserTitle: String) -> String {
        affectedBy(merging: loser, into: survivor).isEmpty ? "" : SharingCopy.mergeKeepsShares(loserTitle)
    }

    /// The tag has rules (its picker row and its Mac sidebar row show the shared glyph).
    func tagIsShared(_ tagID: UUID) -> Bool {
        rules.contains { $0.target == .tag(tagID) }
    }

    /// The level of the person's own rules on `target` (the highest, if there are several); nil when there is none.
    func ruleLevel(personID: UUID, target: ShareTarget) -> ShareLevel? {
        rules.filter { $0.personID == personID && $0.target == target }.map(\.level).max()
    }
}

/// What taking a tag off a recording does (the tag picker's apply mode, the row menu's tag toggle, the transcript tag
/// chip's Remove Tag): go ahead, ask first (`SharingIndex.untagPrompt`), or refuse when the index cannot be read (what
/// someone would lose is unknown, and a removal never applies without asking; `sharing-ui.md`).
public enum UntagDecision: Equatable, Sendable {
    case remove
    case ask(SharingRemovalPrompt)
    case refuse

    /// - Parameters:
    ///   - sharing: a share transport exists (without one nothing is shared, so the tag comes off).
    ///   - index: the index read now (`ShareOwnerCoordinator.freshIndex()`); nil when that read failed.
    ///   - isReady: only ready recordings are shared.
    public static func make(sharing: Bool, index: SharingIndex?, tagID: UUID, recordingID: UUID, isReady: Bool,
                            title: String) -> UntagDecision {
        guard sharing, isReady else { return .remove }
        guard let index else { return .refuse }
        return index.untagPrompt(tagID: tagID, recordingID: recordingID, title: title).map(UntagDecision.ask) ?? .remove
    }
}

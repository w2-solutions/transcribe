import Foundation
import TranscribeCore

/// The words of the new share sheet (`contact-sharing.md` "The share sheet"; boards SH-iPhone-ShareSheet and
/// SH-iPhone-Paired). Kept with `SharingCopy`, the one home of sharing's strings; prefixed `sheet` so they never clash
/// with the old sheet's, which stays until the swap.
public extension SharingCopy {
    // MARK: Top and the level control

    /// The sheet's title (the target is the line under it).
    static let sheetTitle = "Share"
    /// The level control's heading and its accessibility label.
    static let sheetTheyGet = "They get"
    static let sheetWhatTheyGet = "What they get"
    static let sheetPeopleHeader = "People"
    static let sheetInThisRecordingHeader = "In this recording"
    static let sheetManagePeople = "Manage People…"
    static let sheetAddFromContacts = "Add from Contacts…"
    static let sheetInvite = "Invite…"

    /// The line under the level control.
    static func sheetLevelLine(_ level: ShareLevel) -> String {
        switch level {
        case .summary: "The summary only. Not the transcript or the audio."
        case .transcript: "The transcript and summary. Not the audio."
        case .audio: "The audio, transcript and summary."
        }
    }

    /// "the summary", "the transcript", "the audio" (the level's short form inside a line).
    static func sheetLevelNoun(_ level: ShareLevel) -> String {
        "the " + levelShort(level).lowercased()
    }

    // MARK: A person's state line

    static let sheetPairedLine = "Paired · gets it straight away"
    static func sheetInvitedLine(_ name: String) -> String { "Invited · gets it once \(name) accepts" }
    static let sheetNotInvitedLine = "Not invited · gets an invite when you share"
    static let sheetPausedLine = "Paused · gets it once sharing resumes"

    /// "Has the transcript", "Has the summary through Work"; paused: "Paused · has the transcript".
    static func sheetHas(_ level: ShareLevel, through rule: String?, paused: Bool) -> String {
        let what = "has " + sheetLevelNoun(level) + (rule.map { " through \($0)" } ?? "")
        return paused ? "Paused · " + what : "H" + String(what.dropFirst())
    }

    /// "Invited · gets the transcript once Priya accepts", "Not invited · gets the summary through Work once invited".
    static func sheetGets(_ level: ShareLevel, through rule: String?, invited: Bool, name: String) -> String {
        let what = "gets " + sheetLevelNoun(level) + (rule.map { " through \($0)" } ?? "")
        return invited ? "Invited · \(what) once \(name) accepts" : "Not invited · \(what) once invited"
    }

    /// Added to "Has the transcript" when Share moves their rule: " · changes to the audio when you share".
    static func sheetChangesTo(_ level: ShareLevel) -> String { " · changes to \(sheetLevelNoun(level)) when you share" }
    /// Added when Share deletes their rule and nothing else shares it.
    static let sheetRemovedSuffix = " · removed when you share"
    /// Added when Share deletes their rule and a tag or space still shares it: " · keeps the summary through Work".
    static func sheetKeeps(_ level: ShareLevel, through rule: String) -> String {
        " · keeps \(sheetLevelNoun(level)) through \(rule)"
    }
    /// The link on a row that has it through a rule: "Change in Work’s sharing".
    static func sheetChangeIn(_ rule: String) -> String { "Change in \(rule)’s sharing" }

    /// A speaker under "In this recording": "Speaker · not linked to a contact", or "Karan Mehta · in Contacts".
    static func sheetSpeakerLine(contactName: String?) -> String {
        guard let name = contactName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "Speaker · not linked to a contact"
        }
        return "\(name) · in Contacts"
    }

    // MARK: The note over the button

    /// "No invite needed: Sam accepted on 2 Dec." (`acceptedOn` already formatted), "No invite needed: Sam has
    /// accepted." when the date is not known.
    static func sheetNoInviteNeeded(_ name: String, acceptedOn: String?) -> String {
        acceptedOn.map { "No invite needed: \(name) accepted on \($0)." } ?? "No invite needed: \(name) has accepted."
    }
    /// Several paired people: "No invite needed: Sam and Priya have accepted."
    static func sheetNoInviteNeeded(_ names: [String]) -> String {
        "No invite needed: \(Self.names(names)) \(names.count == 1 ? "has" : "have") accepted."
    }
    /// "Priya gets it after accepting the invitation.", "Priya and Lee get it after accepting the invitation."
    static func sheetAfterAccepting(_ names: [String]) -> String {
        "\(Self.names(names)) \(names.count == 1 ? "gets" : "get") it after accepting the invitation."
    }
    /// "Dana gets an invite first." On the Mac, whose invitation window failed on real iCloud (`contact-sharing.md`
    /// "Not yet verified"), it adds "If the invitation window fails on this Mac, invite Dana from your iPhone."
    static func sheetInviteFirst(_ names: [String], platform: DevicePlatform) -> String {
        let one = names.count == 1
        let first = "\(Self.names(names)) \(one ? "gets an invite" : "get invites") first."
        guard platform == .mac else { return first }
        return first + " If the invitation window fails on this Mac, invite \(one ? names[0] : "them") from your iPhone."
    }
    /// "Sam gets it once sharing resumes."
    static func sheetOnceResumed(_ names: [String]) -> String {
        "\(Self.names(names)) \(names.count == 1 ? "gets" : "get") it once sharing resumes."
    }

    // MARK: The button and the toast

    static let sheetShare = "Share"
    static let sheetUpdateSharing = "Update Sharing"
    /// "Share with Sam", "Share with Sam and Priya", "Share with 3 people".
    static func sheetShareWith(_ names: [String]) -> String {
        switch names.count {
        case 0: sheetShare
        case 1: "Share with \(names[0])"
        case 2: "Share with \(names[0]) and \(names[1])"
        default: "Share with \(peopleCount(names.count))"
        }
    }
    /// The toast after Share: "Shared with Sam", "Shared with Sam and Priya", "Shared with Sam, Priya and 1 other".
    static func sheetSharedWith(_ names: [String]) -> String { "Shared with \(Self.names(names))" }
    static let sheetSharingUpdated = "Sharing updated"
}

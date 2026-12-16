import Foundation
import TranscribeCore

// The share sheet screen's small decisions (tranche 2.15, 2026-12-16; `contact-sharing.md` "The share sheet as built"):
// the "They get" segments as indices, what UI tests read from a row, and what happens after each invitation that Share
// starts. The sheet's rules are `ShareSheetModel` (tranche 1.7); this file only adds what the screen needs on top.

public extension ShareSheetModel {
    /// The "They get" segments, in order: "Summary", "Transcript", "Audio".
    static let levelOptions: [ShareLevel] = [.summary, .transcript, .audio]

    /// The segments' titles ("Summary", "Transcript", "Audio").
    static var levelTitles: [String] { levelOptions.map { SharingCopy.levelShort($0) } }

    /// One line per segment, for the line under the control.
    static var levelLines: [String] { levelOptions.map { SharingCopy.sheetLevelLine($0) } }

    /// The chosen segment.
    var levelIndex: Int { Self.levelOptions.firstIndex(of: level) ?? 1 }

    /// The control moved to segment `index` (an index past the end changes nothing).
    mutating func setLevel(index: Int) {
        guard Self.levelOptions.indices.contains(index) else { return }
        setLevel(Self.levelOptions[index])
    }

    /// A row's accessibility value, which the UI tests read: its pairing (`paired`, `invited`, `notInvited`,
    /// `paused`), plus ", ticked" when its box is ticked (a person who has it through a rule included).
    func accessibilityValue(for person: Person) -> String {
        person.pairing.rawValue + (isTicked(person) ? ", ticked" : "")
    }

    /// A row's VoiceOver label: the name, then its state line ("Sam, Paired · gets it straight away").
    func accessibilityLabel(for person: Person) -> String {
        "\(person.name), \(stateLine(for: person))"
    }

    /// The link under a row that has it only through a tag's or space's rule: "Change in Work’s sharing"; nil for any
    /// other row (an ordinary row's own box is the way to change it).
    func changeInLink(for person: Person) -> String? {
        guard person.isLockedByRule, person.viaTarget != nil else { return nil }
        return SharingCopy.sheetChangeIn(person.viaRuleName ?? "")
    }
}

/// What the share sheet does after each invitation that Share starts (`ShareSheetPlan.invites`, one at a time, after
/// the rules are written): go on to the next person, or stop with the sheet open (rebuilt from the index, so the person
/// shows as still not invited and the button offers the invitation again) and, for a failure, an error under the people.
public enum ShareSheetInviteStep: Equatable, Sendable {
    /// The invitation was saved: invite the next person, or close the sheet with the toast after the last.
    case next
    /// Stop here and keep the sheet open; `error` is shown when set (a cancel says nothing).
    case stop(error: String?)

    /// After the invitation UI for `name` closed with `outcome`. The Mac's invitation window failed on real iCloud
    /// (`sharing-status.md` "First run on real iCloud"), so there a failure points to the iPhone.
    public static func after(_ outcome: InviteOutcome, name: String, platform: DevicePlatform) -> ShareSheetInviteStep {
        switch outcome {
        case .saved: return .next
        case .cancelled, .stoppedSharing: return .stop(error: nil)
        case .failed: return .stop(error: platform == .mac ? SharingCopy.inviteOnIPhone(name) : SharingCopy.inviteFailed)
        }
    }

    /// The invitation could not be prepared (`ShareOwnerCoordinator.prepareInvite` threw or gave nothing).
    public static let couldNotPrepare = ShareSheetInviteStep.stop(error: SharingCopy.inviteFailed)
}

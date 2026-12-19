import Foundation

/// The words of Invite (board SH-iPhone-Invite; `contact-sharing-invite.md`), with `SharingCopy`, the one home of
/// sharing's strings; prefixed `invite` so they never clash.
public extension SharingCopy {
    static func inviteTitle(_ name: String) -> String { "Invite \(name)" }
    static let inviteBack = "Back"
    static let inviteVoice = "Voice"
    static let inviteSendTo = "Send the invite to"
    static func inviteTheyGet(_ name: String) -> String { "\(name) gets" }
    static let inviteCopyLink = "Copy Invite Link"
    /// The invite's own name row, once Transcribe knows the user's name: "Karan sees you as" / "Liam" / Change.
    static func inviteSeesYouAs(_ name: String) -> String { "\(name) sees you as" }
    static let inviteChangeName = "Change"
    /// Asked once, when Transcribe does not know the user's name yet: plainly theirs, not the contact's.
    static let inviteYourName = "Your own name"
    static func inviteYourNameHelp(_ name: String) -> String { "So \(name) knows who the invite is from. Asked once." }
    static let inviteSending = "Inviting…"
    /// The DEBUG stand-in for Messages or Mail in UI-test runs.
    static let inviteFakeComposerTitle = "Message (test)"
    static let inviteFakeComposerSend = "Send"

    /// "Same person as the speaker Karan · 12 recordings" (no count when not known).
    static func inviteVoiceLine(name: String, recordings: Int?) -> String {
        let base = "Same person as the speaker \(name)"
        guard let n = recordings, n > 0 else { return base }
        return "\(base) · \(n == 1 ? "1 recording" : "\(n) recordings")"
    }

    /// An address row's second line: "mobile · Messages", "work · Mail", or "Messages" with no label.
    static func inviteAddressLine(label: String?, phone: Bool) -> String {
        let app = phone ? "Messages" : "Mail"
        guard let label, !label.isEmpty else { return app }
        return "\(label) · \(app)"
    }

    static func inviteSend(_ channel: InviteChannel) -> String {
        switch channel {
        case .messages: "Send Invite in Messages"
        case .mail: "Send Invite in Mail"
        }
    }

    /// The amber line of an address Apple found no Apple Account for.
    static func inviteNotFound(_ address: String) -> String { "No Apple Account found for \(address)." }

    static func inviteTryAnother(_ name: String) -> String {
        "Try another of \(name)’s addresses, or ask \(name) which one their Apple Account uses."
    }

    static func inviteNoneFound(_ name: String) -> String {
        "Apple can't find an Apple Account for any of \(name)’s addresses. Ask \(name) which one to use, then add it to the contact."
    }

    /// No address at all on the contact.
    static func inviteNoAddresses(_ name: String) -> String {
        "\(name) has no phone number or email address in Contacts. Add one there, then try again."
    }

    /// After the composer sent the message.
    static func inviteSent(_ name: String) -> String { "Invite sent to \(name)." }

    static func inviteLinkCopied(_ name: String) -> String { "Invite link copied. It opens only for \(name)." }

    /// No Messages or Mail on this device: the message went to the clipboard instead.
    static func inviteMessageCopied(_ name: String) -> String {
        "Invite copied. Paste it in a message to \(name). The link opens only for \(name)."
    }

    static func inviteAlreadyPaired(_ name: String) -> String {
        "\(name) has already accepted. Shares reach \(name) straight away."
    }

    /// The line under the button when the invite failed.
    static func inviteError(_ error: any Error, name: String) -> String {
        switch error as? ShareTransportError {
        case .networkUnavailable?, .retryable(_)?: acceptError(.offline)
        case .noAccount?: syncNeeded
        case .quotaExceeded?: "Your iCloud is full. Make room in iCloud, then try again."
        default: "Couldn't invite \(name). Try again."
        }
    }

    /// The message: "Liam shared “Site handover with Karan” with you in Transcribe: https://w2solutions.ai/…".
    static func inviteMessage(sender: String, title: String?, target: ShareTarget?, link: URL) -> String {
        if let title, !title.isEmpty, target != nil {
            return "\(sender) shared “\(title)” with you in Transcribe: \(link.absoluteString)"
        }
        return "\(sender) shares recordings with you in Transcribe: \(link.absoluteString)"
    }

    /// The mail's subject: "Liam shared a recording with you" (a tag or space: "… recordings …").
    static func inviteSubject(sender: String, target: ShareTarget?) -> String {
        switch target?.kind {
        case .recording?: "\(sender) shared a recording with you"
        case .tag?: "\(sender) shared recordings with you"
        case nil: "\(sender) shares recordings with you"
        }
    }
}

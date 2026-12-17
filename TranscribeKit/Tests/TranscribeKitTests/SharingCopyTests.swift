import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Sharing's wording (`sharing-ui.md` "Wording"): every string, singular and plural, the device and network nouns per
/// platform, and no string that says "end-to-end".
@Suite("Sharing UI: wording")
struct SharingCopyTests {
    let phone = SharingCopy(platform: .iPhone), mac = SharingCopy(platform: .mac)

    @Test func levelsAndEntries() {
        #expect(SharingCopy.level(nil) == "Not shared")
        #expect(SharingCopy.level(.summary) == "Summary only")
        #expect(SharingCopy.level(.transcript) == "Transcript and summary")
        #expect(SharingCopy.level(.audio) == "Audio, transcript and summary")
        #expect(ShareLevel.allCases.map(SharingCopy.levelShort) == ["Summary", "Transcript", "Audio"])
        #expect(SharingCopy.defaultLevel == .transcript)
        #expect(SharingCopy.audioNote == "Audio is kept once in your iCloud, however many people you share it with.")
        #expect(phone.shareWith == "Share with…" && mac.shareWith == "Share With…")
        #expect(SharingCopy.tagShare == "Share…" && SharingCopy.settingsTitle == "Sharing")
    }

    @Test func settingsValuesAndPeople() {
        #expect(SharingCopy.settingsValue(people: 0, senders: []) == "None")
        #expect(SharingCopy.settingsValue(people: 1, senders: ["Sam"]) == "1 person")
        #expect(SharingCopy.settingsValue(people: 2, senders: []) == "2 people")
        #expect(SharingCopy.settingsValue(people: 0, senders: ["Sam"]) == "Receiving from Sam")
        #expect(SharingCopy.settingsValue(people: 0, senders: ["Sam", "Priya"]) == "Receiving from Sam and Priya")
        #expect(SharePersonStatus.allCases.map(SharingCopy.personStatus) == ["Not invited", "Invited", "Accepted", "Paused"])
        #expect(SharingCopy.personSubtitle(recordings: 3, tags: ["💼 Work"]) == "3 recordings · 💼 Work")
        #expect(SharingCopy.personSubtitle(recordings: 1, tags: []) == "1 recording")
        #expect(SharingCopy.personSubtitle(recordings: 0, tags: ["💼 Work"]) == "💼 Work")
        #expect(SharingCopy.personSubtitle(recordings: 5, tags: ["A", "B", "C", "D"]) == "5 recordings · A, B +2")
        #expect(SharingCopy.personSubtitle(recordings: 0, tags: []) == "Nothing shared yet")
        #expect(SharingCopy.peopleHeader == "People you share with" && SharingCopy.sharedWithMeHeader == "Shared with me")
        #expect(SharingCopy.addPersonButton == "Add Person…" && SharingCopy.pasteInviteLink == "Paste Invite Link…")
        #expect(SharingCopy.stopReceivingButton == "Stop Receiving…" && SharingCopy.openICloudSettings == "Open iCloud Settings")
    }

    @Test func statusLines() {
        #expect(SharingCopy.syncNeeded == "Turn on Sync with iCloud to share recordings.")
        #expect(SharingCopy.paused.hasPrefix("Sharing is paused while Sync with iCloud is off. The people you share with still see what you shared"))
        #expect(SharingCopy.quotaPaused == "Sharing paused: iCloud storage is full.")
        #expect(SharingCopy.inviteLine("Sam") == "Invite Sam to see what you share.")
        #expect(SharingCopy.waitingLine("Sam") == "Waiting for Sam to accept.")
        #expect(SharingCopy.sendingLine("Sam") == "Sending to Sam…")
        #expect(phone.audioWaits == "Audio waits for Wi-Fi." && mac.audioWaits == "Audio waits for Wi-Fi or Ethernet.")
        #expect(SharingCopy.sent == "Sent")
        #expect(SharingCopy.changedOutside("Sam") == "Sharing with Sam is paused: the invitation was changed outside Transcribe. Anyone added to it, or with its link, can see what you share with Sam; remove them in Manage Invitation… to carry on.")
        #expect(SharingCopy.manageInvitation == "Manage Invitation…")
        #expect(!SharingCopy.accountNotReady.lowercased().contains("signed out"), "an unread account is never called signed out")
    }

    @Test func addPersonAndPersonDetail() {
        #expect(SharingCopy.addPersonTitle == "Add Person" && SharingCopy.theirName == "Their name")
        #expect(SharingCopy.yourName == "Your name" && SharingCopy.theirNameHelp == "Only you see this name.")
        #expect(SharingCopy.yourNameHelp("Sam") == "Shown to Sam with what you share.")
        #expect(SharingCopy.yourNameHelp(nil) == "Shown to them with what you share.")
        #expect(SharingCopy.yourNameAs("Sam") == "Your name as Sam sees it")
        #expect(SharingCopy.invite("Sam") == "Invite Sam…" && SharingCopy.sendInviteAgain == "Send Invite Again…")
        #expect(SharingCopy.inviteButton("Sam", status: .notInvited, changedOutside: false) == "Invite Sam…")
        #expect(SharingCopy.inviteButton("Sam", status: .invited, changedOutside: false) == "Manage Invitation…")
        #expect(SharingCopy.inviteButton("Sam", status: .accepted, changedOutside: false) == "Manage Invitation…")
        #expect(SharingCopy.inviteButton("Sam", status: .paused, changedOutside: true) == "Manage Invitation…")
        #expect(SharingCopy.inviteButton("Sam", status: .notInvited, changedOutside: true) == "Manage Invitation…")
        #expect(SharingCopy.copyInviteLink == "Copy Invite Link" && SharingCopy.linkCopied == "Link copied")
        #expect(SharingCopy.linkNote == "The link works only for the people you invited.")
        #expect(SharingCopy.preparingInvitation == "Preparing invitation…")
        #expect(SharingCopy.inviteFailed == "Couldn't prepare the invitation. Check your connection and try again.")
        #expect(SharingCopy.inviteOnIPhone("Sam") == "This Mac couldn't open the invitation window. Invite Sam from Transcribe on your iPhone.")
        #expect(SharingCopy.stopSharingWith("Sam") == "Stop Sharing with Sam…")
        #expect(SharingCopy.stopSharingTitle("Sam") == "Stop sharing with Sam?")
        #expect(SharingCopy.stopSharingMessage("Sam") == "Sam loses everything you shared, with any summaries Sam made of it. What Sam has already seen or copied can't be taken back.")
        #expect(SharingCopy.stopSharing == "Stop Sharing")
        #expect(SharingCopy.couldntSaveName == "Couldn't save your name. Try again.")
        // Add Person: only a refused name is "too long"; a failed save says so plainly (final review).
        #expect(SharingCopy.addPersonError(StoreError.invalidName, limit: 40) == "Use 40 characters or fewer.")
        #expect(SharingCopy.addPersonError(CocoaError(.fileWriteOutOfSpace), limit: 40)
                == "Couldn't add this person. Try again.")
        #expect(SharingCopy.addPersonError(StoreError.notFound("person"), limit: 40) == SharingCopy.couldntAddPerson)
        #expect(SharingCopy.couldntSaveName != SharingCopy.couldntChangeLevel, "a failed name save is not a level change")
    }

    @Test func sheetUntagMergeDeleteAndRemove() {
        #expect(SharingCopy.shareTitle("Weekly sync") == "Share “Weekly sync”")
        #expect(SharingCopy.alsoThrough("💼 Work", .transcript) == "Also shared through 💼 Work: Transcript and summary")
        #expect(SharingCopy.stillThrough("💼 Work") == "Still shared through 💼 Work.")
        #expect(SharingCopy.unshareTitle("Weekly sync", "Sam") == "Stop sharing “Weekly sync” with Sam?")
        #expect(SharingCopy.unshareMessage("Sam") == "It's removed from Sam's devices, with any summary Sam made of it.")
        #expect(SharingCopy.unshareTagMessage(count: 12, tag: "💼 Work", "Sam")
                == "The 12 recordings tagged 💼 Work are removed from Sam's devices, unless you share them another way.")
        #expect(SharingCopy.unshareTagMessage(count: 1, tag: "💼 Work", "Sam")
                == "The 1 recording tagged 💼 Work is removed from Sam's devices, unless you share it another way.")
        #expect(SharingCopy.unshareTagSomeMessage(count: 1, of: 2, tag: "💼 Work", "Sam")
                == "1 of the 2 recordings tagged 💼 Work is removed from Sam's devices. The other is still shared another way.")
        #expect(SharingCopy.unshareTagSomeMessage(count: 3, of: 5, tag: "💼 Work", "Sam")
                == "3 of the 5 recordings tagged 💼 Work are removed from Sam's devices. The others are still shared another way.")
        #expect(SharingCopy.shareLessTitle("Sam") == "Share less with Sam?")
        #expect(SharingCopy.shareLessMessage("Sam", from: .audio, to: .transcript) == "Sam's copy loses the audio.")
        #expect(SharingCopy.shareLessMessage("Sam", from: .audio, to: .summary) == "Sam's copy loses the transcript and audio.")
        // A transcript-level copy never had audio: it loses the transcript only.
        #expect(SharingCopy.shareLessMessage("Sam", from: .transcript, to: .summary) == "Sam's copy loses the transcript.")
        #expect(SharingCopy.shareLessMessage("Sam", from: .transcript, to: .transcript) == nil)
        // Over several recordings (a tag's), what any of them loses.
        let r = UUID(), p = UUID()
        func loss(_ from: ShareLevel, _ to: ShareLevel?) -> ShareLoss {
            ShareLoss(personID: p, name: "Sam", recordingID: r, from: from, to: to)
        }
        #expect(SharingCopy.shareLessMessage("Sam", losses: [loss(.transcript, .summary)]) == "Sam's copy loses the transcript.")
        #expect(SharingCopy.shareLessMessage("Sam", losses: [loss(.audio, .transcript)]) == "Sam's copy loses the audio.")
        #expect(SharingCopy.shareLessMessage("Sam", losses: [loss(.audio, .transcript), loss(.transcript, .summary)])
                == "Sam's copy loses the transcript and audio.")
        #expect(SharingCopy.shareLessMessage("Sam", losses: [loss(.audio, nil)]) == nil, "a removed copy is not shared less")
        #expect(SharingCopy.couldntChangeLevel == "Couldn't change what you share. Try again.")
        #expect(SharingCopy.shareLessMessage("Sam", from: .summary, to: .audio) == nil)
        // After a tag's partial removal, what the kept copies lose (one, all of several, some of several).
        func lossOf(_ id: UUID, _ from: ShareLevel, _ to: ShareLevel?) -> ShareLoss {
            ShareLoss(personID: p, name: "Sam", recordingID: id, from: from, to: to)
        }
        let (x, y, z) = (UUID(), UUID(), UUID())
        #expect(SharingCopy.othersLoseMessage("Sam", losses: [lossOf(x, .audio, nil), lossOf(y, .audio, .transcript)], kept: 1)
                == "Sam's copy of the other loses the audio.")
        #expect(SharingCopy.othersLoseMessage("Sam", losses: [lossOf(y, .transcript, .summary), lossOf(z, .transcript, .summary)],
                                              kept: 2) == "Sam's copies of the others lose the transcript.")
        #expect(SharingCopy.othersLoseMessage("Sam", losses: [lossOf(y, .audio, .transcript)], kept: 3)
                == "Sam's copy of one of them loses the audio.")
        #expect(SharingCopy.othersLoseMessage("Sam", losses: [lossOf(y, .audio, .summary), lossOf(z, .audio, .transcript)],
                                              kept: 4) == "Sam's copies of 2 of them lose the transcript and audio.")
        #expect(SharingCopy.othersLoseMessage("Sam", losses: [lossOf(x, .audio, nil)], kept: 1) == nil,
                "nothing kept loses anything")
        #expect(SharingCopy.untagMessage(tag: "💼 Work", title: "Weekly sync", people: ["Sam"])
                == "Removing 💼 Work stops sharing “Weekly sync” with Sam.")
        #expect(SharingCopy.untagMessage(tag: "💼 Work", title: "Weekly sync", people: ["Sam", "Priya"])
                == "Removing 💼 Work stops sharing “Weekly sync” with Sam and Priya.")
        #expect(SharingCopy.mergeKeepsShares("Work") == " What you share through “Work” moves to the merged tag.")
        #expect(SharingCopy.deleteAlsoRemoves(["Sam"]) == " It's also removed from Sam's devices.")
        #expect(SharingCopy.deleteAlsoRemoves(["Sam", "Priya"]) == " It's also removed from Sam and Priya's devices.")
        #expect(SharingCopy.deleteAlsoRemoves([]) == "")
        #expect(SharingCopy.deleteTagStops(["Sam"]) == " Sam stops seeing the recordings shared through this tag.")
        #expect(SharingCopy.deleteTagStops(["Sam", "Priya"]) == " Sam and Priya stop seeing the recordings shared through this tag.")
        #expect(SharingCopy.removeCloudPeople(2) == " This also stops sharing with 2 people. They lose the recordings you shared.")
        #expect(SharingCopy.removeCloudPeople(1) == " This also stops sharing with 1 person. They lose the recordings you shared.")
        #expect(SharingCopy.removeCloudPeople(0) == "")
        #expect(SharingCopy.heldTitle(count: 40, name: "Sam") == "Stop sharing 40 recordings with Sam?")
        #expect(SharingCopy.heldTitle(count: 1, name: "Sam") == "Stop sharing 1 recording with Sam?")
        #expect(SharingCopy.heldOneTitle(title: "Weekly sync", name: "Sam") == "Stop sharing “Weekly sync” with Sam?")
        #expect(SharingCopy.heldMessage(.notHere, count: 1, name: "Sam")
                == "It was untagged, deleted or merged on another device or while sync was off.")
        #expect(SharingCopy.heldMessage(.notHere, count: 3, name: "Sam")
                == "They were untagged, deleted or merged on another device or while sync was off.")
        // The brake held the owner's own removals: never blamed on another device (final review).
        #expect(SharingCopy.heldMessage(.brake, count: 30, name: "Sam")
                == "That's more than half of what Sam can see, so Transcribe checks first.")
        #expect(SharingCopy.heldMessage(.both, count: 30, name: "Sam")
                == "Some were untagged, deleted or merged on another device or while sync was off, and together they're more than half of what Sam can see.")
        #expect(SharingCopy.keepSharing == "Keep Sharing")
    }

    @Test func acceptListsRemovalsAndTheSharedTranscript() {
        #expect(SharingCopy.acceptTitle == "Accept shared recordings?")
        #expect(SharingCopy.acceptMessage("Sam") == "Sam invited you to see recordings they share from Transcribe. They appear in your timeline, marked From Sam, on every device signed in to your Apple Account, and stay until Sam stops sharing.")
        #expect(SharingCopy.acceptMessage(nil) == "Someone invited you to see recordings they share from Transcribe. They appear in your timeline, marked with who shared them, on every device signed in to your Apple Account, and stay until they stop sharing.")
        #expect(SharingCopy.acceptError(.notAShare) == "That isn't a Transcribe invitation link.")
        #expect(SharingCopy.acceptError(.unavailable) == "This invitation has ended, or it's for another Apple Account.")
        #expect(SharingCopy.acceptError(.ownShare) == "This is your own share.")
        #expect(SharingCopy.acceptError(.notSignedIn) == "Sign in to iCloud in Settings to accept this invitation.")
        #expect(SharingCopy.acceptError(.offline) == "You're offline. Try again when you're connected.")
        #expect(SharingCopy.accepted("Sam") == "Sam's recordings now show in Recordings.")
        #expect(phone.sharedWithMe == "Shared with me" && mac.sharedWithMe == "Shared with Me")
        #expect(SharingCopy.from(["Sam"]) == "From Sam" && SharingCopy.from(["Sam", "Priya"]) == "From Sam and Priya")
        #expect(SharingCopy.from(["Sam", "Priya", "Alex"]) == "From Sam, Priya and 1 other")
        #expect(SharingCopy.from(["Sam", "Priya", "Alex", "Jo"]) == "From Sam, Priya and 2 others")
        #expect(SharingCopy.nothingYet("Sam") == "Nothing shared by Sam yet.")
        #expect(SharingCopy.listHeader("Sam", count: 3) == "From Sam · 3 recordings")
        #expect(SharingCopy.listHeader("Sam", count: 1) == "From Sam · 1 recording")
        #expect(SharingCopy.removedOne("Sam", title: "Weekly sync") == "Sam stopped sharing “Weekly sync”.")
        #expect(SharingCopy.removedAll("Sam") == "Recordings from Sam are no longer shared with you.")
        #expect(SharingCopy.removedHere("Sam") == "Sam stopped sharing this recording.")
        #expect(SharingCopy.stopReceivingFrom("Sam") == "Stop Receiving from Sam…")
        // The question is the dialog's title, the rest its message (iPhone check, 2026-12-05).
        #expect(SharingCopy.leaveTitle("Sam") == "Stop receiving recordings from Sam?")
        #expect(phone.leaveMessage("Sam") == "They're removed from this iPhone and your other devices, with any summaries you made of them.")
        #expect(mac.leaveMessage("Sam").contains("from this Mac"))
        #expect(SharingCopy.left("Sam") == "You stopped receiving recordings from Sam.")
        let date = ISO8601DateFormatter().date(from: "2026-11-18T14:29:00+11:00")!
        #expect(SharingCopy.fromLine("Sam", date: date, locale: Locale(identifier: "en_AU"),
                                     timeZone: TimeZone(identifier: "Australia/Sydney")!) == "From Sam · Wed 18 Nov · 2:29 pm")
        #expect(SharingCopy.summaryOnlyNote("Sam") == "Sam shared the summary only.")
        #expect(SharingCopy.sendersSummary("Sam") == "Sam's summary" && SharingCopy.summaryFrom("Sam") == "Summary from Sam")
        #expect(phone.cannotSummarise == "This iPhone can't make summaries.")
        #expect(mac.notReadyYet == "Summaries aren't ready on this Mac yet. Try again later.")
        #expect(SharingCopy.summarySyncPaused
                == "Sync with iCloud is paused, so your summary can't be made yet. Check Settings → iCloud.")
        #expect(SharingCopy.sharedLine(["Sam"]) == "Shared with Sam")
        #expect(SharingCopy.sharedLine(["Sam", "Priya"], sending: true) == "Shared with Sam and Priya · Sending…")
        #expect(SharingCopy.sharedLine(["Sam", "Priya", "Alex"], paused: true) == "Shared with Sam, Priya and 1 other · Paused")
    }

    /// No string of sharing's interface says "end-to-end" (CLAUDE.md): every static string and every function's
    /// output with sample names, on both platforms.
    @Test func noStringSaysEndToEnd() {
        var all: [String] = [
            SharingCopy.audioNote, SharingCopy.tagShare, SharingCopy.settingsTitle, SharingCopy.peopleHeader,
            SharingCopy.sharedWithMeHeader, SharingCopy.addPersonButton, SharingCopy.pasteInviteLink,
            SharingCopy.stopReceivingButton, SharingCopy.openICloudSettings, SharingCopy.nothingSharedYet,
            SharingCopy.syncNeeded, SharingCopy.paused, SharingCopy.quotaPaused, SharingCopy.sent,
            SharingCopy.manageInvitation, SharingCopy.accountNotReady, SharingCopy.footnote, SharingCopy.receivingFootnote,
            SharingCopy.addPersonTitle, SharingCopy.theirName, SharingCopy.yourName, SharingCopy.theirNameHelp,
            SharingCopy.create, SharingCopy.cancel, SharingCopy.sendInviteAgain, SharingCopy.copyInviteLink,
            SharingCopy.linkNote, SharingCopy.preparingInvitation, SharingCopy.linkCopied, SharingCopy.inviteFailed,
            SharingCopy.stopSharing, SharingCopy.couldntStopSharing, SharingCopy.done, SharingCopy.shareLess,
            SharingCopy.removeTag, SharingCopy.keepSharing, SharingCopy.acceptTitle,
            SharingCopy.accept, SharingCopy.notNow, SharingCopy.couldntAccept, SharingCopy.pasteTitle,
            SharingCopy.inviteLinkField, SharingCopy.pasteContinue, SharingCopy.updateNeeded, SharingCopy.signedOut, SharingCopy.stopReceiving,
            SharingCopy.couldntLeave, SharingCopy.yourSummary, SharingCopy.summaryNewer, SharingCopy.ownDeclined,
            SharingCopy.summarise, SharingCopy.summariseAgain, SharingCopy.summarising, SharingCopy.tooShort,
            SharingCopy.audioNotArrived, SharingCopy.newerFormat, SharingCopy.fakeInviteTitle, SharingCopy.fakeSend,
            SharingCopy.fakeSendAndAccept, SharingCopy.acceptMessage("Sam"), SharingCopy.acceptMessage(nil),
            SharingCopy.stopSharingMessage("Sam"), SharingCopy.unshareMessage("Sam"), SharingCopy.removeCloudPeople(3),
            SharingCopy.summaryPending("Sam"), SharingCopy.noSenderSummary("Sam"), SharingCopy.senderDeclined("Sam"),
            SharingCopy.couldntChangeLevel, SharingCopy.unshareTagSomeMessage(count: 2, of: 5, tag: "💼 Work", "Sam"),
            SharingCopy.couldntSaveName, SharingCopy.couldntAddPerson, SharingCopy.heldMessage(.brake, count: 30, name: "Sam"),
            SharingCopy.heldMessage(.notHere, count: 1, name: "Sam"), SharingCopy.heldMessage(.both, count: 30, name: "Sam"),
        ]
        for copy in [phone, mac] {
            all += [copy.shareWith, copy.audioWaits, copy.sharedWithMe, copy.leaveMessage("Sam"), SharingCopy.leaveTitle("Sam"), copy.cannotSummarise,
                    copy.notReadyYet]
            all.append(SharingCopy.summarySyncPaused)
        }
        all += ShareAcceptError.allCases.map(SharingCopy.acceptError)
        for text in all {
            #expect(!text.lowercased().contains("end-to-end") && !text.lowercased().contains("end to end"), "\(text)")
            #expect(!text.isEmpty)
        }
    }
}

import Foundation
import Testing
@testable import TranscribeKit

/// The iCloud section's words (`SyncCopy`). Moved here from `DeviceCopyTests.swift` on 2026-12-03 (M13), when
/// summaries joined what syncs and what the removal deletes.

@Suite struct SyncCopyTests {
    static let voices = "Speech is still processed on each device. A voice learned on another device is asked about first (\"Is this Karan?\") until you confirm it here."

    let now = Date(timeIntervalSince1970: 1_795_000_000)

    @Test func statusLines() {
        #expect(SyncCopy.statusLine(.off, now: now) == nil)
        #expect(SyncCopy.statusLine(.idle(lastSync: now.addingTimeInterval(-120)), now: now) == "Up to date · 2 min ago")
        #expect(SyncCopy.statusLine(.idle(lastSync: now.addingTimeInterval(-5)), now: now) == "Up to date · just now")
        #expect(SyncCopy.statusLine(.idle(lastSync: nil), now: now) == "Up to date")
        #expect(SyncCopy.statusLine(.syncing(pending: 12), now: now) == "Waiting to upload 12 items")
        #expect(SyncCopy.statusLine(.syncing(pending: 1), now: now) == "Waiting to upload 1 item")
        #expect(SyncCopy.statusLine(.joining("Adding 4 items to iCloud…"), now: now) == "Adding 4 items to iCloud…")
        #expect(SyncCopy.statusLine(.paused(.noAccount), now: now) == "Not signed in to iCloud")
        #expect(SyncCopy.statusLine(.paused(.quotaFull), now: now) == "iCloud storage is full")
        #expect(SyncCopy.statusLine(.paused(.needsUpdate), now: now) == "Paused: update Transcribe")
        #expect(SyncCopy.statusLine(.paused(.restricted), now: now) == "Sync paused")
        #expect(SyncCopy.statusLine(.paused(.massDelete), now: now, heldDeletes: 30) == "Paused: 30 items were deleted here")
        #expect(SyncCopy.statusLine(.paused(.zoneRemoved), now: now)?.hasPrefix("The iCloud copy was removed on another device") == true)
    }

    @Test func explanationWithSyncAudioOn() {
        for (platform, noun) in [(DevicePlatform.iPhone, "iPhone"), (.iPad, "iPad")] {
            #expect(SyncCopy.explanation(audio: true, platform: platform)
                    == "Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud. Audio moves on Wi-Fi as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage. This \(noun) downloads the last 30 days of audio by itself, and older audio when you open a recording. " + Self.voices)
        }
        #expect(SyncCopy.explanation(audio: true, platform: .mac)
                == "Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud. Audio moves on Wi-Fi or Ethernet as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage. " + Self.voices)
    }

    /// Folders became tags (schema V6): no sentence about what syncs, or what Claude reads, still says "folder", and
    /// every one that lists what syncs names tags.
    @Test func syncAndPrivacyCopySaysTagsNotFolders() {
        var texts: [String] = []
        for platform in DevicePlatform.allCases {
            for audio in [false, true] { texts.append(SyncCopy.explanation(audio: audio, platform: platform)) }
        }
        let copies = DeviceCopyAudioTests.everyCopy + DeviceCopyAlwaysOnTests.everyCopy
        texts += copies.map(\.privacyDetail)
        for text in texts { #expect(!text.localizedCaseInsensitiveContains("folder"), "\(text)") }
        for text in texts where text.contains("speaker labels") { #expect(text.contains("tags"), "\(text)") }
        for c in copies where c.claudeOn && c.platform == .mac {
            #expect(c.privacyDetail.contains("AI apps on this Mac can read your transcripts, summaries, tags and speaker names"))
        }
    }

    @Test func explanationWithSyncAudioOff() {
        for platform in DevicePlatform.allCases {
            #expect(SyncCopy.explanation(audio: false, platform: platform)
                    == "Transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud. With Sync audio off, this \(platform.noun) doesn't upload or download audio, and audio already in iCloud stays there. " + Self.voices)
        }
    }

    /// Final review: sharing ignores the Sync audio switch, so with it off and an audio-level share, or recordings
    /// shared with this account, the explanation never says this device moves no audio.
    @Test func explanationWithSyncAudioOffAndSharing() {
        let base = "Transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud."
        for platform in DevicePlatform.allCases {
            let start = base + " With Sync audio off, this \(platform.noun) doesn't sync its audio, and audio already in iCloud stays there. "
            #expect(SyncCopy.explanation(audio: false, platform: platform, sharesAudio: true)
                    == start + "Audio of recordings you share with their audio still goes through iCloud. " + Self.voices)
            #expect(SyncCopy.explanation(audio: false, platform: platform, receivesShares: true)
                    == start + "Audio others share with you still downloads through iCloud. " + Self.voices)
            #expect(SyncCopy.explanation(audio: false, platform: platform, sharesAudio: true, receivesShares: true)
                    == start + "Audio of recordings you share with their audio, and audio others share with you, still goes through iCloud. " + Self.voices)
            for (shares, receives) in [(true, false), (false, true), (true, true)] {
                let e = SyncCopy.explanation(audio: false, platform: platform, sharesAudio: shares, receivesShares: receives)
                #expect(!e.contains("doesn't upload or download audio"))
                #expect(!e.contains("end-to-end"))
                // Sync audio on already says audio moves: unchanged.
                #expect(SyncCopy.explanation(audio: true, platform: platform, sharesAudio: shares, receivesShares: receives)
                        == SyncCopy.explanation(audio: true, platform: platform))
            }
        }
    }

    @Test func noExplanationSaysAudioNeverMoves() {
        for platform in DevicePlatform.allCases {
            for audio in [false, true] {
                let e = SyncCopy.explanation(audio: audio, platform: platform)
                for phrase in ["Audio stays", "never syncs", "never leaves", "audio from the device that recorded it", "end-to-end"] {
                    #expect(!e.contains(phrase), "\(platform) audio \(audio): “\(e)” says “\(phrase)”")
                }
            }
        }
    }

    @Test func removeFailedSaysSomeAudioMayBeGone() {
        #expect(SyncCopy.removeFailed
                == "Couldn't remove the iCloud copy. Some audio may already have been removed. Check your connection and try again.")
        #expect(SyncCopy.downloadAudioFirst == "Download Audio First")
        #expect(SyncCopy.audioToggleTitle == "Sync audio")
        #expect(SyncCopy.audioNow == "Sync Audio Now")
    }

    @Test func footer() {
        let off = DeviceCopy(platform: .mac), on = DeviceCopy(platform: .mac, syncOn: true)
        #expect(SyncCopy.footer(.off, copy: off) == "On-device. Nothing is uploaded.")
        #expect(SyncCopy.footer(.idle(lastSync: nil), copy: on) == "Transcribed on-device · synced with iCloud")
        #expect(SyncCopy.footer(.paused(.noAccount), copy: on) == "Not signed in to iCloud")
        #expect(SyncCopy.footer(.paused(.zoneRemoved), copy: on) == "iCloud sync paused")
    }

    // MARK: Summaries (M13)

    /// Every sentence that lists what syncs names summaries, next to transcripts.
    @Test func whatSyncsNamesSummaries() {
        for platform in DevicePlatform.allCases {
            #expect(SyncCopy.explanation(audio: true, platform: platform)
                .hasPrefix("Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud."))
            #expect(SyncCopy.explanation(audio: false, platform: platform)
                .hasPrefix("Transcripts, summaries, speaker labels, tags and voice profiles sync through your private iCloud."))
        }
    }

    /// Remove iCloud Copy deletes the summaries in iCloud too, and says so first, in every variant.
    @Test func removeMessageNamesSummaries() {
        let start = "Transcripts, summaries, audio and voices are deleted from iCloud, and sync turns off on this device. "
        for platform in DevicePlatform.allCases {
            for cloudOnly in [0, 1, 3] {
                for availability in [AudioDownloadAvailability.available, .syncAudioOff, .syncPaused] {
                    let message = SyncCopy.removeMessage(cloudOnly: cloudOnly, platform: platform, availability: availability)
                    #expect(message.hasPrefix(start), "\(platform) \(cloudOnly) \(availability): \(message)")
                    #expect(!message.contains("end-to-end"))
                }
            }
        }
    }

    /// Turning sync off deletes nothing, so the leave message lists nothing that goes, and still promises that this
    /// device keeps its library (summaries included) either way: unchanged by summaries.
    @Test func leaveMessageKeepsTheLibraryAndListsNothingDeleted() {
        for platform in DevicePlatform.allCases {
            for cloudOnly in [0, 1, 3] {
                for availability in [AudioDownloadAvailability.available, .syncAudioOff, .syncPaused] {
                    let message = SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform, availability: availability)
                    #expect(message.hasPrefix("This device keeps its library"), "\(message)")
                    #expect(!message.contains("Transcripts,") && !message.contains("summaries"), "\(message)")
                    #expect(message.hasSuffix(" Your other devices keep syncing with the iCloud copy unless you remove it."))
                    #expect(!message.contains("end-to-end"))
                }
            }
        }
    }
    /// Remove iCloud Copy deletes every share zone too, so its message names how many people lose what they were sent
    /// (`SharingCopy.removeCloudPeople`), singular and plural, after the rest of the message; with nobody shared with
    /// it says nothing about sharing.
    @Test func removeMessageCountsPeople() {
        for platform in DevicePlatform.allCases {
            for availability in [AudioDownloadAvailability.available, .syncAudioOff, .syncPaused] {
                let plain = SyncCopy.removeMessage(cloudOnly: 1, platform: platform, availability: availability)
                #expect(SyncCopy.removeMessage(cloudOnly: 1, platform: platform, availability: availability,
                                               sharingPeople: 0) == plain)
                #expect(!plain.contains("sharing"))
                #expect(SyncCopy.removeMessage(cloudOnly: 1, platform: platform, availability: availability,
                                               sharingPeople: 1)
                        == plain + " This also stops sharing with 1 person. They lose the recordings you shared.")
                #expect(SyncCopy.removeMessage(cloudOnly: 1, platform: platform, availability: availability,
                                               sharingPeople: 2)
                        == plain + " This also stops sharing with 2 people. They lose the recordings you shared.")
            }
        }
    }

    /// The leave dialog's "Also Remove from iCloud" deletes the share zones as Remove iCloud Copy does, so the leave
    /// message names the people too (the view passes 0 when that button is not offered).
    @Test func leaveMessageCountsPeople() {
        for platform in DevicePlatform.allCases {
            for cloudOnly in [0, 3] {
                let plain = SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform)
                #expect(SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform, sharingPeople: 0) == plain)
                #expect(SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform, sharingPeople: 1)
                        == plain + " This also stops sharing with 1 person. They lose the recordings you shared.")
                #expect(SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform, availability: .syncPaused,
                                              sharingPeople: 3)
                        .hasSuffix("unless you remove it. This also stops sharing with 3 people. They lose the recordings you shared."))
                #expect(!SyncCopy.leaveMessage(cloudOnly: cloudOnly, platform: platform, sharingPeople: 2)
                    .contains("end-to-end"))
            }
        }
    }
}

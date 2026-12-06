import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// What the real transports send for one stored copy of shared audio (`one-copy` design, section 4, the operations
/// table): every request's `CKOperationGroup` name and every fetch's `desiredKeys`, taken from the functions each
/// request reads them from. Nothing here reaches CloudKit.
@Suite("CloudKit: audio zone and record-level share requests")
struct CloudKitShareTransportTests {
    /// Every row of the table: the audio transfer's requests, then the share transport's.
    @Test func desiredKeysPerAudioShareOperation() {
        typealias A = CloudKitAudioTransfer
        let metadata = ["bytes", "sha256", "format", "duration", "sv"]
        // ensureAudioZone, upload, probe (both places), download, deletes, listings, the `rec.` check.
        #expect(A.group(for: .zoneSave) == "audio-zone")
        #expect(A.group(for: .upload) == "audio-upload")
        #expect(A.group(for: .probe) == "audio-probe" && A.desiredKeys(for: .probe) == metadata)
        #expect(A.group(for: .probeFully) == "audio-probe" && A.desiredKeys(for: .probeFully) == nil)
        #expect(A.group(for: .download) == "audio-download" && A.desiredKeys(for: .download) == nil)
        #expect(A.group(for: .delete) == "audio-delete" && A.group(for: .deleteLegacy) == "audio-delete")
        #expect(A.group(for: .zoneDelete) == "audio-delete")
        #expect(A.group(for: .listAudio) == "audio-list" && A.desiredKeys(for: .listAudio) == [])
        #expect(A.group(for: .listLegacy) == "audio-list" && A.desiredKeys(for: .listLegacy) == ["sv"])
        #expect(A.group(for: .recordingCheck) == "audio-check" && A.desiredKeys(for: .recordingCheck) == [])
        // Only the download and the full probe fetch the asset.
        for op in A.Op.allCases {
            let asksForAsset = A.desiredKeys(for: op).map { $0.contains("audio") } ?? true
            #expect(asksForAsset == (op == .download || op == .probeFully), "\(op)")
        }

        typealias S = CloudKitShareTransport
        // fetchAudioShares: the feed with no keys, then the changed shares by id with every key (a share has no asset).
        #expect(S.audioGroup(for: .fetchShares) == "audio-share")
        #expect(S.desiredKeys(forAudio: .shareFeed) == [])
        #expect(S.desiredKeys(forAudio: .shareRead) == nil)
        // ensureAudioShare: the root with system fields only, so its save never carries the asset.
        #expect(S.audioGroup(for: .ensureShare) == "audio-share" && S.desiredKeys(forAudio: .rootRead) == [])
        // setAudioShareParticipants and deleteAudioShare.
        #expect(S.audioGroup(for: .setParticipants) == "audio-share" && S.desiredKeys(forAudio: .participantShareRead) == nil)
        #expect(S.audioGroup(for: .deleteShare) == "audio-share")
        // The recipient: accept, the download from the owner's `Audio` zone (the asset and every scalar), leave.
        #expect(S.audioGroup(for: .accept) == "audio-share-accept")
        #expect(S.audioGroup(for: .ownerDownload) == "shared-audio")
        #expect(S.desiredKeys(forAudio: .ownerDownload) == ["audio"] + metadata)
        #expect(S.audioGroup(for: .leave) == "share-leave" && S.desiredKeys(forAudio: .leaveFeed) == [])
        for fetch in S.AudioShareFetch.allCases {
            let asksForAsset = S.desiredKeys(forAudio: fetch)?.contains("audio") ?? false
            #expect(asksForAsset == (fetch == .ownerDownload), "\(fetch)")
        }
        // The pointer write is the existing `share-write` with every `SharedAudio` key, `url` included.
        #expect(ShareRecordType.audio.allKeys.contains("url"))
        #expect(ShareFetchKeys.recipient.contains("url") && !ShareFetchKeys.recipient.contains("audio"))
    }

    @Test func aParticipantsIdentityIsItsUserRecordName() {
        let share = CKShare(rootRecord: CKRecord(recordType: "AudioFile",
                                                 recordID: CKAudioCodec().recordID(UUID(), in: .audio)))
        let state = CKShareCodec.audioShareState(share, recordingID: UUID())
        // A new share lists only its owner.
        #expect(state.others.isEmpty && state.identities.isEmpty && !state.hasUnreadableIdentity)
        let identity = ShareParticipantIdentity(userRecordName: "_secret")
        // An identity never prints its name.
        #expect("\(identity)" == "identity" && String(reflecting: identity) == "identity")
        #expect(CKShareCodec.audioShareTitle == "Transcribe audio")
    }

    @Test func tooManyParticipantsHasItsOwnError() {
        #expect(CKShareCodec.transportError(CKError(.tooManyParticipants)) == .tooManyParticipants)
        #expect(!ShareTransportError.tooManyParticipants.isTransient)
    }

    @Test func withoutAnEntitlementNoAudioShareRequestTouchesCloudKit() async throws {
        try #require(!AccountObserver.hasContainerEntitlement(CloudKitTransport.containerIdentifier))
        let transport = CloudKitShareTransport()
        let id = UUID()
        let owner = SharedZoneID(zoneName: ShareZoneName.zoneName(personID: UUID()), ownerName: "_owner")
        let options = AudioTransferOptions(userInitiated: true, allowsMetered: true, expectedBytes: 0)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("audio-share-noaccount-\(UUID().uuidString).m4a")
        let who = ShareParticipantIdentity(userRecordName: "_someone")
        await #expect(throws: ShareTransportError.noAccount) { try await transport.fetchAudioShares(since: nil) }
        await #expect(throws: ShareTransportError.noAccount) { try await transport.ensureAudioShare(id) }
        await #expect(throws: ShareTransportError.noAccount) {
            try await transport.setAudioShareParticipants(id, add: [who], remove: [])
        }
        await #expect(throws: ShareTransportError.noAccount) { try await transport.deleteAudioShare(id) }
        await #expect(throws: ShareAcceptError.notSignedIn) {
            try await transport.acceptAudioShare(url: URL(string: "https://www.icloud.com/share/0abc")!, owner: owner)
        }
        await #expect(throws: ShareTransportError.noAccount) {
            try await transport.downloadAudioFromOwner(owner, recordingID: id, to: file, options: options) { _ in }
        }
        await #expect(throws: ShareTransportError.noAccount) { try await transport.leaveAudioShares(owner: owner) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// CloudKit's errors are mapped once for sharing (`CKShareCodec.transportError`, `acceptError`), a probe says "gone"
/// only for a zone that is really gone, the system UI's reports become one `InviteOutcome`, and without the container
/// entitlement the real transport never touches CloudKit.
@Suite("CloudKit: sharing errors")
struct CloudSharingErrorMapTests {
    static func ck(_ code: CKError.Code, retryAfter: Double? = nil) -> CKError {
        var info: [String: Any] = [:]
        if let retryAfter { info[CKErrorRetryAfterKey] = retryAfter }
        return CKError(code, userInfo: info)
    }

    @Test func transportErrors() {
        let map = CKShareCodec.transportError
        #expect(map(Self.ck(.zoneNotFound)) == .zoneMissing)
        #expect(map(Self.ck(.userDeletedZone)) == .zoneMissing)
        #expect(map(Self.ck(.unknownItem)) == .notFound)
        #expect(map(Self.ck(.quotaExceeded)) == .quotaExceeded)
        #expect(map(Self.ck(.limitExceeded)) == .tooLarge)
        #expect(map(Self.ck(.permissionFailure)) == .permissionFailure)
        #expect(map(Self.ck(.serverRecordChanged)) == .alreadyExists)
        #expect(map(Self.ck(.networkUnavailable)) == .networkUnavailable)
        #expect(map(Self.ck(.serviceUnavailable, retryAfter: 30)) == .retryable(retryAfter: 30))
        #expect(map(Self.ck(.requestRateLimited)) == .retryable(retryAfter: nil))
        #expect(map(Self.ck(.zoneBusy)) == .retryable(retryAfter: nil))
        #expect(map(Self.ck(.networkFailure)) == .retryable(retryAfter: nil))
        #expect(map(Self.ck(.notAuthenticated)) == .noAccount)
        #expect(map(Self.ck(.accountTemporarilyUnavailable)) == .noAccount)
        #expect(map(Self.ck(.operationCancelled)) == .cancelled)
        #expect(map(CancellationError()) == .cancelled)
        #expect(map(Self.ck(.changeTokenExpired)) == .other(code: CKError.Code.changeTokenExpired.rawValue))
        #expect(map(ShareTransportError.corrupt) == .corrupt)
        // A partial failure reports its first real item error, not "batch request failed".
        let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            CKRecord.ID(recordName: "a"): Self.ck(.batchRequestFailed),
            CKRecord.ID(recordName: "b"): Self.ck(.quotaExceeded),
        ]])
        #expect(map(partial) == .quotaExceeded)
        // Only transient errors retry by themselves: none of them ever removes anything.
        #expect(ShareTransportError.retryable(retryAfter: nil).isTransient)
        #expect(ShareTransportError.networkUnavailable.isTransient)
        #expect(!ShareTransportError.zoneMissing.isTransient && !ShareTransportError.permissionFailure.isTransient)
    }

    @Test func acceptErrorsUseTheSheetsWords() {
        let map = CKShareCodec.acceptError
        #expect(map(Self.ck(.notAuthenticated)) == .notSignedIn)
        #expect(map(Self.ck(.accountTemporarilyUnavailable)) == .notSignedIn)
        #expect(map(Self.ck(.networkUnavailable)) == .offline)
        #expect(map(Self.ck(.networkFailure)) == .offline)
        #expect(map(Self.ck(.serviceUnavailable)) == .offline)
        #expect(map(Self.ck(.unknownItem)) == .unavailable)          // ended, or for another account
        #expect(map(Self.ck(.permissionFailure)) == .unavailable)
        #expect(map(Self.ck(.participantMayNeedVerification)) == .unavailable)
        #expect(map(Self.ck(.invalidArguments)) == .notAShare)
        #expect(map(Self.ck(.badContainer)) == .notAShare)
        #expect(map(URLError(.notConnectedToInternet)) == .offline)
        #expect(map(ShareAcceptError.ownShare) == .ownShare)
        // Another app's container is never a Transcribe invitation.
        #expect(CKShareCodec.isOurs(containerIdentifier: "iCloud.ai.w2solutions.transcribe"))
        #expect(!CKShareCodec.isOurs(containerIdentifier: "iCloud.com.example.notes"))
    }

    @Test func onlyAMissingZoneProbesAsGone() {
        #expect(CloudKitShareTransport.probe(.success(())) == .present)
        #expect(CloudKitShareTransport.probe(.failure(Self.ck(.zoneNotFound))) == .gone)
        #expect(CloudKitShareTransport.probe(.failure(Self.ck(.userDeletedZone))) == .gone)
        for code: CKError.Code in [.networkUnavailable, .permissionFailure, .notAuthenticated, .serviceUnavailable, .unknownItem] {
            #expect(CloudKitShareTransport.probe(.failure(Self.ck(code))) == .unknown)
        }
        #expect(CloudKitShareTransport.probe(nil) == .unknown)
    }

    @Test func theSystemUIsReportsBecomeOneOutcome() {
        let outcome = CloudSharingPresenter.outcome
        #expect(outcome(true, true, false) == .stoppedSharing)
        #expect(outcome(true, false, true) == .saved)
        #expect(outcome(false, false, true) == .failed)
        #expect(outcome(false, false, false) == .cancelled)
    }

    @Test func withoutAnEntitlementNothingTouchesCloudKit() async throws {
        try #require(!AccountObserver.hasContainerEntitlement(CloudKitTransport.containerIdentifier))
        let transport = CloudKitShareTransport()
        let zone = ShareZoneName.zoneName(personID: UUID())
        let shared = SharedZoneID(zoneName: zone, ownerName: "_owner")
        let options = AudioTransferOptions(userInitiated: true, allowsMetered: true, expectedBytes: 0)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("share-noaccount-\(UUID().uuidString).m4a")
        #expect(await transport.accountHash() == nil)
        for _ in 0 ..< 2 {
            await #expect(throws: ShareTransportError.noAccount) { try await transport.ensureZone(zone) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.ensureZoneShare(zone) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.fetchOwned(zone, since: nil) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.write(zone, saves: [], deletes: []) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.listOwnedShareZones() }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.personExists(UUID()) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.fetchSharedDatabase(since: nil) }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.fetchSharedZone(shared, since: nil) }
            await #expect(throws: ShareTransportError.noAccount) {
                try await transport.downloadSharedAudio(shared, recordingID: UUID(), to: file, options: options) { _ in }
            }
            await #expect(throws: ShareTransportError.noAccount) { try await transport.leaveShare(shared) }
            await #expect(throws: ShareAcceptError.notSignedIn) {
                try await transport.invitation(forLink: URL(string: "https://www.icloud.com/share/0abc")!)
            }
            #expect(await transport.probeSharedZone(shared) == .unknown)
            await transport.ensureSharedSubscription()
        }
        // A fake invitation is not a CloudKit one.
        await #expect(throws: ShareAcceptError.notAShare) { try await transport.accept(.fake(ownerAccount: "a", zoneName: zone)) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

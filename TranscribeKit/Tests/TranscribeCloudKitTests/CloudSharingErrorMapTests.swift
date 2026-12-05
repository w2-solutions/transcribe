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

    /// The audio helpers the share transport reuses throw `AudioTransferError`: an operation that ended with no
    /// result, or a staged file that vanished, retries; nothing of it becomes a hard `.other`.
    @Test func audioHelperErrorsKeepTheirMeaning() {
        let map = CKShareCodec.transportError
        #expect(map(AudioTransferError.retryable(retryAfter: nil)) == .retryable(retryAfter: nil))
        #expect(map(AudioTransferError.retryable(retryAfter: 5)) == .retryable(retryAfter: 5))
        #expect(map(AudioTransferError.retryable(retryAfter: nil)).isTransient)
        #expect(map(AudioTransferError.sourceChanged) == .retryable(retryAfter: nil))
        #expect(map(AudioTransferError.networkUnavailable) == .networkUnavailable)
        #expect(map(AudioTransferError.quotaExceeded) == .quotaExceeded)
        #expect(map(AudioTransferError.zoneMissing) == .zoneMissing)
        #expect(map(AudioTransferError.notFound) == .notFound)
        #expect(map(AudioTransferError.tooLarge) == .tooLarge)
        #expect(map(AudioTransferError.cancelled) == .cancelled)
        #expect(map(AudioTransferError.noAccount) == .noAccount)
        #expect(map(AudioTransferError.other(code: 7)) == .other(code: 7))
    }

    @Test func onlyDeletedAndPurgedZonesAreRemovals() {
        #expect(CloudKitShareTransport.deletionReason(.deleted) == .deleted)
        #expect(CloudKitShareTransport.deletionReason(.purged) == .purged)
        #expect(CloudKitShareTransport.deletionReason(.encryptedDataReset) == .encryptedDataReset)
        #expect(!CloudKitShareTransport.deletionReason(.encryptedDataReset).removes)
    }

    /// Share metadata and accept operations key their partial errors by share URL or metadata: the log detail names
    /// only record and zone ids, never the link.
    @Test func errorDetailsNeverCarryALink() {
        let url = URL(string: "https://www.icloud.com/share/0secretLINK")!
        let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            url as NSURL: Self.ck(.unknownItem),
            CKRecord.ID(recordName: "xr.B0000000-0000-4000-8000-00000000000B"): Self.ck(.zoneBusy),
        ] as [AnyHashable: Any]])
        let detail = CloudKitShareTransport.detail(partial)
        #expect(!detail.contains("0secretLINK") && !detail.contains("icloud.com"))
        #expect(detail.contains("item=11 unknownItem"))
        #expect(detail.contains("xr.B0000000-0000-4000-8000-00000000000B=23 zoneBusy"))
        #expect(CloudKitShareTransport.detail(URLError(.notConnectedToInternet)).isEmpty)
    }

    /// No readable user record id means no account: never a hash cached earlier, which may be another account's.
    @Test func anUnreadableAccountIsNoAccount() {
        let id = CKRecord.ID(recordName: "_abc123")
        #expect(CloudKitShareTransport.accountHash(available: true, userRecordID: id) == AccountObserver.hash(id))
        #expect(CloudKitShareTransport.accountHash(available: true, userRecordID: id)
            == SharedZoneID.ownerKey(ownerName: "_abc123"))   // the owner key recipients derive
        #expect(CloudKitShareTransport.accountHash(available: true, userRecordID: nil) == nil)
        #expect(CloudKitShareTransport.accountHash(available: false, userRecordID: id) == nil)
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

    /// The Mac's `didCompleteForItems` error: the user's cancel is `.cancelled`, any other error `.failed`, a save or
    /// Stop Sharing wins over either; the log line holds the domain and code only (2026-12-05).
    @Test func theUsersCancelIsNoFailure() {
        let cancel = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError,
                             userInfo: [NSLocalizedDescriptionKey: "Sam Person"])
        let other = NSError(domain: CKError.errorDomain, code: CKError.Code.networkFailure.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Sam Person",
                                       NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: -1009)])
        #expect(CloudSharingPresenter.isUserCancel(cancel))
        #expect(!CloudSharingPresenter.isUserCancel(other))
        #expect(CloudSharingPresenter.outcomeAtEnd(saved: false, stopped: false, error: cancel) == .cancelled)
        #expect(CloudSharingPresenter.outcomeAtEnd(saved: false, stopped: false, error: other) == .failed)
        #expect(CloudSharingPresenter.outcomeAtEnd(saved: false, stopped: false, error: nil) == .cancelled)
        #expect(CloudSharingPresenter.outcomeAtEnd(saved: true, stopped: false, error: other) == .saved)
        #expect(CloudSharingPresenter.outcomeAtEnd(saved: false, stopped: true, error: cancel) == .stoppedSharing)
        let line = CloudSharingPresenter.logCode(other)
        #expect(line == "\(CKError.errorDomain) \(CKError.Code.networkFailure.rawValue) (underlying \(NSURLErrorDomain) -1009)")
        #expect(!line.contains("Sam"))
    }

    /// The iOS controller's wait ends whenever it has left for good, never while a sheet it presented covers it.
    @Test func theSharingControllerIsGoneOnlyWhenNoLongerPresented() {
        let gone = CloudSharingPresenter.isGone
        #expect(!gone(false, false, true, true))   // covered by Messages or Mail: still presented
        #expect(gone(true, false, true, true))     // dismissed
        #expect(gone(false, true, true, true))     // moved out of a parent
        #expect(gone(false, false, false, false))  // its presenter is gone
        #expect(gone(false, false, true, false))   // its presenter was dismissed with it
        // It is presented from the topmost controller, so a sheet already up never makes UIKit refuse.
        final class Node { var above: Node?; init(_ above: Node? = nil) { self.above = above } }
        let sheet = Node(), root = Node(Node(sheet))
        #expect(CloudSharingPresenter.topmost(from: root) { $0.above } === sheet)
        #expect(CloudSharingPresenter.topmost(from: sheet) { $0.above } === sheet)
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
                try await transport.downloadAudioFromOwner(shared, recordingID: UUID(), to: file, options: options) { _ in }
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

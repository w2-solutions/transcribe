import CloudKit
import Foundation
import Testing
@testable import TranscribeCloudKit
@testable import TranscribeKit

/// The temporary sharing test (`sharing-status.md`, 2026-12-05), as far as it can be tested without iCloud: its names
/// stay out of the real sharing code's way, its log carries no identities, its files are what it says, and without the
/// container entitlement every step only logs.
@Suite("CloudKit: sharing probe")
struct SharingProbeTests {
    @Test func theProbeNamesAreNeverOurs() {
        #expect(SharingProbe.zoneName == "Probe-Audio")
        #expect(!SharingProbe.zoneName.hasPrefix(ShareZoneName.prefix))
        #expect(!ShareZoneName.isShareZone(SharingProbe.zoneName))
        #expect(ShareZoneName.personID(zoneName: SharingProbe.zoneName) == nil)
        // The pointer and every probe record name parse as nil, so neither side of sharing takes them.
        #expect(ShareRecordName(SharingProbe.pointerName) == nil)
        for method in SharingProbe.Method.allCases {
            #expect(ShareRecordName("\(SharingProbe.recordPrefix)\(method.rawValue).\(UUID().uuidString)") == nil)
        }
        for file in SharingProbe.QuotaFile.allCases { #expect(ShareRecordName(file.recordName) == nil) }
        #expect(SharingProbe.pointerName.hasPrefix(SharingProbe.recordPrefix))
    }

    /// The order O2 tries them in: the two lookups, then the zone share's own participant object, then the one-time
    /// link last (whoever opens it first takes the place).
    @Test func theMethodsAndTheirOrder() {
        #expect(SharingProbe.Method.allCases.map(\.rawValue) == ["uid", "lookup", "onetime", "reuse"])
    }

    /// The codec reads the pointer like any record of a known type, but its name is not ours: nothing applies it.
    @Test func thePointerDecodesWithNoName() throws {
        let zone = CKRecordZone.ID(zoneName: ShareZoneName.zoneName(personID: UUID()), ownerName: "_owner")
        let record = CKRecord(recordType: ShareRecordType.info.rawValue,
                              recordID: CKRecord.ID(recordName: SharingProbe.pointerName, zoneID: zone))
        record[ShareKey.sv] = NSNumber(value: 1)
        record.encryptedValues[ShareKey.senderName] = "{\"v\":1,\"items\":[]}" as NSString
        record.encryptedValues[ShareKey.contentHash] = "probe" as NSString
        let decoded = try CKShareCodec().decode(record, keys: ShareFetchKeys.recipient)
        #expect(decoded.name == nil)
        #expect(decoded.recordType == ShareRecordType.info.rawValue)
    }

    @Test func aLinkIsLoggedAsItsHostAndLengthOnly() throws {
        let url = try #require(URL(string: "https://www.icloud.com/share/0abcDEFghiJKLmnoPQRstuVWX#Transcribe"))
        let text = SharingProbe.describe(url: url)
        #expect(text == "link host www.icloud.com, length \(url.absoluteString.count)")
        #expect(!text.contains("0abc") && !text.contains("share/"))
        #expect(SharingProbe.describe(url: nil) == "no link")
    }

    @Test func aLookupIsLoggedAsWordsOnly() {
        #expect(SharingProbe.lookupKind(nil) == "none")
        let email = CKUserIdentity.LookupInfo(emailAddress: "someone@example.com")
        #expect(SharingProbe.lookupKind(email) == "email")
        let phone = CKUserIdentity.LookupInfo(phoneNumber: "+61400000000")
        #expect(SharingProbe.lookupKind(phone) == "phone")
        let uid = CKUserIdentity.LookupInfo(userRecordID: CKRecord.ID(recordName: "_abcdef"))
        #expect(SharingProbe.lookupKind(uid) == "recordID")
    }

    @Test func errorsNameOnlyCodesAndSafeNames() {
        let zone = CKRecordZone.ID(zoneName: SharingProbe.zoneName, ownerName: CKCurrentUserDefaultName)
        let probeID = CKRecord.ID(recordName: "probe.uid.X", zoneID: zone)
        let otherID = CKRecord.ID(recordName: "Share-7F0C-something-private", zoneID: zone)
        let error = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            probeID: CKError(.participantMayNeedVerification),
            otherID: CKError(.permissionFailure),
        ]])
        let text = SharingProbe.describe(error)
        #expect(text.contains("CKError 2 partialFailure"))
        #expect(text.contains("probe.uid.X=33 participantMayNeedVerification"))
        #expect(text.contains("record=10 permissionFailure"))
        #expect(!text.contains("7F0C"))
        #expect(SharingProbe.describe(NSError(domain: "SomeDomain", code: 7, userInfo: [NSLocalizedDescriptionKey: "a@b.c"]))
            == "SomeDomain 7")
    }

    @Test func thePointerRoundTrips() throws {
        let pointer = SharingProbe.Pointer(items: [
            .init(method: "uid", url: "https://www.icloud.com/share/abc", root: "probe.uid.1", added: true, bytes: 1_000_000,
                  sha256: String(repeating: "a", count: 64)),
            .init(method: "onetime", url: nil, root: "probe.onetime.2", added: false, bytes: 1_000_000,
                  sha256: String(repeating: "b", count: 64)),
        ])
        let json = try #require(SharingProbe.encodePointer(pointer))
        #expect(SharingProbe.decodePointer(json) == pointer)
        #expect(SharingProbe.decodePointer("not json") == nil)
    }

    /// The storage test's file is the same bytes every time (so A and B are identical across launches); the random
    /// one is not.
    @Test func theSeededFileIsTheSameEveryTime() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("probe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let count = 2 * (1 << 20) + 13   // more than one chunk, and a tail that is not a whole word
        let a = try SharingProbe.writeSeededFile(to: folder.appendingPathComponent("a"), count: count, seed: 42)
        let b = try SharingProbe.writeSeededFile(to: folder.appendingPathComponent("b"), count: count, seed: 42)
        let c = try SharingProbe.writeSeededFile(to: folder.appendingPathComponent("c"), count: count, seed: 43)
        #expect(a.bytes == Int64(count) && a == b && a.sha256 != c.sha256)
        let data = try Data(contentsOf: folder.appendingPathComponent("a"))
        #expect(data.count == count && SHA256Hex.of(data) == a.sha256)
        let r1 = try SharingProbe.writeRandomFile(to: folder.appendingPathComponent("r1"), count: 1_000)
        let r2 = try SharingProbe.writeRandomFile(to: folder.appendingPathComponent("r2"), count: 1_000)
        #expect(r1.bytes == 1_000 && r1.sha256 != r2.sha256)
    }

    @Test func theRecordUsesOnlyDeployedFields() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("probe-fields-\(UUID().uuidString)")
        let record = SharingProbe.audioRecord(name: "probe.uid.1", file: file, bytes: 5, sha256: "ab")
        #expect(record.recordType == ShareRecordType.audio.rawValue)
        #expect(record.recordID.zoneID.zoneName == SharingProbe.zoneName)
        let keys = Set(record.allKeys()).union(record.encryptedValues.allKeys())
        // Every `SharedAudio` field deployed when the probe was written; `url` (2026-12-05) is in neither environment.
        #expect(keys == Set(CKShareCodec.kinds(.audio).keys).subtracting([ShareKey.url]))
        for key in keys where !CKShareCodec.isPlain(key, of: .audio) {
            #expect(record.encryptedValues[key] != nil, "\(key) is encrypted, as deployed")
        }
    }

    @Test func theLogHeaderNamesNoPerson() {
        let header = SharingProbe.header(now: Date(timeIntervalSince1970: 0))
        #expect(header.hasPrefix("Sharing test log. App "))
        #expect(header.hasSuffix("1970-01-01T00:00:00Z"))
        #expect(header.contains("iCloud "))
    }

    /// `swift test` has no container entitlement: every step logs that and touches nothing.
    @Test func withoutAnEntitlementEveryStepOnlyLogs() async throws {
        try #require(!AccountObserver.hasContainerEntitlement(CloudKitTransport.containerIdentifier))
        let probe = SharingProbe()
        #expect(await probe.readPeople().isEmpty)
        await probe.shareTestFiles(zoneName: ShareZoneName.zoneName(personID: UUID()))
        await probe.shareTestFiles(zoneName: "Library")
        await probe.removeFromTestFiles()
        await probe.cleanUp()
        await probe.check()
        #expect(await !probe.isRunning())
        let lines = await probe.logLines()
        #expect(lines.first?.hasPrefix("Sharing test log.") == true)
        #expect(lines.filter { $0.hasPrefix("no iCloud container entitlement") }.count == 4)
        #expect(lines.contains { $0.contains("Run O1 Read people first") })
        #expect(lines.contains { $0 == "O2: Library is not a share zone; nothing done" })
        #expect(lines.filter { $0.hasSuffix(": finished") }.count == 6)
        #expect(!lines.contains { $0.contains("timed out") })
    }

    @Test func theLogSurvivesInItsFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("probe-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("SharingProbe.log")
        // No entitlement in tests, so a step only logs.
        let first = SharingProbe(containerIdentifier: "iCloud.test.none", logFile: file)
        await first.cleanUp()
        let before = await first.logLines()
        #expect(before.count >= 3)
        let second = SharingProbe(containerIdentifier: "iCloud.test.none", logFile: file)
        let after = await second.logLines()
        #expect(Array(after.prefix(before.count)) == before)
        #expect(after.contains("— the app was opened again —"))
        #expect(after.last?.hasPrefix("Sharing test log.") == true)
    }

    @Test func anObjectiveCExceptionIsCaughtAndLoggedWithoutIdentities() throws {
        #expect(SharingProbe.guarded { } == nil)
        let caught = SharingProbe.guarded {
            NSException(name: .invalidArgumentException,
                        reason: "Cannot remove <CKShareParticipant: 0x1234; email=someone@example.com> for someone@example.com +61400123456 from share",
                        userInfo: nil).raise()
        }
        let text = try #require(caught)
        #expect(text.hasPrefix("exception NSInvalidArgumentException: "))
        #expect(!text.contains("@"))
        #expect(!text.contains("61400123456"))
        #expect(text.contains("Cannot remove <object> for <address> <number> from share"))
        #expect(SharingProbe.safeReason(nil) == "no reason given")
        #expect(SharingProbe.safeReason(String(repeating: "a ", count: 400)).count == 200)
    }
}

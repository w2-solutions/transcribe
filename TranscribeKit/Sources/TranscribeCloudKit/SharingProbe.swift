import CloudKit
import CryptoKit
import Foundation
import os
import TranscribeKit
import TranscribeObjCGuard

/// TEMPORARY, testers only (`sharing-status.md`, "Sharing test (2026-12-05)"): answers three questions about
/// record-level shares on real iCloud before "one stored copy of shared audio" is built. Remove it, and review the skip
/// rules it relies on, once the questions are answered.
///
/// 1. Can the owner add a person who already accepted their `Share-` zone to a second, record-level share, with no new
///    invitation (`O2`)?
/// 2. Can that person's app accept the share silently and read the record (`R1`)?
/// 3. After the owner removes them from that one share (`O3`), is the record refused while their `Share-` zone stays
///    readable (`R1` again)?
///
/// What it writes, and nothing else:
/// - the private zone `Probe-Audio` (never a `Share-` name, so no share-zone listing, sweep or Remove iCloud Copy ever
///   takes it, and the `Library`-scoped engine never fetches it), holding `SharedAudio` records named `probe.<…>` and
///   their record-level `CKShare`s;
/// - one `ShareInfo` record named `probe.pointer` in the chosen person's `Share-` zone (`ShareRecordName` parses it as
///   nil, so neither the owner's pass nor the recipient's fetch takes, diffs, deletes or applies it).
/// It deletes only the zone `Probe-Audio` and records named `probe.pointer`. Only deployed Production types and fields
/// are used (`SharedAudio`, `ShareInfo`, `cloudkit.share`).
///
/// Every step is independent, never throws, has a timeout, presents no UI and opens no URL, and appends plain lines
/// to an in-memory log that is safe to paste into a chat: counts, booleans, enum words, error domains and codes,
/// `probe.` record names, zone names, sizes and the first 8 hex of hashes. Never a name, email, phone number, full URL
/// (only its host and length), the user part of a record id, or the account's user record name.
public actor SharingProbe {
    /// The probe's own zone. It must never start with `Share-` (pinned by `SharingProbeTests`).
    public static let zoneName = "Probe-Audio"
    /// The pointer record in the person's `Share-` zone.
    public static let pointerName = "probe.pointer"
    /// Every record the probe names starts with this.
    public static let recordPrefix = "probe."
    static let audioType = "SharedAudio"
    static let infoType = "ShareInfo"

    /// How the owner tries to add the person to a record-level share.
    public enum Method: String, CaseIterable, Sendable, Codable {
        /// `CKFetchShareParticipantsOperation` with `LookupInfo(userRecordID:)` from the accepted participant.
        case uid
        /// The same operation with the participant's own `userIdentity.lookupInfo`.
        case lookup
        /// `CKShare.Participant.oneTimeURLParticipant()` and `CKShare.oneTimeURL(for:)`.
        case onetime
        /// The participant object read from the person's zone share (a copy, so the cached one keeps its
        /// permission), added as it is: no lookup operation. Last, because CloudKit may raise an
        /// exception for it that Swift cannot catch: the other methods are done and in the pointer by then.
        case reuse
    }

    /// One of the owner's `Share-` zones, as `O1` read it (no names).
    public struct Person: Sendable, Hashable, Identifiable {
        public let zoneName: String
        public let personID: UUID
        /// Participants other than the owner.
        public let others: Int
        public let accepted: Int
        public var id: String { zoneName }
    }

    /// Which storage-test record `O4` uploads.
    public enum QuotaFile: String, Sendable, CaseIterable {
        case a, b
        var recordName: String { "probe.quota.\(rawValue)" }
    }

    /// The pointer's payload (in `ShareInfo.senderName`, an encrypted string): per method, the share link, the root
    /// record's name and whether adding the person went through.
    struct Pointer: Codable, Equatable, Sendable {
        var v = 1
        var items: [Item]

        struct Item: Codable, Equatable, Sendable {
            var method: String
            var url: String?
            var root: String
            var added: Bool
            var bytes: Int64
            var sha256: String
        }
    }

    private static let osLog = Logger(subsystem: "ai.w2solutions.transcribe", category: "sharing-probe")

    private let identifier: String
    private let logFile: URL?
    private var container: CKContainer?
    private var lines: [String] = []
    private var running = false
    /// Per `Share-` zone: the participants other than the owner that `O1` read. Memory only.
    private var participants: [String: [CKShare.Participant]] = [:]
    /// What the last `O1` returned.
    private var lastPeople: [Person] = []

    /// `logFile`: where the log is also kept, so it survives the app stopping in the middle of a step (CloudKit can
    /// raise an exception Swift cannot catch). The lines of earlier launches are read back first. Nil keeps the log
    /// in memory only (tests).
    public init(containerIdentifier: String = CloudKitTransport.containerIdentifier, logFile: URL? = nil) {
        identifier = containerIdentifier
        self.logFile = logFile
        var start: [String] = []
        if let logFile, let old = try? String(contentsOf: logFile, encoding: .utf8) {
            start = Array(old.split(separator: "\n", omittingEmptySubsequences: true).map(String.init).suffix(Self.keptLines))
            if !start.isEmpty { start.append("— the app was opened again —") }
        }
        let header = Self.header()
        start.append(header)
        lines = start
        Self.append(start.count > 1 ? ["— the app was opened again —", header] : [header], to: logFile)
    }

    /// The most lines read back from the log file.
    static let keptLines = 1_500

    /// Appends lines to the log file; a failure is ignored (the log is still in memory).
    static func append(_ new: [String], to file: URL?) {
        guard let file else { return }
        let data = Data((new.joined(separator: "\n") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file)
        }
    }

    /// The log so far, oldest first.
    public func logLines() -> [String] { lines }

    /// Whether a step is running now.
    public func isRunning() -> Bool { running }

    // MARK: Steps (each never throws and ends within its timeout)

    /// O1 Read people: the owner's `Share-` zones and, for each, its zone share's other participants.
    public func readPeople() async -> [Person] {
        lastPeople = []
        await step("O1 Read people", timeout: 60) { probe in probe.lastPeople = await probe.o1() }
        return lastPeople
    }

    /// O2 Share a test file: one record and record-level share per method in `Probe-Audio`, the chosen person added
    /// read-only, then the pointer in their zone.
    public func shareTestFiles(zoneName: String) async {
        await step("O2 Share a test file", timeout: 240) { probe in await probe.o2(zoneName: zoneName) }
    }

    /// O3 Remove from the files: every participant other than the owner removed from every probe share.
    public func removeFromTestFiles() async {
        await step("O3 Remove from the files", timeout: 120) { probe in await probe.o3() }
    }

    /// O4 Storage test: the same 100 MB file as `probe.quota.a` or `probe.quota.b`.
    public func uploadStorageTestFile(_ file: QuotaFile) async {
        await step("O4 Storage test \(file.rawValue.uppercased())", timeout: 1_800) { probe in await probe.o4(file) }
    }

    /// O5 Clean up: the zone `Probe-Audio` and every `probe.pointer`.
    public func cleanUp() async {
        await step("O5 Clean up", timeout: 90) { probe in await probe.o5() }
    }

    /// R1 Check: the person's side, from the shared database.
    public func check() async {
        await step("R1 Check", timeout: 240) { probe in await probe.r1() }
    }

    // MARK: O1

    private func o1() async -> [Person] {
        guard let container = await openAccount() else { return [] }
        let db = container.privateCloudDatabase
        participants = [:]
        guard let zones = await listZones(db, what: "private") else { return [] }
        let shareZones = zones.filter { ShareZoneName.isShareZone($0.zoneName) }.sorted { $0.zoneName < $1.zoneName }
        log("private database: \(zones.count) zones, \(shareZones.count) share zones, probe zone \(zones.contains { $0.zoneName == Self.zoneName } ? "present" : "absent")")
        var people: [Person] = []
        for zoneID in shareZones {
            guard let personID = ShareZoneName.personID(zoneName: zoneID.zoneName) else { continue }
            let share: CKShare?
            do {
                share = try await CloudKitShareTransport.fetchShare(zoneID, in: db)
            } catch {
                log("\(zoneID.zoneName): zone share not read: \(Self.describe(error))")
                continue
            }
            guard let share else {
                log("\(zoneID.zoneName): no zone share")
                continue
            }
            let others = share.participants.filter { $0.role != .owner }
            participants[zoneID.zoneName] = others
            log("\(zoneID.zoneName): \(others.count) participants besides the owner, publicPermission \(Self.word(share.publicPermission))")
            for (i, p) in others.enumerated() { log("  participant \(i + 1): \(Self.describe(p))") }
            people.append(Person(zoneName: zoneID.zoneName, personID: personID, others: others.count,
                                 accepted: others.filter { $0.acceptanceStatus == .accepted }.count))
        }
        log("O1: \(people.count) people")
        return people
    }

    // MARK: O2

    private func o2(zoneName: String) async {
        guard ShareZoneName.isShareZone(zoneName) else {
            log("O2: \(zoneName) is not a share zone; nothing done")
            return
        }
        guard let others = participants[zoneName] else {
            log("O2: no participant known for \(zoneName). Run O1 Read people first.")
            return
        }
        guard !others.isEmpty else {
            log("O2: nobody besides the owner is in \(zoneName)'s share; nothing done")
            return
        }
        // The accepted participant if there is one, else the first.
        let index = others.firstIndex { $0.acceptanceStatus == .accepted } ?? 0
        let person = others[index]
        log("O2: person \(zoneName), participant \(index + 1) of \(others.count): \(Self.describe(person))")
        guard let container = await openAccount() else { return }
        let db = container.privateCloudDatabase
        guard await ensureProbeZone(db) else { return }
        guard let folder = makeTemporaryFolder() else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("probe-1mb.bin")
        let made: (bytes: Int64, sha256: String)
        do {
            made = try Self.writeRandomFile(to: file, count: 1_000_000)
        } catch {
            log("O2: the 1 MB test file could not be made: \(Self.describe(error))")
            return
        }
        log("O2: test file \(made.bytes) bytes, sha256 \(made.sha256.prefix(8))")
        var items: [Pointer.Item] = []
        for method in Method.allCases {
            if Task.isCancelled { break }
            items.append(await shareOne(method, file: file, bytes: made.bytes, sha256: made.sha256, person: person,
                                        container: container, db: db))
            // After every method, so a method that stops the app (an exception CloudKit raises in `addParticipant`
            // cannot be caught in Swift) still leaves the pointer with the methods before it.
            await writePointer(items, zoneName: zoneName, db: db)
        }
        log("O2: done. \(items.filter(\.added).count) of \(items.count) methods added the person; \(items.filter { $0.url != nil }.count) have a link.")
    }

    /// One method: the record and its share, then the person added and the share saved. The item for the pointer.
    private func shareOne(_ method: Method, file: URL, bytes: Int64, sha256: String, person: CKShare.Participant,
                          container: CKContainer, db: CKDatabase) async -> Pointer.Item {
        let name = "\(Self.recordPrefix)\(method.rawValue).\(UUID().uuidString)"
        var item = Pointer.Item(method: method.rawValue, url: nil, root: name, added: false, bytes: bytes, sha256: sha256)
        log("[\(method.rawValue)] record \(name)")
        let record = Self.audioRecord(name: name, file: file, bytes: bytes, sha256: sha256)
        let share = CKShare(rootRecord: record)
        share.publicPermission = .none
        share[CKShare.SystemFieldKey.title] = "Transcribe sharing test" as NSString
        let first = await modify(save: [record, share], delete: [], policy: .ifServerRecordUnchanged, atomic: true, in: db)
        log("[\(method.rawValue)] save record and share: \(first.summary(names: [record.recordID: name, share.recordID: "share"]))")
        guard case .success? = first.saved[record.recordID],
              case .success(let savedShareRecord)? = first.saved[share.recordID],
              let savedShare = savedShareRecord as? CKShare else {
            log("[\(method.rawValue)] stopped: the record and its share were not both saved")
            return item
        }
        log("[\(method.rawValue)] share saved: \(Self.describe(url: savedShare.url)), \(savedShare.participants.count) participants")
        item.url = savedShare.url?.absoluteString

        // The participant to add.
        let participant: CKShare.Participant
        switch method {
        case .uid:
            guard let uid = person.userIdentity.userRecordID else {
                log("[uid] skipped: the accepted participant has no userRecordID")
                return item
            }
            guard let found = await fetchParticipant(CKUserIdentity.LookupInfo(userRecordID: uid), method: method,
                                                     container: container) else { return item }
            participant = found
        case .lookup:
            guard let info = person.userIdentity.lookupInfo else {
                log("[lookup] skipped: the participant has no lookupInfo")
                return item
            }
            log("[lookup] lookupInfo kind: \(Self.lookupKind(info))")
            guard let found = await fetchParticipant(info, method: method, container: container) else { return item }
            participant = found
        case .reuse:
            guard let copy = person.copy() as? CKShare.Participant else {
                log("[reuse] skipped: the participant could not be copied")
                return item
            }
            log("[reuse] adding the zone share's participant as it is: \(Self.describe(copy))")
            participant = copy
        case .onetime:
            var made: CKShare.Participant?
            if let raised = Self.guarded({ made = CKShare.Participant.oneTimeURLParticipant() }) {
                log("[onetime] making the one-time participant raised \(raised)")
            }
            guard let made else { return item }
            participant = made
            log("[onetime] one-time participant made: \(Self.describe(participant))")
        }
        log("[\(method.rawValue)] adding the participant to the share")
        if let raised = Self.guarded({
            participant.permission = .readOnly
            savedShare.addParticipant(participant)
        }) {
            log("[\(method.rawValue)] adding the participant raised \(raised); not added")
            return item
        }
        log("[\(method.rawValue)] added locally; the share now lists \(savedShare.participants.count) participants")
        let second = await modify(save: [savedShare], delete: [], policy: .ifServerRecordUnchanged, atomic: false, in: db)
        log("[\(method.rawValue)] save share with the person: \(second.summary(names: [savedShare.recordID: "share"]))")
        guard case .success(let againRecord)? = second.saved[savedShare.recordID], let again = againRecord as? CKShare else {
            return item
        }
        item.added = true
        for (i, p) in again.participants.filter({ $0.role != .owner }).enumerated() {
            log("[\(method.rawValue)]   participant \(i + 1) after save: \(Self.describe(p))")
        }
        if method == .onetime {
            // The id of the participant made here, then any other non-owner participant of the saved share.
            let ids = [participant.participantID] + again.participants.filter { $0.role != .owner }.map(\.participantID)
            var link: URL?
            if let raised = Self.guarded({ link = ids.lazy.compactMap { again.oneTimeURL(for: $0) }.first }) {
                log("[onetime] asking for the one-time link raised \(raised)")
            }
            log("[onetime] one-time link: \(Self.describe(url: link))")
            item.url = link?.absoluteString
        } else {
            item.url = again.url?.absoluteString ?? item.url
            log("[\(method.rawValue)] share link: \(Self.describe(url: again.url))")
        }
        return item
    }

    /// `CKFetchShareParticipantsOperation` for one lookup.
    private func fetchParticipant(_ info: CKUserIdentity.LookupInfo, method: Method,
                                  container: CKContainer) async -> CKShare.Participant? {
        let op = CKFetchShareParticipantsOperation(userIdentityLookupInfos: [info])
        op.configuration = Self.configuration()
        op.group = Self.group("probe-participants")
        let found = OSAllocatedUnfairLock<[Result<CKShare.Participant, any Error>]>(initialState: [])
        op.perShareParticipantResultBlock = { @Sendable _, result in found.withLock { $0.append(result) } }
        let error = await Self.run(op, in: container) { done in op.fetchShareParticipantsResultBlock = done }
        let results = found.withLock { $0 }
        if let error { log("[\(method.rawValue)] participant lookup operation: \(Self.describe(error))") }
        guard let first = results.first else {
            log("[\(method.rawValue)] participant lookup: no result")
            return nil
        }
        switch first {
        case .success(let p):
            log("[\(method.rawValue)] participant lookup: found, \(Self.describe(p))")
            return p
        case .failure(let e):
            log("[\(method.rawValue)] participant lookup failed: \(Self.describe(e))")
            return nil
        }
    }

    /// `probe.pointer` (type `ShareInfo`) in the person's zone, overwritten if there (`.allKeys`).
    private func writePointer(_ items: [Pointer.Item], zoneName: String, db: CKDatabase) async {
        guard let json = Self.encodePointer(Pointer(items: items)) else {
            log("O2: the pointer could not be encoded")
            return
        }
        let id = CKRecord.ID(recordName: Self.pointerName, zoneID: CKShareCodec.ownedZoneID(zoneName))
        let record = CKRecord(recordType: Self.infoType, recordID: id)
        record[ShareKey.sv] = NSNumber(value: 1)
        record.encryptedValues[ShareKey.senderName] = json as NSString
        record.encryptedValues[ShareKey.contentHash] = "probe" as NSString
        record.encryptedValues[ShareKey.writer] = "probe" as NSString
        record.encryptedValues[ShareKey.pv] = NSNumber(value: 1)
        let outcome = await modify(save: [record], delete: [], policy: .allKeys, atomic: false, in: db)
        log("O2: pointer \(Self.pointerName) in \(zoneName): \(outcome.summary(names: [id: Self.pointerName])), \(json.utf8.count) bytes")
    }

    // MARK: O3

    private func o3() async {
        guard let container = await openAccount() else { return }
        let db = container.privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(Self.zoneName)
        // Every record of the zone, no keys: the shares, and each root's share reference.
        var shareIDs: [CKRecord.ID] = []
        var rootOfShare: [CKRecord.ID: String] = [:]
        var since: CKServerChangeToken?
        do {
            while true {
                let from = since
                let page = try await db.configuredWith(configuration: Self.configuration(), group: Self.group("probe-list")) { db in
                    try await db.recordZoneChanges(inZoneWith: zoneID, since: from, desiredKeys: [])
                }
                for (id, result) in page.modificationResultsByID {
                    guard case .success(let m) = result else { continue }
                    if m.record.recordType == CKRecord.SystemType.share {
                        shareIDs.append(id)
                    } else if id.recordName.hasPrefix(Self.recordPrefix), let ref = m.record.share {
                        rootOfShare[ref.recordID] = id.recordName
                    }
                }
                since = page.changeToken
                if !page.moreComing { break }
            }
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            log("O3: no \(Self.zoneName) zone; nothing to remove")
            return
        } catch {
            log("O3: listing \(Self.zoneName) failed: \(Self.describe(error))")
            return
        }
        log("O3: \(shareIDs.count) probe shares")
        guard !shareIDs.isEmpty else { return }
        let fetched = await CloudKitAudioTransfer.fetch(shareIDs, desiredKeys: nil, in: db, configuration: Self.configuration(),
                                                        group: Self.group("probe-shares")) { $0 }
        if let error = fetched.operationError { log("O3: share fetch operation: \(Self.describe(error))") }
        for (n, id) in shareIDs.enumerated() {
            let label = "share \(n + 1) (root \(rootOfShare[id] ?? "unknown"))"
            guard case .success(let record)? = fetched.results[id], let share = record as? CKShare else {
                if case .failure(let e)? = fetched.results[id] { log("O3: \(label) not read: \(Self.describe(e))") } else {
                    log("O3: \(label) not read")
                }
                continue
            }
            let others = share.participants.filter { $0.role != .owner }
            log("O3: \(label) before: \(others.count) participants besides the owner")
            for (i, p) in others.enumerated() { log("O3:   \(i + 1): \(Self.describe(p))") }
            guard !others.isEmpty else { continue }
            var removedLocally = 0
            for (i, p) in others.enumerated() {
                log("O3: \(label): removing participant \(i + 1)")
                if let raised = Self.guarded({ share.removeParticipant(p) }) {
                    log("O3: \(label): removing participant \(i + 1) raised \(raised)")
                } else {
                    removedLocally += 1
                }
            }
            guard removedLocally > 0 else {
                log("O3: \(label): nobody could be removed; share not saved")
                continue
            }
            let outcome = await modify(save: [share], delete: [], policy: .ifServerRecordUnchanged, atomic: false, in: db)
            log("O3: \(label) save after removing \(removedLocally) of \(others.count): \(outcome.summary(names: [share.recordID: "share"]))")
            if case .success(let savedRecord)? = outcome.saved[share.recordID], let saved = savedRecord as? CKShare {
                let after = saved.participants.filter { $0.role != .owner }
                log("O3: \(label) after: \(after.count) participants besides the owner")
                for (i, p) in after.enumerated() { log("O3:   \(i + 1): \(Self.describe(p))") }
            }
        }
    }

    // MARK: O4

    private func o4(_ which: QuotaFile) async {
        log("O4: uploads 100 MB to your iCloud. Use Wi-Fi: this step does not use mobile data.")
        guard let container = await openAccount() else { return }
        let db = container.privateCloudDatabase
        guard await ensureProbeZone(db) else { return }
        guard let folder = makeTemporaryFolder() else { return }
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("probe-quota.bin")
        let made: (bytes: Int64, sha256: String)
        do {
            // The same bytes every time (a fixed seed), so A and B are identical even across launches.
            made = try Self.writeSeededFile(to: file, count: 100_000_000, seed: 0x5EED_A0D1_0000_0001)
        } catch {
            log("O4: the 100 MB file could not be made: \(Self.describe(error))")
            return
        }
        log("O4: file \(made.bytes) bytes, sha256 \(made.sha256.prefix(8))")
        let record = Self.audioRecord(name: which.recordName, file: file, bytes: made.bytes, sha256: made.sha256)
        let configuration = Self.configuration(resource: 1_800, cellular: false)
        let start = ContinuousClock.now
        let progressStep = OSAllocatedUnfairLock(initialState: 0)
        do {
            let result = try await CloudKitAudioTransfer.save(
                record, in: db, configuration: configuration,
                group: CloudKitAudioTransfer.group("probe-quota", send: .hundredsOfMegabytes, receive: .kilobytes,
                                                   configuration: configuration)
            ) { [weak self] fraction in
                let quarter = Int(fraction * 4)
                let report = progressStep.withLock { last -> Bool in
                    guard quarter > last, quarter < 4 else { return false }
                    last = quarter
                    return true
                }
                if report, let self { Task { await self.log("O4: \(quarter * 25)% sent") } }
            }
            switch result {
            case .success:
                log("O4: \(which.recordName) saved in \(CloudKitAudioTransfer.seconds(since: start)). Read the iCloud storage figure in the Settings app now.")
            case .failure(let error as CKError) where error.code == .serverRecordChanged:
                log("O4: \(which.recordName) is already in iCloud; nothing uploaded")
            case .failure(let error):
                log("O4: \(which.recordName) not saved: \(Self.describe(error))")
            }
        } catch {
            log("O4: \(which.recordName) not saved: \(Self.describe(error))")
        }
    }

    // MARK: O5

    private func o5() async {
        guard let container = await openAccount() else { return }
        let db = container.privateCloudDatabase
        // Only ever this one zone name.
        let zoneID = CKShareCodec.ownedZoneID(Self.zoneName)
        guard zoneID.zoneName == "Probe-Audio", !ShareZoneName.isShareZone(zoneID.zoneName) else { return }
        let op = CKModifyRecordZonesOperation(recordZonesToSave: nil, recordZoneIDsToDelete: [zoneID])
        op.configuration = Self.configuration()
        op.group = Self.group("probe-cleanup")
        let deleted = OSAllocatedUnfairLock<Result<Void, any Error>?>(initialState: nil)
        op.perRecordZoneDeleteBlock = { @Sendable _, result in deleted.withLock { $0 = result } }
        let error = await CloudKitAudioTransfer.run(op, in: db) { done in op.modifyRecordZonesResultBlock = done }
        switch deleted.withLock({ $0 }) {
        case .success?: log("O5: zone \(Self.zoneName) deleted")
        case .failure(let e)? where Self.isZoneGone(e): log("O5: zone \(Self.zoneName) was not there")
        case .failure(let e)?: log("O5: zone \(Self.zoneName) not deleted: \(Self.describe(e))")
        case nil: log("O5: zone \(Self.zoneName): no answer\(error.map { ": " + Self.describe($0) } ?? "")")
        }
        // `probe.pointer` in every share zone (by id: a zone without one answers unknownItem).
        guard let zones = await listZones(db, what: "private") else { return }
        let ids = zones.filter { ShareZoneName.isShareZone($0.zoneName) }
            .map { CKRecord.ID(recordName: Self.pointerName, zoneID: $0) }
        guard !ids.isEmpty else {
            log("O5: no share zones, so no pointer")
            return
        }
        let outcome = await modify(save: [], delete: ids, policy: .ifServerRecordUnchanged, atomic: false, in: db)
        for id in ids {
            switch outcome.deleted[id] {
            case .success?: log("O5: \(Self.pointerName) deleted in \(id.zoneID.zoneName)")
            case .failure(let e)? where (e as? CKError)?.code == .unknownItem: log("O5: \(id.zoneID.zoneName) had no pointer")
            case .failure(let e)?: log("O5: \(Self.pointerName) in \(id.zoneID.zoneName) not deleted: \(Self.describe(e))")
            case nil: log("O5: \(Self.pointerName) in \(id.zoneID.zoneName): no answer")
            }
        }
        if let e = outcome.error, (e as? CKError)?.code != .partialFailure { log("O5: delete operation: \(Self.describe(e))") }
    }

    // MARK: R1

    private func r1() async {
        guard let container = await openAccount() else { return }
        let db = container.sharedCloudDatabase
        guard let before = await listZones(db, what: "shared") else { return }
        logZones(before, label: "before")
        let shareZones = before.filter { ShareZoneName.isShareZone($0.zoneName) }.sorted { $0.zoneName < $1.zoneName }
        var pointers = 0
        for zone in shareZones {
            // The person's own zone stays readable: `info` by id.
            await checkInfo(zone, db: db, label: "before")
            let pointerID = CKRecord.ID(recordName: Self.pointerName, zoneID: zone)
            let fetched = await CloudKitAudioTransfer.fetch([pointerID], desiredKeys: [ShareKey.senderName, ShareKey.sv], in: db,
                                                            configuration: Self.configuration(),
                                                            group: Self.group("probe-pointer")) { record in
                record.encryptedValues[ShareKey.senderName] as? String
            }
            let pointer: Pointer
            switch fetched.results[pointerID] {
            case .success(let json?)?:
                guard let decoded = Self.decodePointer(json) else {
                    log("R1: \(zone.zoneName): pointer found but not readable")
                    continue
                }
                pointer = decoded
            case .success(nil)?:
                log("R1: \(zone.zoneName): pointer has no payload")
                continue
            case .failure(let e)? where (e as? CKError)?.code == .unknownItem:
                log("R1: \(zone.zoneName): no pointer")
                continue
            case .failure(let e)?:
                log("R1: \(zone.zoneName): pointer not read: \(Self.describe(e))")
                continue
            case nil:
                log("R1: \(zone.zoneName): pointer: no answer\(fetched.operationError.map { ": " + Self.describe($0) } ?? "")")
                continue
            }
            pointers += 1
            log("R1: \(zone.zoneName): pointer v\(pointer.v) with \(pointer.items.count) methods")
            for item in pointer.items {
                await checkItem(item, ownerZone: zone, container: container, db: db)
            }
            await checkInfo(zone, db: db, label: "after")
        }
        if let after = await listZones(db, what: "shared") {
            logZones(after, label: "after")
        }
        log("R1: done. \(shareZones.count) share zones, \(pointers) pointers.")
    }

    private func logZones(_ zones: [CKRecordZone.ID], label: String) {
        let zoneName = Self.zoneName
        let share = zones.filter { ShareZoneName.isShareZone($0.zoneName) }.count
        let probeZones = zones.filter { $0.zoneName == zoneName }.count
        let other = zones.filter { !ShareZoneName.isShareZone($0.zoneName) && $0.zoneName != zoneName }.map(\.zoneName)
        log("R1: shared database \(label): \(zones.count) zones (\(share) share zones, \(probeZones) \(zoneName))\(other.isEmpty ? "" : ", others: " + other.sorted().joined(separator: ", "))")
    }

    /// `info` in a share zone of the shared database, by id with no keys.
    private func checkInfo(_ zone: CKRecordZone.ID, db: CKDatabase, label: String) async {
        let id = CKRecord.ID(recordName: ShareRecordName.info.name, zoneID: zone)
        let outcome = await CloudKitAudioTransfer.fetch([id], desiredKeys: [], in: db, configuration: Self.configuration(),
                                                        group: Self.group("probe-info")) { _ in true }
        switch outcome.results[id] {
        case .success?: log("R1: \(zone.zoneName): info readable (\(label))")
        case .failure(let e)?: log("R1: \(zone.zoneName): info NOT readable (\(label)): \(Self.describe(e))")
        case nil: log("R1: \(zone.zoneName): info: no answer (\(label))\(outcome.operationError.map { ": " + Self.describe($0) } ?? "")")
        }
    }

    /// One method from the pointer: metadata, accept if pending, then the root record by id with its asset.
    private func checkItem(_ item: Pointer.Item, ownerZone: CKRecordZone.ID, container: CKContainer, db: CKDatabase) async {
        let tag = "R1 [\(item.method)]"
        guard item.root.hasPrefix(Self.recordPrefix) else {
            log("\(tag): root name is not a probe record; skipped")
            return
        }
        log("\(tag): root \(item.root), owner says added \(item.added), \(Self.describe(url: item.url.flatMap(URL.init(string:))))")
        // The root's id: from the metadata when it comes, else the owner's `Probe-Audio` zone named the same way.
        var rootID = CKRecord.ID(recordName: item.root,
                                 zoneID: CKRecordZone.ID(zoneName: Self.zoneName, ownerName: ownerZone.ownerName))
        if let url = item.url.flatMap(URL.init(string:)) {
            if let metadata = await fetchMetadata(url, tag: tag, container: container) {
                if let id = metadata.hierarchicalRootRecordID {
                    let sameName = id.recordName == item.root
                    log("\(tag): metadata root zone \(id.zoneID.zoneName), same record name as the pointer: \(sameName)")
                    rootID = id
                }
                switch (metadata.participantRole, metadata.participantStatus) {
                case (.owner, _):
                    log("\(tag): this account owns the share; not accepted")
                case (_, .pending), (_, .unknown):
                    await accept(metadata, tag: tag, container: container)
                case (_, .accepted):
                    log("\(tag): already accepted")
                case (_, .removed):
                    log("\(tag): metadata says removed; not accepted")
                default:
                    log("\(tag): unknown status; not accepted")
                }
            }
        } else {
            log("\(tag): no link in the pointer")
        }
        await fetchRoot(rootID, item: item, tag: tag, db: db)
    }

    private func fetchMetadata(_ url: URL, tag: String, container: CKContainer) async -> CKShare.Metadata? {
        let op = CKFetchShareMetadataOperation(shareURLs: [url])
        op.shouldFetchRootRecord = false
        op.configuration = Self.configuration()
        op.group = Self.group("probe-metadata")
        let found = OSAllocatedUnfairLock<Result<CKShare.Metadata, any Error>?>(initialState: nil)
        op.perShareMetadataResultBlock = { @Sendable _, result in found.withLock { $0 = result } }
        let error = await Self.run(op, in: container) { done in op.fetchShareMetadataResultBlock = done }
        switch found.withLock({ $0 }) {
        case .success(let m)?:
            log("\(tag): metadata: role \(Self.word(m.participantRole)), status \(Self.word(m.participantStatus)), permission \(Self.word(m.participantPermission)), our container \(m.containerIdentifier == identifier), share participants \(m.share.participants.count)")
            return m
        case .failure(let e)?:
            log("\(tag): metadata failed: \(Self.describe(e))")
            return nil
        case nil:
            log("\(tag): metadata: no answer\(error.map { ": " + Self.describe($0) } ?? "")")
            return nil
        }
    }

    private func accept(_ metadata: CKShare.Metadata, tag: String, container: CKContainer) async {
        let op = CKAcceptSharesOperation(shareMetadatas: [metadata])
        op.configuration = Self.configuration()
        op.group = Self.group("probe-accept")
        let accepted = OSAllocatedUnfairLock<Result<CKShare, any Error>?>(initialState: nil)
        op.perShareResultBlock = { @Sendable _, result in accepted.withLock { $0 = result } }
        let error = await Self.run(op, in: container) { done in op.acceptSharesResultBlock = done }
        switch accepted.withLock({ $0 }) {
        case .success(let share)?:
            let me = share.currentUserParticipant
            log("\(tag): accepted silently; my status now \(me.map { Self.word($0.acceptanceStatus) } ?? "unknown")")
        case .failure(let e)?:
            log("\(tag): accept failed: \(Self.describe(e))")
        case nil:
            log("\(tag): accept: no answer\(error.map { ": " + Self.describe($0) } ?? "")")
        }
        if let error, (error as? CKError)?.code != .partialFailure { log("\(tag): accept operation: \(Self.describe(error))") }
    }

    /// The root record by id from the shared database, with its asset; size and SHA-256 checked against its fields.
    private func fetchRoot(_ id: CKRecord.ID, item: Pointer.Item, tag: String, db: CKDatabase) async {
        let outcome = await CloudKitAudioTransfer.fetch([id], desiredKeys: nil, in: db, configuration: Self.configuration(),
                                                        group: Self.group("probe-root")) { record -> String in
            // Inside the per-record block, while the staged asset file exists.
            let fieldBytes = (record.encryptedValues[ShareKey.bytes] as? NSNumber)?.int64Value
            let fieldSHA = record.encryptedValues[ShareKey.sha256] as? String
            guard let url = (record[ShareKey.audio] as? CKAsset)?.fileURL,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return "record read, asset file missing"
            }
            let sha = SHA256Hex.of(data)
            let pass = Int64(data.count) == fieldBytes && sha == fieldSHA && sha == item.sha256
            return "\(pass ? "PASS" : "FAIL"): \(data.count) bytes (record says \(fieldBytes.map(String.init) ?? "?")), sha256 \(sha.prefix(8)) (record \(fieldSHA.map { String($0.prefix(8)) } ?? "?"), pointer \(item.sha256.prefix(8)))"
        }
        switch outcome.results[id] {
        case .success(let text)?: log("\(tag): root fetched from \(id.zoneID.zoneName): \(text)")
        case .failure(let e)?: log("\(tag): root NOT fetched from \(id.zoneID.zoneName): \(Self.describe(e))")
        case nil: log("\(tag): root: no answer\(outcome.operationError.map { ": " + Self.describe($0) } ?? "")")
        }
    }

    // MARK: Shared helpers

    /// Runs `body` under a timeout; one step at a time.
    private func step(_ title: String, timeout: Double, _ body: @escaping @Sendable (isolated SharingProbe) async -> Void) async {
        guard !running else {
            log("\(title): another step is running; not started")
            return
        }
        running = true
        defer { running = false }
        log("— \(title) — \(Self.utc(Date()))")
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.runBody(body); return true }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !finished { log("\(title): timed out after \(Int(timeout)) s; cancelled") }
        log("\(title): finished")
    }

    private func runBody(_ body: @Sendable (isolated SharingProbe) async -> Void) async {
        await body(self)
    }

    /// The container when the account is available; logs why not otherwise. Never touches CloudKit without the
    /// container entitlement.
    private func openAccount() async -> CKContainer? {
        if container == nil {
            guard AccountObserver.hasContainerEntitlement(identifier) else {
                log("no iCloud container entitlement in this build; nothing sent to iCloud")
                return nil
            }
            container = CKContainer(identifier: identifier)
        }
        guard let container else { return nil }
        do {
            let status = try await container.accountStatus()
            log("account: \(Self.word(status))")
            return status == .available ? container : nil
        } catch {
            log("account status failed: \(Self.describe(error))")
            return nil
        }
    }

    /// Every zone of a database; nil (logged) on failure.
    private func listZones(_ db: CKDatabase, what: String) async -> [CKRecordZone.ID]? {
        let op = CKFetchRecordZonesOperation.fetchAllRecordZonesOperation()
        op.configuration = Self.configuration()
        op.group = Self.group("probe-zones")
        let zones = OSAllocatedUnfairLock<[CKRecordZone.ID]>(initialState: [])
        op.perRecordZoneResultBlock = { @Sendable id, result in
            if case .success = result { zones.withLock { $0.append(id) } }
        }
        if let error = await CloudKitAudioTransfer.run(op, in: db, install: { done in op.fetchRecordZonesResultBlock = done }) {
            log("\(what) database zone list failed: \(Self.describe(error))")
            return nil
        }
        return zones.withLock { $0 }
    }

    /// `Probe-Audio` exists (saving an existing zone changes nothing).
    private func ensureProbeZone(_ db: CKDatabase) async -> Bool {
        let zoneID = CKShareCodec.ownedZoneID(Self.zoneName)
        let op = CKModifyRecordZonesOperation(recordZonesToSave: [CKRecordZone(zoneID: zoneID)], recordZoneIDsToDelete: nil)
        op.configuration = Self.configuration()
        op.group = Self.group("probe-zone")
        let saved = OSAllocatedUnfairLock<Result<CKRecordZone, any Error>?>(initialState: nil)
        op.perRecordZoneSaveBlock = { @Sendable _, result in saved.withLock { $0 = result } }
        let error = await CloudKitAudioTransfer.run(op, in: db) { done in op.modifyRecordZonesResultBlock = done }
        switch saved.withLock({ $0 }) {
        case .success?:
            log("zone \(Self.zoneName) ready")
            return true
        case .failure(let e)?:
            log("zone \(Self.zoneName) not saved: \(Self.describe(e))")
            return false
        case nil:
            log("zone \(Self.zoneName): no answer\(error.map { ": " + Self.describe($0) } ?? "")")
            return false
        }
    }

    /// What one `CKModifyRecordsOperation` returned.
    struct ModifyOutcome: Sendable {
        var saved: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
        var deleted: [CKRecord.ID: Result<Void, any Error>] = [:]
        var error: (any Error)?

        /// "share=saved, probe.uid.…=failed CKError 14 serverRecordChanged" plus the operation's own error.
        func summary(names: [CKRecord.ID: String]) -> String {
            var parts: [String] = []
            for (id, result) in saved {
                let name = names[id] ?? "record"
                switch result {
                case .success: parts.append("\(name)=saved")
                case .failure(let e): parts.append("\(name)=failed \(SharingProbe.describe(e))")
                }
            }
            for (id, result) in deleted {
                let name = names[id] ?? "record"
                switch result {
                case .success: parts.append("\(name)=deleted")
                case .failure(let e): parts.append("\(name)=failed \(SharingProbe.describe(e))")
                }
            }
            if parts.isEmpty { parts.append("no per-record answer") }
            if let error { parts.append("operation: \(SharingProbe.describe(error))") }
            return parts.sorted().joined(separator: "; ")
        }
    }

    private func modify(save: [CKRecord], delete: [CKRecord.ID], policy: CKModifyRecordsOperation.RecordSavePolicy,
                        atomic: Bool, in db: CKDatabase) async -> ModifyOutcome {
        let op = CKModifyRecordsOperation(recordsToSave: save, recordIDsToDelete: delete)
        op.savePolicy = policy
        op.isAtomic = atomic
        op.configuration = Self.configuration()
        op.group = Self.group("probe-modify", send: save.isEmpty ? .kilobytes : .megabytes)
        let outcome = OSAllocatedUnfairLock(initialState: ModifyOutcome())
        op.perRecordSaveBlock = { @Sendable id, result in outcome.withLock { $0.saved[id] = result } }
        op.perRecordDeleteBlock = { @Sendable id, result in outcome.withLock { $0.deleted[id] = result } }
        let error = await CloudKitAudioTransfer.run(op, in: db) { done in op.modifyRecordsResultBlock = done }
        var result = outcome.withLock { $0 }
        result.error = error
        return result
    }

    /// A `SharedAudio` record with every field filled (`sv` 1) and `file` as its asset.
    static func audioRecord(name: String, file: URL, bytes: Int64, sha256: String) -> CKRecord {
        let record = CKRecord(recordType: audioType,
                              recordID: CKRecord.ID(recordName: name, zoneID: CKShareCodec.ownedZoneID(zoneName)))
        record[ShareKey.audio] = CKAsset(fileURL: file)
        record[ShareKey.sv] = NSNumber(value: 1)
        record.encryptedValues[ShareKey.bytes] = NSNumber(value: bytes)
        record.encryptedValues[ShareKey.sha256] = sha256 as NSString
        record.encryptedValues[ShareKey.format] = "probe/random" as NSString
        record.encryptedValues[ShareKey.duration] = NSNumber(value: 0.0)
        record.encryptedValues[ShareKey.pv] = NSNumber(value: 1)
        record.encryptedValues[ShareKey.contentHash] = "probe" as NSString
        record.encryptedValues[ShareKey.writer] = "probe" as NSString
        return record
    }

    /// A container-level operation (participants, metadata, accept), waited on; its error, nil on success.
    /// Cancelling the task cancels it.
    static func run(_ operation: CKOperation, in container: CKContainer,
                    install: (@escaping @Sendable (Result<Void, any Error>) -> Void) -> Void) async -> (any Error)? {
        let handle = CloudKitAudioTransfer.CancelHandle(operation)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(any Error)?, Never>) in
                install { @Sendable result in
                    switch result {
                    case .success: continuation.resume(returning: nil)
                    case .failure(let error): continuation.resume(returning: error)
                    }
                }
                container.add(operation)
            }
        } onCancel: {
            handle.cancel()
        }
    }

    /// User-initiated on any network (except `O4`), with request and resource timeouts.
    static func configuration(resource: TimeInterval = 180, cellular: Bool = true) -> CKOperation.Configuration {
        let c = CKOperation.Configuration()
        c.qualityOfService = .userInitiated
        c.allowsCellularAccess = cellular
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = resource
        return c
    }

    static func group(_ name: String, send: CKOperationGroup.TransferSize = .kilobytes) -> CKOperationGroup {
        CloudKitAudioTransfer.group(name, send: send, receive: .megabytes, configuration: configuration())
    }

    private func makeTemporaryFolder() -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SharingProbe-\(UUID().uuidString)",
                                                                                     isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            log("temporary folder not made: \(Self.describe(error))")
            return nil
        }
    }

    private func log(_ line: String) {
        lines.append(line)
        Self.append([line], to: logFile)
        Self.osLog.notice("\(line, privacy: .public)")
    }

    /// Runs one framework call; an Objective-C exception it raises comes back as words for the log (its name, and its
    /// reason with anything that could identify a person taken out), and the app carries on. Nil when none was raised.
    static func guarded(_ call: () -> Void) -> String? {
        guard let exception = TRCatchException(call) else { return nil }
        return "exception \(exception.name.rawValue): \(safeReason(exception.reason))"
    }

    /// An exception's reason for the log: object descriptions (`<…>`), anything with an `@`, and long digit runs are
    /// replaced, and it is cut to 200 characters.
    static func safeReason(_ reason: String?) -> String {
        guard var text = reason, !text.isEmpty else { return "no reason given" }
        text = text.replacing(/<[^>]*>/, with: "<object>")
        text = text.split(separator: " ", omittingEmptySubsequences: true).map { word -> String in
            if word.contains("@") { return "<address>" }
            if word.filter(\.isNumber).count >= 6 { return "<number>" }
            return String(word)
        }.joined(separator: " ")
        return String(text.prefix(200))
    }

    // MARK: Pure helpers (tested)

    /// "Sharing test log. App 0.5.0 (42), iCloud Production, iOS, 2026-12-05T01:02:03Z".
    static func header(bundle: Bundle = .main, now: Date = Date()) -> String {
        let info = bundle.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let environment = (bundle.object(forInfoDictionaryKey: "TranscribeICloudEnvironment") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
        #if os(iOS)
        let platform = "iOS"
        #elseif os(macOS)
        let platform = "macOS"
        #else
        let platform = "other"
        #endif
        return "Sharing test log. App \(version) (\(build)), iCloud \(environment), \(platform), \(utc(now))"
    }

    static func utc(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: date)
    }

    /// A link as its host and length only.
    static func describe(url: URL?) -> String {
        guard let url else { return "no link" }
        return "link host \(url.host() ?? "none"), length \(url.absoluteString.count)"
    }

    /// Which kinds a lookup carries, as words only.
    static func lookupKind(_ info: CKUserIdentity.LookupInfo?) -> String {
        guard let info else { return "none" }
        var kinds: [String] = []
        if info.emailAddress != nil { kinds.append("email") }
        if info.phoneNumber != nil { kinds.append("phone") }
        if info.userRecordID != nil { kinds.append("recordID") }
        return kinds.isEmpty ? "empty" : kinds.joined(separator: "+")
    }

    /// A participant without identities: role, acceptance, permission, and which identity facts are present.
    static func describe(_ p: CKShare.Participant) -> String {
        let identity = p.userIdentity
        return "role \(word(p.role)), acceptance \(word(p.acceptanceStatus)), permission \(word(p.permission)), userRecordID \(identity.userRecordID != nil ? "yes" : "no"), hasiCloudAccount \(identity.hasiCloudAccount), lookupInfo \(lookupKind(identity.lookupInfo))"
    }

    /// An error's domain and code, a CloudKit code by name, partial failures per item (record names only when they
    /// are the probe's or ours, zone names, else "item"). Never the description.
    static func describe(_ error: any Error) -> String {
        if let ck = error as? CKError {
            var text = "CKError \(ck.code.rawValue) \(codeName(ck.code))"
            if let after = ck.retryAfterSeconds { text += " retryAfter=\(after)s" }
            if let partial = ck.partialErrorsByItemID, !partial.isEmpty {
                let items = partial.prefix(20).map { key, value -> String in
                    let name: String
                    if let id = key as? CKRecord.ID {
                        name = safeRecordName(id.recordName)
                    } else if let zone = key as? CKRecordZone.ID {
                        name = zone.zoneName
                    } else {
                        name = "item"
                    }
                    let code = (value as? CKError).map { "\($0.code.rawValue) \(codeName($0.code))" }
                        ?? { let ns = value as NSError; return "\(ns.domain) \(ns.code)" }()
                    return "\(name)=\(code)"
                }
                text += " partial[\(partial.count)]: " + items.sorted().joined(separator: ", ")
            }
            return text
        }
        if error is CancellationError { return "cancelled" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    /// A record name that may be logged: the probe's own, ours (`info`, `xr.`, `xa.`), else "record".
    static func safeRecordName(_ name: String) -> String {
        if name.hasPrefix(recordPrefix) || ShareRecordName(name) != nil { return name }
        return "record"
    }

    static func codeName(_ code: CKError.Code) -> String {
        switch code {
        case .participantMayNeedVerification: "participantMayNeedVerification"
        case .alreadyShared: "alreadyShared"
        case .tooManyParticipants: "tooManyParticipants"
        case .referenceViolation: "referenceViolation"
        case .managedAccountRestricted: "managedAccountRestricted"
        case .participantAlreadyInvited: "participantAlreadyInvited"
        default: CloudKitTransport.codeName(code)
        }
    }

    static func isZoneGone(_ error: any Error) -> Bool {
        let code = (error as? CKError)?.code
        return code == .zoneNotFound || code == .userDeletedZone
    }

    static func word(_ status: CKAccountStatus) -> String {
        switch status {
        case .available: "available"
        case .noAccount: "noAccount"
        case .restricted: "restricted"
        case .couldNotDetermine: "couldNotDetermine"
        case .temporarilyUnavailable: "temporarilyUnavailable"
        @unknown default: "unknown"
        }
    }

    static func word(_ role: CKShare.ParticipantRole) -> String {
        switch role {
        case .owner: "owner"
        case .privateUser: "privateUser"
        case .publicUser: "publicUser"
        case .administrator: "administrator"
        case .unknown: "unknown"
        @unknown default: "unknown"
        }
    }

    static func word(_ status: CKShare.ParticipantAcceptanceStatus) -> String {
        switch status {
        case .pending: "pending"
        case .accepted: "accepted"
        case .removed: "removed"
        case .unknown: "unknown"
        @unknown default: "unknown"
        }
    }

    static func word(_ permission: CKShare.ParticipantPermission) -> String {
        switch permission {
        case .none: "none"
        case .readOnly: "readOnly"
        case .readWrite: "readWrite"
        case .unknown: "unknown"
        @unknown default: "unknown"
        }
    }

    static func encodePointer(_ pointer: Pointer) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(pointer)).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func decodePointer(_ json: String) -> Pointer? {
        try? JSONDecoder().decode(Pointer.self, from: Data(json.utf8))
    }

    /// `count` random bytes written to `url`; its size and SHA-256 (lower-case hex).
    static func writeRandomFile(to url: URL, count: Int) throws -> (bytes: Int64, sha256: String) {
        var generator = SystemRandomNumberGenerator()
        return try writeFile(to: url, count: count) { generator.next() }
    }

    /// `count` bytes from a fixed seed (SplitMix64): the same file every time for one seed.
    static func writeSeededFile(to url: URL, count: Int, seed: UInt64) throws -> (bytes: Int64, sha256: String) {
        var state = seed
        return try writeFile(to: url, count: count) {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static func writeFile(to url: URL, count: Int, next: () -> UInt64) throws -> (bytes: Int64, sha256: String) {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1 << 20
        var written = 0
        while written < count {
            let n = min(chunkSize, count - written)
            var chunk = Data(count: n)
            chunk.withUnsafeMutableBytes { raw in
                var i = 0
                while i < n {
                    var word = next()
                    let take = min(8, n - i)
                    withUnsafeBytes(of: &word) { w in
                        for j in 0..<take { raw[i + j] = w[j] }
                    }
                    i += take
                }
            }
            hasher.update(data: chunk)
            try handle.write(contentsOf: chunk)
            written += n
        }
        let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (Int64(written), sha)
    }
}

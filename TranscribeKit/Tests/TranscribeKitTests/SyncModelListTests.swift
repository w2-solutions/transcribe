import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The model list across devices over one `FakeCloud` (`model-providers.md`, blueprint §9 M2 task 10): each device
    /// runs its jobs, heartbeat and reporter as the app connects them (`FakeDevice.startSummaries`,
    /// `AppEnvironment.connectModelList`), so the reports, the shared choices and the job reports come through sync as
    /// in the apps.
    ///
    /// - The shared choices: concurrent reorders converge; a reorder never loses a removal; a prompt edit and a reorder
    ///   both survive; edits wait for the first fetch; a device joining adopts the account's list; an account change
    ///   ignores the old account's devices and this device's own copy; an older build's dropped fields and the
    ///   `devices.v10` catch-up.
    /// - The choice across devices: the Mac on top makes the phone's recording; an away Mac is passed at once; a fresh
    ///   Mac that does not deliver is passed at its hand-over time; the mutual wait ends with one device working and the
    ///   other holding; clock skew makes both run and one summary is kept; a lower row's summary that arrived first is
    ///   kept.
    @Suite("Sync: the model list on two devices")
    @MainActor
    struct SyncModelListTests {
        static let account = "account-1"
        static let qwen = ModelKey.local(.ollama, "qwen3:14b")

        /// A phone (iPhone) and a Mac with a model server (qwen ready) on one cloud and account, each running its jobs.
        /// The Mac's clock is `macAhead` seconds ahead of the phone's (one clock when 0).
        @MainActor
        struct Pair {
            let cloud = FakeCloud()
            let clock: TestClock
            let macClock: TestClock
            let phone: FakeDevice
            let mac: FakeDevice
            let local: FakeLocalModelSource
            let phoneJobs: SummaryJobs
            let macJobs: SummaryJobs

            init(macAhead: TimeInterval = 0, phoneProvider: FakeLanguageProvider? = nil, macQwen: RowStatus = .ready,
                 join: Bool = true) async throws {
                clock = TestClock()
                macClock = macAhead == 0 ? clock : TestClock()
                if macAhead != 0 { macClock.set(clock.date.addingTimeInterval(macAhead)) }
                phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, platform: .iPhone)
                mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: macClock, platform: .mac)
                mac.reportedName = "MacBook Pro"
                local = FakeLocalModelSource(rows: [LocalRow(key: SyncModelListTests.qwen, status: macQwen,
                                                             displayName: "qwen3:14b", contextSize: 8192)])
                phoneJobs = phone.startSummaries(phoneProvider)
                macJobs = mac.startSummaries(local: local)
                if join {
                    await phone.sync.enable()
                    await mac.sync.enable()
                    await settleBoth()
                }
            }

            var devices: [FakeDevice] { [phone, mac] }
            func cleanup() { phone.cleanup(); mac.cleanup() }
            func settleBoth() async {
                await settle([phone, mac])
                refresh()
            }
            func refresh() {
                phoneJobs.ranking.refresh()
                macJobs.ranking.refresh()
            }

            var phoneID: UUID { phone.store.deviceRecordID! }
            var macID: UUID { mac.store.deviceRecordID! }
            var pApple: RowRef { RowRef(device: phoneID, key: .apple) }
            var mApple: RowRef { RowRef(device: macID, key: .apple) }
            var mQwen: RowRef { RowRef(device: macID, key: SyncModelListTests.qwen) }

            /// The list as `d`'s ranking reads it now: the rows top first, the removed rows, the prompt and the stamps.
            func list(_ d: FakeDevice) -> (rows: [RowRef], hidden: Set<RowRef>, prompt: String?, wait: Int) {
                let ranking = d.jobs.ranking
                ranking.refresh()
                let e = ranking.effective
                return (e.rows.map(\.ref), Set(e.hidden), e.promptText, e.waitMinutes)
            }

            /// Both devices read the same list.
            func expectSameList(sourceLocation: SourceLocation = #_sourceLocation) {
                let a = list(phone), b = list(mac)
                #expect(a.rows == b.rows && a.hidden == b.hidden && a.prompt == b.prompt && a.wait == b.wait,
                        "phone \(a) vs mac \(b)", sourceLocation: sourceLocation)
            }

            /// Puts the rows in this order at the top, through `d`'s ranking, then settles.
            func order(_ rows: [RowRef], on d: FakeDevice) async {
                for row in rows.reversed() { #expect(d.jobs.ranking.moveToTop(row) == .saved) }
                await settleBoth()
                #expect(Array(list(phone).rows.prefix(rows.count)) == rows)
                #expect(Array(list(mac).rows.prefix(rows.count)) == rows)
            }

            /// The recording's summary bytes in iCloud.
            func cloudSummary(_ id: UUID) async -> Data? {
                let name = SyncRecordID(type: .recording, entityID: id).recordName
                guard case .bytes(let data)? = await cloud.record(account: SyncModelListTests.account, recordName: name)?
                    .fields["summary"] else { return nil }
                return data
            }

            /// A device's `choices` as iCloud holds them under `account`.
            func cloudChoices(_ id: UUID, account: String = SyncModelListTests.account) async -> SharedChoices? {
                let name = SyncRecordID(type: .device, entityID: id).recordName
                guard case .bytes(let data)? = await cloud.record(account: account, recordName: name)?.fields["choices"]
                else { return nil }
                return ModelRowCodec.decodeChoices(data)
            }
        }

        /// A finished phone recording with two named speakers, made now on the phone's clock.
        static func record(on d: FakeDevice) throws -> UUID {
            let id = try d.record([SyncVoices.karan(1), SyncVoices.liam(2)])
            _ = try d.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Karan"), remember: false)
            _ = try d.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Liam"), remember: false)
            return id
        }

        /// The time `jobs` waits for another device until (`.elsewhere`), nil for any other status.
        static func elsewhereUntil(_ jobs: SummaryJobs, _ r: Recording) -> (device: UUID, until: Date)? {
            guard case .elsewhere(.elsewhere(let info, _, let until)) = jobs.status(of: r) else { return nil }
            return (info.id, until)
        }

        // MARK: The shared choices

        @Test func concurrentReordersConverge() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple, p.mQwen], on: p.mac)
            // Both move a row to the top before either hears of the other's edit: one whole order wins, on both.
            #expect(p.phoneJobs.ranking.moveToTop(p.pApple) == .saved)
            #expect(p.macJobs.ranking.moveToTop(p.mQwen) == .saved)
            let phoneEdit = p.list(p.phone).rows, macEdit = p.list(p.mac).rows
            #expect(phoneEdit.first == p.pApple && macEdit.first == p.mQwen)
            await p.settleBoth()
            p.expectSameList()
            let winner = p.list(p.phone).rows
            #expect(winner == phoneEdit || winner == macEdit, "\(winner)")
            expectConverged(p.devices)
        }

        @Test func aConcurrentReorderAndRemoveKeepTheRemoval() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mQwen, p.mApple, p.pApple], on: p.phone)
            // The phone reorders while the Mac removes its model server's row.
            #expect(p.phoneJobs.ranking.moveToTop(p.pApple) == .saved)
            #expect(p.phoneJobs.ranking.moveDown(p.mQwen) == .saved)
            #expect(p.macJobs.ranking.remove(p.mQwen) == .saved)
            await p.settleBoth()
            p.expectSameList()
            let after = p.list(p.phone)
            #expect(!after.rows.contains(p.mQwen) && after.hidden.contains(p.mQwen), "the removal is kept: \(after)")
            // Never added back by itself: a new report of the row changes nothing.
            p.local.setStatus(.notRunning, of: Self.qwen)
            p.local.setStatus(.ready, of: Self.qwen)
            p.macClock.advance(ModelReporter.reportGap + 1)
            p.mac.reporter?.flush()
            await p.settleBoth()
            #expect(!p.list(p.mac).rows.contains(p.mQwen) && !p.list(p.phone).rows.contains(p.mQwen))
            // Add Model brings it back, at the bottom, on both.
            #expect(p.phoneJobs.ranking.add(p.mQwen) == .saved)
            await p.settleBoth()
            p.expectSameList()
            #expect(p.list(p.mac).rows.last == p.mQwen)
            expectConverged(p.devices)
        }

        @Test func aPromptEditAndAReorderBothSurvive() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.pApple, p.mApple, p.mQwen], on: p.phone)
            #expect(p.phoneJobs.ranking.setPrompt("Keep it to three points.") == .saved)
            #expect(p.macJobs.ranking.moveToTop(p.mQwen) == .saved)
            await p.settleBoth()
            p.expectSameList()
            let after = p.list(p.mac)
            #expect(after.prompt == "Keep it to three points." && after.rows.first == p.mQwen, "\(after)")
            // Reset to Default reaches the other device as the default (nil).
            #expect(p.macJobs.ranking.resetPrompt() == .saved)
            await p.settleBoth()
            #expect(p.list(p.phone).prompt == nil)
            expectConverged(p.devices)
        }

        /// A round that fetches this device's own earlier save (`FakeCloud`'s change feed returns a device's own saves,
        /// and a local-change send does not fetch) never takes back an edit made since: the newer edit is kept here and
        /// sent, and both devices read it.
        @Test func anEchoOfThisDevicesOwnEarlierSaveNeverUndoesANewerEdit() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple, p.mQwen], on: p.mac)
            p.mac.sync.debounce = .seconds(3600)   // only the calls below send
            // The first edit goes out at once, without a fetch: the Mac's fetch token is from before that save.
            #expect(p.macJobs.ranking.moveToTop(p.mQwen) == .saved)
            await p.mac.sync.sendDeviceNow()
            #expect(await p.cloudChoices(p.macID)?.list?.rows.first == p.mQwen.string)
            // The second edit, not sent yet; then a round that fetches (a push, the 60 s check) brings the first save
            // back.
            #expect(p.macJobs.ranking.moveToTop(p.pApple) == .saved)
            let second = try #require(ModelRowCodec.decodeChoices(try p.mac.store.deviceRow(p.macID)?.choicesData))
            #expect(second.list?.rows.first == p.pApple.string)
            await p.mac.sync.refreshNow()
            let kept = ModelRowCodec.decodeChoices(try p.mac.store.deviceRow(p.macID)?.choicesData)
            #expect(kept?.list == second.list, "the newer edit is kept: \(String(describing: kept))")
            #expect(await p.cloudChoices(p.macID)?.list == second.list, "and sent")
            await p.settleBoth()
            #expect(p.list(p.mac).rows.first == p.pApple)
            p.expectSameList()
            expectConverged(p.devices)
        }

        @Test func editsAreDisabledUntilTheFirstFetchEnds() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            #expect(p.macJobs.ranking.canEdit)
            // A relaunch: sync is on but has not fetched yet, so the list may be stale (D3a).
            await p.mac.relaunch()
            let jobs = p.mac.startSummaries(local: p.local)
            #expect(!jobs.ranking.canEdit)
            #expect(jobs.ranking.moveToTop(p.mQwen) == .notNow)
            #expect(jobs.ranking.setPrompt("Too early.") == .notNow)
            await p.mac.sync.start()
            #expect(jobs.ranking.canEdit)
            #expect(jobs.ranking.moveToTop(p.mQwen) == .saved)
            // With sync off, edits apply to this device's own copy at once (D7).
            try await p.phone.sync.disable(removeCloudCopy: false)
            #expect(p.phoneJobs.ranking.canEdit)
            #expect(p.phoneJobs.ranking.setPrompt("Only here.") == .saved)
            #expect(p.list(p.phone).rows.allSatisfy { $0.device == p.phoneID })
        }

        @Test func aDeviceJoiningAdoptsTheAccountsList() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mQwen, p.pApple, p.mApple], on: p.mac)
            #expect(p.phoneJobs.ranking.setPrompt("Name every decision.") == .saved)
            await p.settleBoth()
            let listStamp = p.phoneJobs.ranking.listStamp
            // C, a second Mac used with sync off: it seeded a list of its own.
            let c = try FakeDevice("C", cloud: p.cloud, channel: CaptureChannel.mac, clock: p.clock, platform: .mac)
            defer { c.cleanup() }
            let cJobs = c.startSummaries()
            let cID = try #require(c.store.deviceRecordID)
            let own = try #require(ModelRowCodec.decodeChoices(try c.store.deviceRow(cID)?.choicesData))
            let cRow = try c.store.deviceRow(cID)
            #expect(own.list?.by == cID && cRow?.choicesAccount == nil)

            await c.sync.enable()
            await settle([p.phone, p.mac, c])
            // It adopted the account's winners with their own stamps; its own rows land at the bottom.
            let row = try #require(try c.store.deviceRow(cID))
            #expect(row.choicesAccount == c.sync.heartbeatState.account)
            #expect(ModelRowCodec.decodeChoices(row.choicesData)?.list?.stamp == listStamp)
            cJobs.ranking.refresh()
            let rows = cJobs.ranking.effective.rows.map(\.ref)
            #expect(Array(rows.prefix(3)) == [p.mQwen, p.pApple, p.mApple], "\(rows)")
            #expect(rows.last == RowRef(device: cID, key: .apple))
            #expect(cJobs.ranking.promptText == "Name every decision.")
            // The others list C's row at the bottom too.
            #expect(p.list(p.phone).rows == rows)
            expectConverged([p.phone, p.mac, c])
        }

        @Test func anAccountChangeIgnoresTheOldDevicesAndThisDevicesOwnCopy() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.pApple, p.mQwen, p.mApple], on: p.phone)
            // The Mac's own edit: its copy then holds the account's list and this prompt.
            #expect(p.macJobs.ranking.setPrompt("Account one only.") == .saved)
            await p.settleBoth()
            let hash1 = try #require(p.mac.sync.heartbeatState.account)
            let before = try #require(try p.mac.store.deviceRow(p.macID))
            #expect(before.choicesAccount == hash1)
            #expect(ModelRowCodec.decodeChoices(before.choicesData)?.prompt?.text == "Account one only.")

            // The Mac signs in to another Apple Account: sync pauses, and only the Mac's own rows count (D7).
            await p.mac.transport.signIn("account-2")
            #expect(p.mac.sync.status == .paused(.accountChanged))
            #expect(p.list(p.mac).rows.allSatisfy { $0.device == p.macID })
            // An edit while paused keeps the copy the first account's: it is never published as a copy of no account.
            #expect(p.macJobs.ranking.moveToTop(p.mApple) == .saved)
            let paused = try #require(try p.mac.store.deviceRow(p.macID))
            #expect(paused.choicesAccount == hash1)

            // The Mac adds its library to the new account.
            await p.mac.sync.resolveAccountChange(merge: true)
            await settle([p.mac], account: "account-2")
            let hash2 = try #require(p.mac.sync.heartbeatState.account)
            #expect(hash2 != hash1)
            // The first account's list and prompt never reach the second account's iCloud.
            let sent = await p.cloudChoices(p.macID, account: "account-2")
            #expect(sent?.prompt?.text == nil, "\(String(describing: sent))")
            #expect(sent?.list?.rows.allSatisfy { RowRef($0)?.device == p.macID } ?? true)
            #expect(sent?.marks.keys.allSatisfy { RowRef($0)?.device == p.macID } ?? true)
            // The Mac reads only its own rows (the phone's record is the first account's), and the default prompt.
            let after = p.list(p.mac)
            #expect(!after.rows.contains { $0.device == p.phoneID } && after.prompt == nil, "\(after)")
            #expect(try p.mac.store.deviceRow(p.macID)?.choicesAccount == hash2)
            // The first account keeps its list.
            #expect(await p.cloudChoices(p.macID)?.prompt?.text == "Account one only.")
            #expect(p.list(p.phone).prompt == "Account one only.")
        }

        /// D29: a reinstalled phone (a new store, the same install id) joins again while the Mac's copy is older than
        /// the phone's own record in iCloud: the phone keeps its own newer copy (the removal and the order), never the
        /// Mac's older winners, and iCloud keeps it too.
        @Test func aReinstalledDeviceKeepsItsOwnNewerChoices() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mQwen, p.pApple, p.mApple], on: p.mac)
            // The phone removes a row and reorders: its copy holds the newest stamps; the Mac has not written since.
            #expect(p.phoneJobs.ranking.remove(p.mApple) == .saved)
            #expect(p.phoneJobs.ranking.moveToTop(p.pApple) == .saved)
            await p.settleBoth()
            let phoneCopy = try #require(await p.cloudChoices(p.phoneID))
            let macCopy = try #require(await p.cloudChoices(p.macID))
            #expect(macCopy.maxRev < phoneCopy.maxRev, "the Mac's copy is older: \(macCopy) vs \(phoneCopy)")
            let before = p.list(p.phone)
            #expect(before.hidden.contains(p.mApple) && before.rows.first == p.pApple)
            try await p.phone.sync.disable(removeCloudCopy: false)   // the old install is gone

            // The app is reinstalled: a new store, the install id kept in the Keychain. It starts (its launch writes
            // its row with sync off), then joins again.
            let again = try FakeDevice("phone", cloud: p.cloud, channel: CaptureChannel.iphone, clock: p.clock,
                                       platform: .iPhone)
            defer { again.cleanup() }
            let jobs = again.startSummaries()
            #expect(again.store.deviceRecordID == p.phoneID)
            await again.sync.enable()
            await settle([again, p.mac])
            jobs.ranking.refresh()
            let row = try #require(try again.store.deviceRow(p.phoneID))
            #expect(row.choicesAccount == again.sync.heartbeatState.account)
            #expect(ModelRowCodec.decodeChoices(row.choicesData)?.list?.stamp == phoneCopy.list?.stamp)
            #expect(jobs.ranking.effective.hidden.contains(p.mApple), "the removal is kept")
            #expect(jobs.ranking.effective.rows.map(\.ref) == before.rows)
            // iCloud still holds the phone's newest copy, and the Mac reads the same list.
            #expect(await p.cloudChoices(p.phoneID)?.list?.stamp == phoneCopy.list?.stamp)
            p.macJobs.ranking.refresh()
            #expect(p.macJobs.ranking.effective.rows.map(\.ref) == before.rows)
            #expect(p.macJobs.ranking.effective.hidden.contains(p.mApple))
        }

        /// D29: a Mac alone on account 1 with its own list and prompt switches to account 2 and back. Back on account
        /// 1, its own record there is that account's copy: the list and the prompt come back, and iCloud's copy is
        /// never overwritten by a fresh list.
        @Test func aDeviceBackOnItsFirstAccountGetsItsOwnCopyBack() async throws {
            let mac = try FakeDevice("solo", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
            defer { mac.cleanup() }
            let local = FakeLocalModelSource(rows: [LocalRow(key: Self.qwen, status: .ready, displayName: "qwen3:14b")])
            let jobs = mac.startSummaries(local: local)
            await mac.sync.enable()
            await settle([mac])
            let macID = try #require(mac.store.deviceRecordID)
            let qwenRow = RowRef(device: macID, key: Self.qwen)
            #expect(jobs.ranking.moveToTop(qwenRow) == .saved)
            #expect(jobs.ranking.setPrompt("Account one's prompt.") == .saved)
            await settle([mac])
            let first = try #require(ModelRowCodec.decodeChoices(try mac.store.deviceRow(macID)?.choicesData))
            let name = SyncRecordID(type: .device, entityID: macID).recordName
            func cloudCopy(_ account: String) async -> SharedChoices? {
                guard case .bytes(let data)? = await mac.cloud.record(account: account, recordName: name)?.fields["choices"]
                else { return nil }
                return ModelRowCodec.decodeChoices(data)
            }
            #expect(await cloudCopy("account-1") == first)

            // To account 2: a list of its own there, without account 1's prompt.
            await mac.transport.signIn("account-2")
            #expect(mac.sync.status == .paused(.accountChanged))
            await mac.sync.resolveAccountChange(merge: true)
            await settle([mac], account: "account-2")
            jobs.ranking.refresh()
            #expect(jobs.ranking.promptText == nil)

            // Back to account 1: its own record there brings the list and the prompt back.
            await mac.transport.signIn("account-1")
            #expect(mac.sync.status == .paused(.accountChanged))
            await mac.sync.resolveAccountChange(merge: true)
            await settle([mac])
            jobs.ranking.refresh()
            #expect(jobs.ranking.promptText == "Account one's prompt.")
            #expect(jobs.ranking.effective.rows.first?.ref == qwenRow)
            let row = try #require(try mac.store.deviceRow(macID))
            let back = try #require(ModelRowCodec.decodeChoices(row.choicesData))
            #expect(back.list == first.list && back.prompt == first.prompt)
            #expect(row.choicesAccount == mac.sync.heartbeatState.account)
            #expect(await cloudCopy("account-1") == first)
        }

        @Test func anOlderBuildDropsTheFieldsAndItsRowIsDerived() async throws {
            // The Mac runs a V9 build: it writes no `models` or `choices`, and fetches without them.
            let p = try await Pair(join: false)
            defer { p.cleanup() }
            await p.mac.relaunch()
            // What the V10 launch of `Pair` wrote is not there in a V9 build's row.
            let macRow = try #require(try p.mac.store.deviceRow(p.macID))
            macRow.modelsData = nil
            macRow.choicesData = nil
            try p.mac.context.save()
            let v9 = DeviceHeartbeat(store: p.mac.store, appVersion: "0.4.0")
            v9.setReport(nil, legacy: .ready, model: "apple.core3")
            await p.mac.transport.dropFields(["models", "choices"])
            await p.phone.sync.enable()
            await p.mac.sync.enable()
            await settle(p.devices)
            #expect(p.phoneJobs.ranking.setPrompt("From the phone.") == .saved)
            await settle(p.devices)
            // The phone lists the Mac's Apple row, derived from its legacy fields.
            p.phoneJobs.ranking.refresh()
            let derived = try #require(p.phoneJobs.ranking.effective.rows.first { $0.ref == p.mApple })
            #expect(derived.status == .ready && derived.device.report == nil && derived.device.legacySummarizer == .ready)
            #expect(derived.identity == ModelChooser.Identity(provider: "apple", model: "apple.core3"))
            // The V9 Mac holds the phone's record without them, and writing its own record clears nothing on the server.
            #expect(try p.mac.store.deviceRow(p.phoneID)?.modelsData == nil)
            p.macClock.advance(16 * 60)
            #expect(v9.noteForeground())
            await settle(p.devices)
            #expect(await p.cloudChoices(p.phoneID)?.prompt?.text == "From the phone.")
            let models = await p.cloud.record(account: Self.account,
                                              recordName: SyncRecordID(type: .device, entityID: p.phoneID).recordName)?
                .fields["models"]
            #expect(models != nil && models != .null)
            #expect(p.phone.pending == 0 && p.mac.pending == 0)
        }

        @Test func theV10CatchUpBringsTheListToADeviceThatUpdated() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            // The Mac ran a V9 build for a while: it fetched the phone's edits without the fields.
            await p.mac.transport.dropFields(["models", "choices"])
            await p.order([p.pApple], on: p.phone)
            #expect(p.phoneJobs.ranking.setPrompt("Short.") == .saved)
            await p.settleBoth()
            #expect(p.list(p.mac).prompt != "Short.")
            await p.mac.transport.dropFields([])
            await p.mac.sync.syncNow()
            #expect(p.list(p.mac).prompt != "Short.", "nothing changed on the server, so no fetch brings them")

            // It updates to V10: the catch-up refetches every device record once.
            p.mac.sync.account.catchUpsDone = (p.mac.sync.account.catchUpsDone ?? [])
                .filter { $0 != SyncCoordinator.CatchUp.devicesV10 }
            try p.mac.context.save()
            await p.mac.relaunch()
            let jobs = p.mac.startSummaries(local: p.local)
            await p.mac.sync.start()
            #expect(await p.mac.transport.refetchCount == 1)
            await p.settleBoth()
            jobs.ranking.refresh()
            #expect(jobs.ranking.promptText == "Short.")
            #expect(jobs.ranking.effective.rows.first?.ref == p.pApple)
            // Every catch-up is done; "devices.v10" is recorded last, after the later "profiles.v11" (V11) it kept.
            #expect(Set(p.mac.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
        }

        // MARK: The choice across devices

        @Test func theMacOnTopMakesThePhonesRecording() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple], on: p.mac)
            let id = try Self.record(on: p.phone)
            await p.phoneJobs.drain()
            let r = try #require(p.phone.recording(id))
            #expect(Self.elsewhereUntil(p.phoneJobs, r)?.device == p.macID, "\(p.phoneJobs.status(of: r))")
            // The Mac's label is its hardware name (D19).
            guard case .elsewhere(.elsewhere(let info, let model, _)) = p.phoneJobs.status(of: r) else {
                Issue.record("not waiting for the Mac")
                return
            }
            #expect(info.label == "MacBook Pro" && model == "Apple's model")
            await p.settleBoth()
            await p.macJobs.drain()
            await p.settleBoth()
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("no summary reached the phone")
                return
            }
            #expect(made.by.device == p.macID)
            #expect(await p.phone.generator.requests.isEmpty)
            #expect(p.phoneJobs.jobsRun == 0 && p.macJobs.jobsRun == 1)
            expectConverged(p.devices)
        }

        @Test func anAwayMacIsPassedAtOnce() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mQwen, p.mApple, p.pApple], on: p.mac)
            // The Mac goes to sleep: `away`, written and sent at once; its jobs stop.
            p.mac.summariesBusy = true
            await p.mac.heartbeat?.noteSleep()?.value
            #expect(p.mac.pending == 0)
            let id = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await p.phoneJobs.drain()
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("the phone waited for an away Mac: \(p.phoneJobs.status(of: try #require(p.phone.recording(id))))")
                return
            }
            #expect(made.by.device == p.phoneID && p.clock.date == Seeds.Dates.d)
            // The Mac wakes: `away` cleared, and the phone waits for it again.
            #expect(p.mac.heartbeat?.noteWake() == true)
            await p.settleBoth()
            let next = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await p.phoneJobs.drain()
            #expect(Self.elsewhereUntil(p.phoneJobs, try #require(p.phone.recording(next)))?.device == p.macID)
        }

        @Test func aFreshMacThatDoesNotDeliverIsPassedAtTwentyMinutesPlusTheStagger() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple], on: p.mac)
            // The Mac stays open and fresh, but its jobs never run.
            p.mac.summariesBusy = true
            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            await p.phoneJobs.drain()
            let seen = try #require(p.phoneJobs.firstSeen[id])
            // The Mac writes its record again before it goes stale (the fast tick, D8).
            p.clock.advance(16 * 60)
            #expect(p.mac.heartbeat?.tick() == true)
            await p.settleBoth()
            await p.phoneJobs.drain()
            let r = try #require(p.phone.recording(id))
            let wait = try #require(Self.elsewhereUntil(p.phoneJobs, r), "\(p.phoneJobs.status(of: r))")
            #expect(wait.device == p.macID)
            // 20 minutes from when the phone had it (or from its due time, if later), plus 2 minutes for its own row's
            // place (second in the list).
            let due = r.createdAt.addingTimeInterval(r.duration)
            #expect(wait.until == max(seen, due).addingTimeInterval(SummaryPolicy.handOverAfter + SummaryPolicy.staggerStep))
            p.clock.set(wait.until.addingTimeInterval(-1))
            await p.phoneJobs.drain()
            #expect(p.phone.recording(id)?.summaryData == nil)
            p.clock.set(wait.until.addingTimeInterval(1))
            await p.phoneJobs.drain()
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("the phone never took over: \(p.phoneJobs.status(of: try #require(p.phone.recording(id))))")
                return
            }
            #expect(made.by.device == p.phoneID)
            #expect(await p.mac.generator.requests.isEmpty)
        }

        /// The mutual wait (§3 row 30): the list is [M.qwen, P.apple, M.apple] and the Mac's qwen has failed on this
        /// recording. The phone waits for M.qwen (its own row is second: 2 minutes of stagger), the Mac for P.apple (its
        /// own runnable row is third: 4 minutes). The phone starts first and reports its job; the Mac then holds.
        @Test func theMutualWaitEndsWithOneWorkingAndTheOtherHolding() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mQwen, p.pApple, p.mApple], on: p.phone)
            let id = try Self.record(on: p.phone)
            // qwen failed on the Mac for this recording: backed off for hours.
            let key = RowFailureKey(recordingID: id, row: p.mQwen)
            p.macJobs.failures[key] = 1
            p.macJobs.retryAt[key] = p.clock.date.addingTimeInterval(3 * 3600)
            await p.settleBoth()
            await p.phoneJobs.drain()
            await p.macJobs.drain()
            let onPhone = try #require(p.phone.recording(id)), onMac = try #require(p.mac.recording(id))
            let phoneWait = try #require(Self.elsewhereUntil(p.phoneJobs, onPhone), "\(p.phoneJobs.status(of: onPhone))")
            let macWait = try #require(Self.elsewhereUntil(p.macJobs, onMac), "\(p.macJobs.status(of: onMac))")
            #expect(phoneWait.device == p.macID && macWait.device == p.phoneID)
            // Both stay fresh.
            p.clock.advance(16 * 60)
            #expect(p.phone.heartbeat?.noteForeground() == true && p.mac.heartbeat?.noteForeground() == true)
            await p.settleBoth()
            await p.phoneJobs.drain()
            await p.macJobs.drain()
            let phoneUntil = try #require(Self.elsewhereUntil(p.phoneJobs, onPhone), "\(p.phoneJobs.status(of: onPhone))").until
            let macUntil = try #require(Self.elsewhereUntil(p.macJobs, onMac), "\(p.macJobs.status(of: onMac))").until
            #expect(macUntil.timeIntervalSince(phoneUntil) == SummaryPolicy.staggerStep, "\(phoneUntil) \(macUntil)")

            // The phone starts first, and reports its job while it works (held here).
            await p.phone.generator.enqueue(.hold)
            p.clock.set(phoneUntil.addingTimeInterval(1))
            p.phoneJobs.pump()
            #expect(await wp3WaitFor(.seconds(60)) { p.phoneJobs.current?.job.id == id })
            #expect(p.phone.heartbeat?.job?.r == id)
            await p.settleBoth()
            // At its own time the Mac holds: the phone is working on it.
            p.clock.set(macUntil.addingTimeInterval(1))
            await p.macJobs.drain()
            let held = p.macJobs.status(of: try #require(p.mac.recording(id)))
            guard case .elsewhere(.working(let info, _)) = held else {
                Issue.record("the Mac does not hold for the phone's job: \(held)")
                p.phoneJobs.captureClaimed()
                return
            }
            #expect(info.id == p.phoneID)
            #expect(p.macJobs.jobsRun == 0 && p.mac.recording(id)?.summaryData == nil)
            #expect(await p.mac.generator.requests.isEmpty)
            #expect(await p.local.fakeProvider(for: Self.qwen)?.textGenerator.requests.isEmpty == true)

            // The phone's job is stopped and runs again; its summary reaches the Mac, which never made one.
            p.phoneJobs.captureClaimed()
            await p.phoneJobs.drain()
            await p.settleBoth()
            guard case .ready(let made)? = p.mac.recording(id)?.storedSummary else {
                Issue.record("the phone's summary did not reach the Mac")
                return
            }
            #expect(made.by.device == p.phoneID)
            #expect(p.phone.heartbeat?.job == nil)
            await p.macJobs.drain()
            #expect(p.macJobs.jobsRun == 0)
        }

        /// The Mac's clock runs 30 minutes ahead: to the Mac the phone was last seen 30 minutes ago, so it passes the
        /// phone's row at the top and makes the summary itself, while the phone makes its own. The first in iCloud is
        /// kept everywhere.
        @Test func bothRunUnderClockSkewAndOneSummaryIsKept() async throws {
            let p = try await Pair(macAhead: 30 * 60)
            defer { p.cleanup() }
            await p.order([p.pApple, p.mApple], on: p.phone)
            // Neither runs until both hold the recording (a round's end pumps the jobs).
            p.phone.summariesBusy = true
            p.mac.summariesBusy = true
            let id = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await p.mac.sync.syncNow()
            #expect(p.mac.recording(id) != nil && p.mac.recording(id)?.summaryData == nil)
            p.phone.summariesBusy = false
            await p.phoneJobs.drain()
            p.mac.summariesBusy = false
            await p.macJobs.drain()
            let phoneMade = try #require(p.phone.recording(id)?.summaryData)
            let macMade = try #require(p.mac.recording(id)?.summaryData)
            #expect(phoneMade != macMade)
            await p.phone.sync.syncNow()
            #expect(await p.cloudSummary(id) == phoneMade)
            await p.settleBoth()
            #expect(await p.cloudSummary(id) == phoneMade)
            for d in p.devices { #expect(d.recording(id)?.summaryData == phoneMade, "\(d.name)") }
            await p.phoneJobs.drain()
            await p.macJobs.drain()
            #expect(p.phoneJobs.jobsRun == 1 && p.macJobs.jobsRun == 1)
            expectConverged(p.devices)
        }

        /// D17: the Mac's row is on top, but the Mac was asleep, so the phone's lower row made the summary. When the Mac
        /// wakes it keeps that summary and never makes it again.
        @Test func aLowerRowsSummaryThatArrivedFirstIsKept() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple], on: p.mac)
            p.mac.summariesBusy = true
            await p.mac.heartbeat?.noteSleep()?.value
            let id = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await p.phoneJobs.drain()
            await p.settleBoth()
            let kept = try #require(p.phone.recording(id)?.summaryData)
            #expect(p.mac.recording(id)?.summaryData == kept)
            #expect(p.mac.heartbeat?.noteWake() == true)
            p.mac.summariesBusy = false
            await p.settleBoth()
            await p.macJobs.drain()
            p.clock.advance(SummaryPolicy.handOverAfter + SummaryPolicy.remoteRemakeDelay + 60)
            await p.macJobs.drain()
            await p.settleBoth()
            #expect(p.macJobs.jobsRun == 0)
            #expect(await p.mac.generator.requests.isEmpty)
            for d in p.devices { #expect(d.recording(id)?.summaryData == kept, "\(d.name)") }
            expectConverged(p.devices)
        }
    }
}

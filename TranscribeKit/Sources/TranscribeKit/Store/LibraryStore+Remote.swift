import Foundation
import SwiftData
import TranscribeCore

/// Writes that come from another device (§8.4 fetch). They go through the same helpers as local edits where a local
/// edit has side effects (`removeRecordingRow`, `forgetCleanup`), and never save: the sync applier saves each chunk
/// together with the sync state rows.
extension LibraryStore {
    // MARK: Insert

    /// A bare local entity for a record that has no local row yet. The caller then applies every group.
    /// A new recording is ready (only ready recordings sync), has its audio named "<id>.wav" and no unseen result. The
    /// audio is not on this device (not in iCloud, not downloaded yet, or not syncing here); a downloaded copy later
    /// points `audioFileName` at itself (`installDownloadedAudio`).
    ///
    /// Audio markers (`.audio`) never get here: `SyncCoordinator` hands them to `AudioSync` first.
    func remoteInsert(_ record: SyncRecord) -> SyncEntity {
        let f = record.fields
        let id = record.id.entityID
        switch record.id.type {
        case .recording:
            let source = f["source"]?.stringValue.flatMap(RecordingSource.init(rawValue:)) ?? .microphone
            let r = Recording(id: id, createdAt: f["createdAt"]?.dateValue ?? clock.now,
                              audioFileName: paths.newAudioFileName(for: id), source: source)
            context.insert(r)
            r.stage = .ready
            r.attemptCount = 0
            r.hasUnseenResult = false
            return .recording(r)
        case .speaker:
            let s = RecordingSpeaker(id: id, key: f["key"]?.stringValue ?? "S1",
                                     ordinal: Int(f["ordinal"]?.intValue ?? 1), colourSlot: Int(f["colourSlot"]?.intValue ?? 0))
            context.insert(s)
            return .speaker(s)
        case .profile:
            let p = VoiceProfile(id: id, name: f["name"]?.stringValue ?? "", colourSlot: Int(f["colourSlot"]?.intValue ?? 0),
                                 embeddingModelKey: f["embeddingModelKey"]?.stringValue ?? "",
                                 now: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(p)
            return .profile(p)
        case .sample:
            let s = VoiceSample(id: id, vector: Self.placeholderVector, embeddingModelKey: f["embeddingModelKey"]?.stringValue ?? "",
                                origin: .strongMatch, addedAt: f["addedAt"]?.dateValue ?? clock.now,
                                speechSeconds: f["speechSeconds"]?.doubleValue ?? 0)
            context.insert(s)
            return .sample(s)
        case .negative:
            let n = VoiceNegative(id: id, vector: Self.placeholderVector, embeddingModelKey: f["embeddingModelKey"]?.stringValue ?? "",
                                  addedAt: f["addedAt"]?.dateValue ?? clock.now, speechSeconds: f["speechSeconds"]?.doubleValue ?? 0)
            context.insert(n)
            return .negative(n)
        case .folder:
            let fd = Folder(id: id, name: f["name"]?.stringValue ?? "", createdAt: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(fd)
            return .folder(fd)
        case .groupLabel:
            // No anchor yet: the body group brings the exact bytes.
            let created = f["createdAt"]?.dateValue ?? clock.now
            let l = VoiceGroupLabel(id: id, text: f["text"]?.stringValue ?? "", createdAt: created,
                                    embeddingModelKey: f["embeddingModelKey"]?.stringValue ?? "",
                                    captureChannel: f["captureChannel"]?.stringValue ?? "", anchors: [])
            context.insert(l)
            return .groupLabel(l)
        case .dictationWord:
            // Never refused for a full list: a word another device added is kept (the cap holds new words added here).
            let text = f["text"]?.stringValue ?? ""
            let w = DictationWord(id: id, key: f["key"]?.stringValue ?? DictationWordRules.key(text), text: text,
                                  now: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(w)
            return .dictationWord(w)
        case .device:
            // V8. Another device's row, or this device's own after its store was replaced (a reinstall keeps the
            // iPhone's Keychain install id): the body group brings every value, V10's `models` and `choices` too.
            let d = LibraryDevice(id: id, kind: f["kind"]?.stringValue ?? "", appVersion: f["appVersion"]?.stringValue ?? "",
                                  summarizerRaw: f["summarizer"]?.stringValue ?? "", now: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(d)
            return .device(d, isLocal: id == deviceRecordID, account: syncAccountHash)
        case .sharePerson:
            // V9. The groups bring every value.
            let p = SharePerson(id: id, label: f["label"]?.stringValue ?? "", senderName: f["senderName"]?.stringValue ?? "",
                                createdAt: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(p)
            return .sharePerson(p)
        case .shareRule:
            // V9. A rule whose person, tag or recording has not arrived (or never will) is kept as it is: inactive here,
            // never cleared on the server (`sharing.md` "Plain ids, never links").
            let r = ShareRule(id: id, personID: f["personID"]?.uuidValue ?? Self.noID,
                              targetKindRaw: f["targetKind"]?.stringValue ?? "", targetID: f["targetID"]?.uuidValue ?? Self.noID,
                              tagNameKey: f["tagNameKey"]?.stringValue, levelRaw: f["level"]?.stringValue ?? "",
                              createdAt: f["createdAt"]?.dateValue ?? clock.now)
            context.insert(r)
            return .shareRule(r)
        case .receivedSummary:
            // V9. Kept even while no copy of its recording is here: a summary that arrives before its copy waits.
            let r = ReceivedSummary(id: id, ownerKey: f["ownerKey"]?.stringValue ?? "",
                                    recordingID: f["recordingID"]?.uuidValue ?? Self.noID,
                                    summaryData: f["summary"]?.bytesValue ?? Data(), madeAt: f["madeAt"]?.dateValue ?? clock.now)
            context.insert(r)
            return .receivedSummary(r)
        case .audio:
            preconditionFailure("audio markers are handled by AudioSync")
        }
    }

    /// Replaced by the record's exact vector bytes as soon as the body group is applied.
    private static let placeholderVector = VoiceVector(raw: [1])!
    /// A plain id field missing from a record (never sent by a build that writes the type): names nothing.
    static let noID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    // MARK: Apply one group

    /// Writes one group of `record` into `e`. A link whose target does not exist yet sets the relationship to nil and
    /// is kept in `unresolved` ([field: uuidString]); a link that resolves (or is cleared) leaves `unresolved`.
    /// Search text is not rebuilt here: the applier rebuilds it once per touched recording (it decodes the transcript).
    func remoteApply(group: String, of record: SyncRecord, to e: SyncEntity, unresolved: inout [String: String]) {
        let v = SyncSchema.values(record.fields, group: group, type: record.id.type)
        typealias G = SyncSchema.Group
        switch (e, group) {
        case (.recording(let r), G.meta):
            if let d = v["createdAt"]?.dateValue { r.createdAt = d }
            if let s = v["source"]?.stringValue { r.sourceRaw = s }
            r.captureChannel = v["captureChannel"]?.stringValue
            r.captureDetailJSON = v["captureDetail"]?.stringValue
            r.languageRaw = v["language"]?.stringValue
        case (.recording(let r), G.title):
            r.title = v["title"]?.stringValue
        case (.recording(let r), G.fav):
            r.isFavourite = v["isFavourite"]?.boolValue ?? false
        case (.recording(let r), G.folder):
            r.folder = resolve("folderID", v, &unresolved) { id in try? self.folder(id) }
        case (.recording(let r), G.tags):
            // V6. A missing list is unknown, never a clear: a record an older build (0.3.8) created has no such
            // field, and a device that never wrote the recording's tags never sends one. So nil stays nil (the tags
            // follow the folder) and a list this device holds is kept (`RemoteApplier.merge` sends it back). A clear
            // arrives as `SyncSchema.noTagsMarker`, which is not an id, so it reads as an empty list. Ids of tags
            // that have not arrived are kept, and noted so they can expire (`noteMissingTags`).
            guard let list = v["tagIDs"]?.stringsValue else { break }
            let ids = Self.sortedIDs(list.compactMap(UUID.init(uuidString:)))
            if r.tagIDs != ids { r.tagIDs = ids }
            noteMissingTags(of: r, unresolved: &unresolved)
        case (.recording(let r), G.summary):
            // V8. A missing summary is unknown, never a clear (`RemoteApplier.merge` keeps a local one and sends it
            // back). The bytes are stored exactly as received, so projecting again gives the server's hash and nothing
            // echoes back; the automatic title is read from them in the same save. The applier rebuilds the search
            // text once per touched recording after every group is applied, so an arriving title is searchable at once.
            guard let data = v["summary"]?.bytesValue else { break }
            r.storeSummaryData(data)
        case (.recording(let r), G.space):
            // V11 (`schema-v11.md`). A group missing both fields is unknown, never a clear (a record a build before V11
            // wrote has neither), so the recording's space here is kept (`RemoteApplier.merge` sends it back). Otherwise
            // the server's pair replaces the local one; `SyncSchema.clearedID` reads as no space.
            guard v["spaceID"] != nil || v["spaceSetByHand"] != nil else { break }
            let raw = v["spaceID"]?.uuidValue
            let space = raw == SyncSchema.clearedID ? nil : raw
            if r.spaceID != space { r.spaceID = space }
            let byHand = v["spaceSetByHand"]?.boolValue
            if r.spaceSetByHand != byHand { r.spaceSetByHand = byHand }
        case (.recording(let r), G.sections):
            // V13 (`tag-sections.md`). Missing is unknown, never a clear (a record a build before V13 wrote has none);
            // the bytes are stored as received, so they project back to the server's hash.
            guard let data = v["sections"]?.bytesValue else { break }
            if r.sectionsData != data { r.sectionsData = data }
        case (.recording(let r), G.result):
            r.duration = v["duration"]?.doubleValue ?? 0
            r.noSpeech = v["noSpeech"]?.boolValue ?? false
            r.marks = v["marks"]?.doublesValue ?? []
            r.peaks = v["peaks"]?.bytesValue.map(SyncValue.unpackFloats) ?? []
            r.asrModelID = v["asrModelID"]?.stringValue
            r.embeddingModelKey = v["embeddingModelKey"]?.stringValue
            r.transcriptData = v["transcript"]?.assetValue
            r.previewText = Self.previewText(r.transcript)

        case (.speaker(let s), G.ident):
            s.recording = resolve("recordingID", v, &unresolved) { id in try? self.recording(id) }
            if let key = v["key"]?.stringValue { s.key = key }
            if let o = v["ordinal"]?.intValue { s.ordinal = Int(o) }
            if let c = v["colourSlot"]?.intValue { s.colourSlot = Int(c) }
            s.cleanSeconds = v["cleanSeconds"]?.doubleValue ?? 0
            s.vectorData = v["vector"]?.bytesValue
            s.embeddingModelKey = v["embeddingModelKey"]?.stringValue
            s.vectorCoherence = v["vectorCoherence"]?.doubleValue
        case (.speaker(let s), G.stats):
            s.turnCount = Int(v["turnCount"]?.intValue ?? 0)
            s.totalSeconds = v["totalSeconds"]?.doubleValue ?? 0
            // V5. Absent means unknown, never "cleared": a record an older build (0.3.3) created has no such field,
            // and nothing sets a source back to nil, so a value this device holds is kept (`RemoteApplier.merge`
            // sends it again).
            if let source = v["captureSource"]?.stringValue { s.captureSource = source }
        case (.speaker(let s), G.label):
            if let l = v["label"]?.stringValue { s.labelRaw = l }
            s.profile = resolve("profileID", v, &unresolved) { id in try? self.profile(id) }
            s.suggestedProfileID = v["suggestedProfileID"]?.uuidValue
            s.nameSnapshot = v["nameSnapshot"]?.stringValue
            s.matchScore = v["matchScore"]?.doubleValue
            s.matchMargin = v["matchMargin"]?.doubleValue
            if let r = s.recording, r.hasUnseenResult, !r.speakers.contains(where: { $0.label == .autoLabelled }) {
                r.hasUnseenResult = false
            }
        case (.speaker(let s), G.rejected):
            s.rejectedProfileIDs = Self.sortedIDs((v["rejectedProfileIDs"]?.stringsValue ?? []).compactMap(UUID.init(uuidString:)))
        case (.speaker(let s), G.discard):
            // V11. Missing is unknown, never a clear (an undone discard is the value `RecordingSpeaker.discardUndone`).
            guard let at = v["discardedAt"]?.dateValue else { break }
            if s.discardedAt != at { s.discardedAt = at }

        case (.profile(let p), G.name):
            if let n = v["name"]?.stringValue { p.name = n }
            if let d = v["namedAt"]?.dateValue { p.namedAt = d }
        case (.profile(let p), G.me):
            p.isMe = v["isMe"]?.boolValue ?? false
        case (.profile(let p), G.auto):
            p.autoLabel = v["autoLabel"]?.boolValue ?? true
        case (.profile(let p), G.colour):
            if let c = v["colourSlot"]?.intValue { p.colourSlot = Int(c) }
        case (.profile(let p), G.meta):
            if let d = v["createdAt"]?.dateValue { p.createdAt = d }
        case (.profile(let p), G.model):
            if let k = v["embeddingModelKey"]?.stringValue { p.embeddingModelKey = k }
        case (.profile(let p), G.tags):
            // V11, as a recording's list (V6): a missing list is unknown, never a clear (a record a V10 build created
            // has none, and a device that never tagged the voice never sends one), so nil stays nil and a list this
            // device holds is kept (`RemoteApplier.merge` sends it back). The marker reads as an empty list. Ids of tags
            // that have not arrived are kept, and noted so they can expire.
            guard let list = v["tagIDs"]?.stringsValue else { break }
            let ids = Self.sortedIDs(list.compactMap(UUID.init(uuidString:)))
            if p.tagIDs != ids { p.tagIDs = ids }
            noteMissingTags(of: p, unresolved: &unresolved)
        case (.profile(let p), G.contact):
            // V12 (`contact-sync.md`). Missing is unknown, never a clear (a record an older build created has none);
            // the marker reads as an unlink (`[]`). The local link (`contactIdentifier`) is not touched here: the
            // app's `ContactBook.reconcile()` finds the contact these fingerprints name in this device's Contacts.
            guard let list = v["contactKeys"]?.stringsValue else { break }
            let keys = ContactKeys.normalised(list)
            if p.contactKeys != keys { p.contactKeys = keys }

        case (.sample(let s), G.body):
            s.profile = resolve("profileID", v, &unresolved) { id in try? self.profile(id) }
            if let bytes = v["vector"]?.bytesValue { s.vectorData = bytes }
            if let k = v["embeddingModelKey"]?.stringValue { s.embeddingModelKey = k }
            if let o = v["origin"]?.stringValue { s.originRaw = o }
            if let d = v["addedAt"]?.dateValue { s.addedAt = d }
            s.speechSeconds = v["speechSeconds"]?.doubleValue ?? 0
            s.sourceRecordingID = v["sourceRecordingID"]?.uuidValue
            s.sourceSpeakerID = v["sourceSpeakerID"]?.uuidValue
            s.clipStart = v["clipStart"]?.doubleValue
            s.clipEnd = v["clipEnd"]?.doubleValue
            s.quote = v["quote"]?.stringValue
            s.captureChannel = v["captureChannel"]?.stringValue
            s.captureInput = v["captureInput"]?.stringValue
        case (.negative(let n), G.body):
            n.profile = resolve("profileID", v, &unresolved) { id in try? self.profile(id) }
            if let bytes = v["vector"]?.bytesValue { n.vectorData = bytes }
            if let k = v["embeddingModelKey"]?.stringValue { n.embeddingModelKey = k }
            if let d = v["addedAt"]?.dateValue { n.addedAt = d }
            n.speechSeconds = v["speechSeconds"]?.doubleValue ?? 0
            n.sourceRecordingID = v["sourceRecordingID"]?.uuidValue
            n.sourceSpeakerID = v["sourceSpeakerID"]?.uuidValue
            n.captureChannel = v["captureChannel"]?.stringValue
            n.captureInput = v["captureInput"]?.stringValue

        case (.groupLabel(let l), G.body):
            l.profile = resolve("profileID", v, &unresolved) { id in try? self.profile(id) }
            l.text = v["text"]?.stringValue ?? ""
            if let d = v["createdAt"]?.dateValue { l.createdAt = d }
            if let d = v["editedAt"]?.dateValue { l.editedAt = d }
            l.embeddingModelKey = v["embeddingModelKey"]?.stringValue ?? ""
            l.captureChannel = v["captureChannel"]?.stringValue ?? ""
            l.anchorVectorData = v["anchor"]?.bytesValue ?? Data()   // the exact bytes: never decoded and packed again
            l.anchorDimension = Int(v["anchorDimension"]?.intValue ?? 0)

        case (.dictationWord(let w), G.body):
            // Exactly what the server holds (aliases over the limit included, from a build with a higher one), so the
            // applied word projects back to the server's hashes and nothing is sent again.
            if let k = v["key"]?.stringValue { w.key = k }
            if let t = v["text"]?.stringValue { w.text = t }
            if let d = v["createdAt"]?.dateValue { w.createdAt = d }
            if let d = v["editedAt"]?.dateValue { w.editedAt = d }
            w.learnedAliases = Self.learnedAliases(v, createdAt: w.createdAt)

        case (.device(let d, let isLocal, let account), G.body):
            // Exactly what the server holds, so the row projects back to the server's hash.
            d.kind = v["kind"]?.stringValue ?? ""
            d.appVersion = v["appVersion"]?.stringValue ?? ""
            d.summarizerRaw = v["summarizer"]?.stringValue ?? ""
            d.summaryModel = v["summaryModel"]?.stringValue
            if let at = v["activeAt"]?.dateValue { d.activeAt = at }
            if let at = v["createdAt"]?.dateValue { d.createdAt = at }
            Self.applyModelFields(v, to: d, isLocal: isLocal, account: account)

        case (.sharePerson(let p), G.name):
            p.label = v["label"]?.stringValue ?? ""
        case (.sharePerson(let p), G.sender):
            p.senderName = v["senderName"]?.stringValue ?? ""
        case (.sharePerson(let p), G.meta):
            if let d = v["createdAt"]?.dateValue { p.createdAt = d }
        case (.sharePerson(let p), G.voice):
            // V11. A plain id as sent (`SharePerson.unlinkedVoice` included); missing is unknown, never a clear.
            guard let id = v["voiceProfileID"]?.uuidValue else { break }
            if p.voiceProfileID != id { p.voiceProfileID = id }

        case (.shareRule(let r), G.meta):
            // Exactly what the server holds (an unknown kind included), so the rule projects back to its hash.
            r.personID = v["personID"]?.uuidValue ?? Self.noID
            r.targetKindRaw = v["targetKind"]?.stringValue ?? ""
            r.targetID = v["targetID"]?.uuidValue ?? Self.noID
            if let d = v["createdAt"]?.dateValue { r.createdAt = d }
        case (.shareRule(let r), G.tagKey):
            r.tagNameKey = v["tagNameKey"]?.stringValue
        case (.shareRule(let r), G.level):
            r.levelRaw = v["level"]?.stringValue ?? ""

        case (.receivedSummary(let r), G.body):
            r.ownerKey = v["ownerKey"]?.stringValue ?? ""
            r.recordingID = v["recordingID"]?.uuidValue ?? Self.noID
            r.summaryData = v["summary"]?.bytesValue ?? Data()
            if let d = v["madeAt"]?.dateValue { r.madeAt = d }

        case (.folder(let f), G.name):
            if let n = v["name"]?.stringValue { f.name = n }
        case (.folder(let f), G.meta):
            if let d = v["createdAt"]?.dateValue { f.createdAt = d }
        case (.folder(let f), G.kind):
            // V11 (`schema-v11.md`). Each of the three space groups: missing is unknown, never a clear, and a value is
            // stored as it came (an unknown kind included, which reads as `.tag`), so it projects back to its hash.
            guard let kind = v["kind"]?.stringValue else { break }
            if f.kindRaw != kind { f.kindRaw = kind }
        case (.folder(let f), G.spaceOrder):
            guard let order = v["spaceOrder"]?.intValue else { break }
            if f.spaceOrder != Int(order) { f.spaceOrder = Int(order) }
        case (.folder(let f), G.spaceRules):
            guard let rules = v["spaceRules"]?.bytesValue else { break }
            if f.spaceRulesData != rules { f.spaceRulesData = rules }
        case (.folder(let f), G.description):
            // V13 (`tag-sections.md`). As the space groups: missing is unknown, a value is stored as it came.
            guard let data = v["description"]?.bytesValue else { break }
            if f.descriptionData != data { f.descriptionData = data }

        default:
            break   // a group this build does not know (never sent by a build with the same `sv`)
        }
    }

    /// The V10 `Device` fields (`model-providers.md` §2.3). Another device's row takes exactly what the server holds
    /// (a record without a field means that device has none). This device's own row never loses a value to a missing
    /// field (a record a V9 build wrote, missing, is never a clear), and `choicesAccount` is never cleared: the
    /// server's `choices` are this account's own record of this device's choices (`adoptOwnChoices`).
    static func applyModelFields(_ v: [String: SyncValue], to d: LibraryDevice, isLocal: Bool, account: String?) {
        let models = v["models"]?.bytesValue, choices = v["choices"]?.bytesValue
        guard isLocal else {
            d.modelsData = models
            d.choicesData = choices
            return
        }
        if let models { d.modelsData = models }
        adoptOwnChoices(choices, to: d, account: account)
    }

    /// This device's own `choices` as the account's zone holds them (D29). That record was written by this install
    /// while it synced with that account, so it is the account's copy of this device's choices: a fetch of it (a
    /// reinstall, a join again after an account switch or Remove iCloud Copy) never loses newer stamps to an older
    /// winner of another device, nor is overwritten by a fresh seed.
    ///
    /// - A missing field is never a clear.
    /// - No copy here, or another account's copy: the server's copy is taken and marked as the account's (another
    ///   account's copy is still in that account's zone).
    /// - The account's copy here, or a copy edited with sync off (no account): both are this device's own edits, so
    ///   they are merged by their stamps (`ModelList.merged`) and marked as the account's; the server's alone when
    ///   either does not read or the merge is over the limits. The account's copy is never replaced outright: a fetched
    ///   or conflict copy of this device's own record can be an older save of it (the change feed returns this
    ///   device's own saves, and a local-change send does not fetch), so a newer edit here keeps its stamps and is
    ///   sent.
    /// - No account known: only a row with no copy takes it.
    ///
    /// Returns whether the copy here changed.
    @discardableResult
    static func adoptOwnChoices(_ choices: Data?, to d: LibraryDevice, account: String?) -> Bool {
        guard let choices else { return false }
        let before = (d.choicesData, d.choicesAccount)
        if let account {
            if d.choicesData != nil, d.choicesAccount == nil || d.choicesAccount == account,
               let local = ModelRowCodec.decodeChoices(d.choicesData),
               let server = ModelRowCodec.decodeChoices(choices) {
                let merged = ModelList.merged(local, server)
                // Unchanged bytes when the server's copy adds nothing (an echo of this device's own save).
                if merged != local {
                    if let bytes = ModelRowCodec.encode(merged) { d.choicesData = bytes } else { d.choicesData = choices }
                }
            } else {
                d.choicesData = choices
            }
            d.choicesAccount = account
        } else if d.choicesData == nil {
            d.choicesData = choices
        }
        return before.0 != d.choicesData || before.1 != d.choicesAccount
    }

    /// The account the store syncs with (`SyncAccountState.accountHash`), or the one it is joining (D29); nil when it
    /// has none.
    var syncAccountHash: String? {
        SyncCoordinator.accountRow(context, create: false)?.accountHash ?? joiningAccountHash
    }

    /// A link field: the target when it exists; nil (and the id kept in `unresolved`) when it has not arrived.
    private func resolve<T>(_ field: String, _ v: [String: SyncValue], _ unresolved: inout [String: String],
                            lookup: (UUID) -> T?) -> T? {
        guard let raw = v[field]?.stringValue, let id = UUID(uuidString: raw) else {
            unresolved.removeValue(forKey: field)
            return nil
        }
        if let target = lookup(id) {
            unresolved.removeValue(forKey: field)
            return target
        }
        unresolved[field] = raw
        return nil
    }

    static func sortedIDs(_ ids: [UUID]) -> [UUID] {
        Array(Set(ids)).sorted { $0.uuidString < $1.uuidString }
    }

    /// A dictation word record's aliases with their learned times (milliseconds in `aliasLearnedAt`, index for index);
    /// a missing time reads as `createdAt`.
    static func learnedAliases(_ v: [String: SyncValue], createdAt: Date) -> [LearnedAlias] {
        let texts = v["aliases"]?.stringsValue ?? []
        let millis = v["aliasLearnedAt"]?.doublesValue ?? []
        return texts.enumerated().map { i, text in
            LearnedAlias(text: text, learnedAt: i < millis.count ?SyncValue.dateFrom(millis: Int64(millis[i])) : createdAt)
        }
    }

    /// Both devices changed the word since they last agreed (`MergePolicy.Action.mergeWord`): writes
    /// `DictationWordRules.merged` of the local word and the server's record into `w`. Does not save.
    func remoteMerge(_ w: DictationWord, with record: SyncRecord) {
        let f = record.fields
        let local = DictationWordRules.WordValue(text: w.text, createdAt: w.createdAt, editedAt: w.editedAt,
                                                 aliases: w.learnedAliases)
        let serverCreated = f["createdAt"]?.dateValue ?? w.createdAt
        let server = DictationWordRules.WordValue(text: f["text"]?.stringValue ?? w.text, createdAt: serverCreated,
                                                  editedAt: f["editedAt"]?.dateValue ?? .distantPast,
                                                  aliases: Self.learnedAliases(f, createdAt: serverCreated))
        let merged = DictationWordRules.merged(local, server)
        w.text = merged.text
        w.createdAt = merged.createdAt
        w.editedAt = merged.editedAt
        w.learnedAliases = merged.aliases
    }

    /// The card preview: the first ~200 characters of the transcript (as `setTranscript` writes it).
    static func previewText(_ document: TranscriptDocument?) -> String {
        guard let document else { return "" }
        let flat = document.turns.isEmpty
            ? document.words.map(\.text).joined(separator: " ")
            : document.turns.map(\.text).joined(separator: " ")
        return String(flat.prefix(200))
    }

    // MARK: Tags not arrived

    /// The `unresolved` key under which a recording's tag ids with no tag here are kept (comma-separated, sorted). Not
    /// a link field: the ids stay in `tagIDs` and are projected from there. `RemoteApplier.finishFetch` forgets the
    /// ids whose tag arrived and drops from the list the ones still missing after `unresolvedLinkLifetime`, as it
    /// drops a link (a tag deleted while another device was adding it there, by a device that never syncs again).
    static let missingTagsKey = "tagIDs"

    /// Notes which of the recording's tag ids have no tag on this device (or forgets the note when none are missing).
    func noteMissingTags(of r: Recording, unresolved: inout [String: String]) {
        Self.note(missing: missingTagIDs(of: r), in: &unresolved)
    }

    /// The recording's explicit tag ids that have no tag on this device, sorted.
    func missingTagIDs(of r: Recording) -> [UUID] { missingTagIDs(in: r.tagIDs) }

    /// Notes which of the voice's tag ids have no tag on this device, as for a recording (V11).
    func noteMissingTags(of p: VoiceProfile, unresolved: inout [String: String]) {
        Self.note(missing: missingTagIDs(of: p), in: &unresolved)
    }

    /// The voice's tag ids that have no tag on this device, sorted (V11).
    func missingTagIDs(of p: VoiceProfile) -> [UUID] { missingTagIDs(in: p.tagIDs) }

    private func missingTagIDs(in ids: [UUID]?) -> [UUID] {
        guard let ids, !ids.isEmpty else { return [] }
        let index = (try? tagIndex()) ?? [:]
        return Self.sortedIDs(ids.filter { index[$0] == nil })
    }

    private static func note(missing: [UUID], in unresolved: inout [String: String]) {
        if missing.isEmpty {
            unresolved.removeValue(forKey: missingTagsKey)
        } else {
            unresolved[missingTagsKey] = missing.map(\.uuidString).joined(separator: ",")
        }
    }

    // MARK: Link resolution

    /// Sets a link whose target has now arrived. Returns false when the target is still missing.
    func resolveLink(field: String, targetID: UUID, on e: SyncEntity) -> Bool {
        switch (e, field) {
        case (.recording(let r), "folderID"):
            guard let f = try? folder(targetID) else { return false }
            r.folder = f
        case (.speaker(let s), "recordingID"):
            guard let r = try? recording(targetID) else { return false }
            s.recording = r
        case (.speaker(let s), "profileID"):
            guard let p = try? profile(targetID) else { return false }
            s.profile = p
        case (.sample(let s), "profileID"):
            guard let p = try? profile(targetID) else { return false }
            s.profile = p
        case (.negative(let n), "profileID"):
            guard let p = try? profile(targetID) else { return false }
            n.profile = p
        case (.groupLabel(let l), "profileID"):
            guard let p = try? profile(targetID) else { return false }
            l.profile = p
        default:
            return true   // an unknown field: drop it
        }
        return true
    }

    /// Whether the relationship behind a link field is set locally (then any unresolved id for it is stale).
    static func linkIsSet(field: String, on e: SyncEntity) -> Bool {
        switch (e, field) {
        case (.recording(let r), "folderID"): r.folder != nil
        case (.speaker(let s), "recordingID"): s.recording != nil
        case (.speaker(let s), "profileID"): s.profile != nil
        case (.sample(let s), "profileID"): s.profile != nil
        case (.negative(let n), "profileID"): n.profile != nil
        case (.groupLabel(let l), "profileID"): l.profile != nil
        default: false
        }
    }

    // MARK: Delete

    /// Applies a delete from another device with the same side effects as the local delete (§8.4):
    /// a recording's audio file and speakers go with it (samples stay); a profile is forgotten (its speakers keep the
    /// name, suggestions and rejections of it are cleared). Does not save.
    func remoteDelete(_ e: SyncEntity) {
        switch e {
        case .recording(let r):
            removeRecordingRow(r)
        case .speaker(let s):
            let r = s.recording
            r?.speakers.removeAll { $0.id == s.id }
            context.delete(s)
            if let r {
                r.hasUnseenResult = r.hasUnseenResult && r.speakers.contains { $0.label == .autoLabelled }
                rebuildSearchText(r)
            }
        case .profile(let p):
            forgetCleanup(p)
        case .sample(let s):
            s.profile?.samples.removeAll { $0.id == s.id }
            context.delete(s)
        case .negative(let n):
            n.profile?.negatives.removeAll { $0.id == n.id }
            context.delete(n)
        case .folder(let f):
            // Its share rules still here (V9) move to a same-name merge survivor or go with it, decided now
            // (`settleShareRules(ofRemovedTag:)`).
            try? settleShareRules(ofRemovedTag: f)
            try? settleVoiceTags(ofRemovedTag: f)
            // V11: recordings here in a space merged away elsewhere move to the survivor (`settleRecordingSpaces`).
            try? settleRecordingSpaces(ofRemovedSpace: f)
            // A tag deleted elsewhere leaves every list here too (`removeTagEverywhere`), with a new primary inside
            // what is left; recordings are kept.
            if (try? removeTagEverywhere(f.id)) == nil {
                for r in f.recordings { r.folder = nil }
            }
            context.delete(f)
        case .groupLabel(let l):
            l.profile?.groupLabels.removeAll { $0.id == l.id }
            context.delete(l)
        case .dictationWord(let w):
            context.delete(w)
        case .device(let d, _, _):
            // Only a removed iCloud copy deletes device records; this device's own row is written again by the
            // heartbeat when it next finds none.
            context.delete(d)
        case .sharePerson(let p):
            // The device that removed the person deleted its rules in the same save; their deletes arrive too.
            context.delete(p)
        case .shareRule(let r):
            context.delete(r)
        case .receivedSummary(let r):
            context.delete(r)
        }
    }

    /// After samples arrive or leave from another device: a profile with no sample on its model but with speakers
    /// needs a new sample; one with a sample on its model does not. A profile with neither is left as it was.
    func recomputeNeedsResample(_ p: VoiceProfile) {
        let hasSample = p.samples.contains { $0.embeddingModelKey == p.embeddingModelKey }
        if hasSample {
            if p.needsResample { p.needsResample = false }
        } else if !p.speakers.isEmpty {
            if !p.needsResample { p.needsResample = true }
        }
    }
}

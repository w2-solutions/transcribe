import Foundation
import TranscribeCore

public extension TranscriptSpeaker {
    /// A speaker of a shared copy (`sharing-ui.md` "Read-only turns"): the name the sender sent (a recognised one as a
    /// guess, drawn as auto-labelled), else "Speaker N", in the colour the sender drew it in. No voice profile and no
    /// suggestion: voices are never shared.
    init(shared s: SharedSpeaker) {
        let label: SpeakerLabelState = s.name == nil ? .unnamed : (s.auto ? .autoLabelled : .named)
        self.init(key: s.key, ordinal: s.ordinal, slot: s.colourSlot, label: label, name: s.printedName)
    }
}

/// What the shared transcript derives from a copy (`SharedTranscriptView` in the apps): its turns and speakers, the
/// withdrawal notices and the chat's input. Pure, apart from reading a `SharedCopy` on the main actor.
public enum SharedTranscriptModel {
    /// The copy's turns and speakers as the transcript list draws them: always the ready layout (only ready recordings
    /// are shared), the speakers from the names the sender sent.
    public static func viewState(document: TranscriptDocument?, speakers: [SharedSpeaker],
                                 duration: TimeInterval) -> TranscriptViewState {
        TranscriptViewState(stage: .ready, document: document, speakers: speakers.map(TranscriptSpeaker.init(shared:)),
                            duration: duration)
    }

    /// The speakers line: every speaker with a turn in the copy, in ordinal order.
    public static func shownSpeakers(_ state: TranscriptViewState) -> [TranscriptSpeaker] {
        let heard = Set(state.turns.compactMap(\.effectiveSpeakerKey))
        return state.speakers.filter { heard.contains($0.key) }
    }

    /// The notice for a copy on screen that a removal took (`sharing-ui.md` "Withdrawn"): one copy withdrawn names it
    /// ("Sam stopped sharing “Weekly sync”."); a whole sender gone reads "Recordings from Sam are no longer shared with
    /// you.", never "Sam stopped sharing", since the user's own Stop Receiving on another of their devices reaches this
    /// one as the same signal (`sharing-recipient.md` "Leave"). `inPlace`: the Mac's detail column, which already shows
    /// the recording ("Sam stopped sharing this recording."). `alongside`: every removal that came with this one; other
    /// whole senders gone at the same time are named too ("Recordings from Sam and Priya are no longer shared with
    /// you.", "…from Sam, Priya and 1 other…", as `SharingCopy.names` words lists), so the notice never names only one
    /// of them (iPhone check, 2026-12-05).
    public static func withdrawalNotice(_ removal: SharedRemovalNotice, title: String, inPlace: Bool = false,
                                        alongside: [SharedRemovalNotice] = []) -> String {
        let sent = removal.senderName.flatMap { $0.isEmpty ? nil : $0 }
        if removal.wholeSender {
            var names = [sent ?? SharingCopy.someone.lowercased()]
            for other in alongside where other.wholeSender && other != removal {
                let name = other.senderName.flatMap { $0.isEmpty ? nil : $0 } ?? SharingCopy.someone.lowercased()
                if !names.contains(name) { names.append(name) }
            }
            return SharingCopy.removedAll(SharingCopy.names(names))
        }
        let name = sent ?? SharingCopy.someone
        return inPlace ? SharingCopy.removedHere(name) : SharingCopy.removedOne(name, title: title)
    }

    /// Chat is offered on a copy (`sharing-ui.md` "The shared transcript"): at the transcript level or higher, with
    /// turns to read, and only while the chosen provider runs on this device (another person's transcript never goes
    /// to a model server or a hosted model; the stubs included). `provider` nil: no model providers on this device.
    public static func offersChat(level: ShareLevel?, hasTurns: Bool, provider: LanguageProviderKind?) -> Bool {
        guard level?.includesTranscript == true, hasTurns, let provider else { return false }
        switch provider {
        case .apple, .fake: return true
        case .localServer, .remoteAPI: return false
        }
    }

    /// The first removal that took a copy now on screen (`open`, by key), with that key.
    public static func removal(of open: Set<String>, in removals: [SharedRemovalNotice]) -> (SharedRemovalNotice, String)? {
        for removal in removals {
            if let key = removal.keys.first(where: open.contains) { return (removal, key) }
        }
        return nil
    }
}

public extension ChatTranscript {
    /// A shared copy's chat transcript, read on the main actor without decoding anything (as `source(_ Recording)`):
    /// its speakers named as the copy's summary inputs name them (`SharedSpeaker.printedName`).
    static func source(sharedCopyKey key: String, title: String, createdAt: Date, duration: TimeInterval,
                       transcriptData: Data?, language: String?, speakers: [SharedSpeaker]) -> Source {
        var names: [String: String] = [:]
        for s in speakers where names[s.key] == nil { names[s.key] = s.printedName }
        return Source(id: key, title: title, date: createdAt, duration: duration, transcriptData: transcriptData,
                      language: language, names: names)
    }
}

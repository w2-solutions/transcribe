import Foundation
import Observation
import TranscribeCore
import TranscribeKit

enum Route: Hashable {
    case transcript(UUID)
    case voices
    case voice(UUID)
    case settings
    /// A page pushed from the iPhone's Settings root (iCloud, Always-on, Troubleshooting). The Mac shows Settings in
    /// its own window, so there it means Settings, at the matching tab.
    case settingsPage(SettingsPage)
    case modelSettings
    case language
    case attributions
    /// Settings → Sharing's person detail (`sharing-ui.md` "Owner screens"). The Mac shows it in its Settings window's
    /// Sharing tab (`MacSettingsNavigator.sharePerson`).
    case sharePerson(UUID)
}

struct NameSpeakerContext: Hashable, Identifiable {
    enum Mode: Hashable {
        case name                       // "Who is this?" — whole speaker
        case correct(turnID: UUID?)     // "Who said this?" — from "Wrong speaker? Change"; turnID enables "Just this turn"
    }
    var recordingID: UUID
    var key: SpeakerKey
    var mode: Mode = .name
    var followUps: [SpeakerKey] = []    // "Name speakers" walks every unnamed speaker in ordinal order
    var id: String { "\(recordingID.uuidString)-\(key)-\(followUps.count)" }
}

enum SheetRoute: Identifiable, Hashable {
    case nameSpeaker(NameSpeakerContext)
    var id: String { switch self { case .nameSpeaker(let c): "name-\(c.id)" } }
}

@MainActor @Observable
final class Router {
    var path: [Route] = []
    var sheet: SheetRoute?
    var isRecordingPresented = false
    /// Mac: bumped to bring the Recording window to the front. It can be open but covered or minimised, which leaves
    /// `isRecordingPresented` true, so setting that flag again would change nothing.
    var recordingFocusRequest = 0
    /// iPhone: the transcript whose chat should open once it shows (the `chat:<ref>` launch route). The transcript
    /// clears it.
    var chatRequest: UUID?
    /// Shows the recording screen (and on the Mac brings its window to the front).
    func presentRecording() { isRecordingPresented = true; recordingFocusRequest += 1 }
    func showTranscript(_ id: UUID, replacingPath: Bool = false) { if replacingPath { path = [.transcript(id)] } else { path.append(.transcript(id)) } }
    func popToLibrary() { path.removeAll() }

    /// A tag the Library should filter by, asked for from somewhere else (a tag chip in a transcript's header or its
    /// "Show recordings tagged …"). The Library selects that tag's chip (the Mac its sidebar tag) and clears this.
    var libraryTagRequest: UUID?

    /// Shows the Library filtered by a tag. The iPhone pops to the Library first; on the Mac the Library is always on
    /// screen beside the transcript, so only the request is set.
    func showLibrary(tag: UUID) {
        #if os(iOS)
        path.removeAll()
        #endif
        libraryTagRequest = tag
    }
    func nameSpeaker(_ ctx: NameSpeakerContext) { sheet = .nameSpeaker(ctx) }

    /// Recordings or voices deleted while on screen (by sync from another device, or elsewhere on this one): their
    /// transcript or voice screen pops back to the screen before it, and a name sheet for such a recording closes.
    func dropGone(recordings: Set<UUID>, profiles: Set<UUID>) {
        guard !recordings.isEmpty || !profiles.isEmpty else { return }
        let pruned = GoneModels.prune(path) { route in
            switch route {
            case .transcript(let id): recordings.contains(id)
            case .voice(let id): profiles.contains(id)
            default: false
            }
        }
        if pruned != path { path = pruned }
        if case .nameSpeaker(let ctx)? = sheet, recordings.contains(ctx.recordingID) { sheet = nil }
    }
}

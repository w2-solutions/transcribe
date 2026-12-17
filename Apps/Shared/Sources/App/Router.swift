import Foundation
import Observation
import TranscribeCore
import TranscribeKit

enum Route: Hashable {
    case transcript(UUID)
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
    /// A copy shared with this account, by its key (`SharedCopy.key`): pushed on the iPhone's current tab (from home, Search
    /// or a launch route); the Mac selects it in its home's timeline (`MacRootView.absorb`).
    case sharedRecording(String)
    /// The redesign's person page (`PersonView`, `people.md`), by voice profile id. The Mac shows it in its People
    /// section (`MacPeopleView`).
    case person(UUID)
    /// A space's page (`SpaceDetailView`, `spaces.md`), by its `Folder` id.
    case space(UUID)
    /// Manage Spaces (`ManageSpacesView`, `spaces.md`).
    case manageSpaces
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

/// The iPhone's tabs (`TabShell`, `home-timeline.md` "iPhone shell"). The Mac's home has Recordings and People only
/// (`MacHomePane`).
enum HomeTab: Hashable, CaseIterable { case recordings, people, search, settings }

/// A tab asked for from outside the tab bar (a launch route, an accepted share, a transcript's tag chip), with the path
/// its stack should show. `TabShell` selects the tab, sets the path and clears the request.
struct TabRequest: Equatable {
    var tab: HomeTab
    var path: [Route] = []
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
    /// Back to the current tab's root (iPhone; the Mac's detail column has nothing pushed to pop).
    func popToLibrary() { path.removeAll() }

    /// iPhone: the tab `TabShell` should show, with the path its stack should take (cleared once applied).
    var tabRequest: TabRequest?

    /// iPhone: shows a tab, with `path` pushed on its stack (`TabShell`).
    func show(tab: HomeTab, path: [Route] = []) { tabRequest = TabRequest(tab: tab, path: path) }

    /// iPhone: Show (Everything, Mine, Shared with me) that Recordings should switch to, at All (an accepted share, the
    /// `shared` launch route; a sender in People opens Search instead since 2026-12-17). `HomeView` applies it and
    /// clears it.
    var homeWhoseRequest: WhoseFilter?

    /// iPhone: Recordings at All with Show → Shared with me (where the copies shared with the user are, decision 4).
    func showSharedWithMe() {
        homeWhoseRequest = .sharedWithMe
        show(tab: .recordings)
    }

    /// A tag the recordings should be found by, asked for from somewhere else (a tag chip in a transcript's header or
    /// its "Show recordings tagged …"). The iPhone's Search adds it as a chip (`SearchTabView`); the Mac's home adds it
    /// to its search (`MacTimelineColumn`). Each clears it.
    var libraryTagRequest: UUID?

    /// Finds the recordings with a tag. The iPhone opens the Search tab, which adds the tag as a chip; on the Mac the
    /// home is always on screen beside the transcript, so only the request is set.
    func showLibrary(tag: UUID) {
        #if os(iOS)
        show(tab: .search)
        #endif
        libraryTagRequest = tag
    }

    /// One filter the recordings should be found by, alone (no other chip, no space, no words), asked for from
    /// somewhere else: People's "Shared with you" row (a sender) and a person page's "Show all" (a voice). The
    /// iPhone's Search replaces its search with it (`SearchTabView`); the Mac's home does (`MacRootView.showOnly`),
    /// with the switcher at All. Each clears it. Unlike `libraryTagRequest`, which adds a chip to the search there.
    var searchRequest: SearchTabFilter?

    /// The recordings someone shared with this account (`SharedSection.ownerKey`), and nothing else (2026-12-17, Liam:
    /// People → Shared with you → a name shows "just their recordings … in the search screen with the filter
    /// applied"; `search-tab.md` "Shared by one sender"). The iPhone opens the Search tab with that sender's chip.
    func showRecordings(sharedBy ownerKey: String) { showRecordings(only: .sender(ownerKey)) }

    /// The recordings a voice is named in, and nothing else (a person page's "Show all"; `people.md`).
    func showRecordings(person profileID: UUID) { showRecordings(only: .library(.person(profileID))) }

    private func showRecordings(only filter: SearchTabFilter) {
        #if os(iOS)
        show(tab: .search)
        #endif
        searchRequest = filter
    }
    func nameSpeaker(_ ctx: NameSpeakerContext) { sheet = .nameSpeaker(ctx) }

    /// Recordings or voices deleted while on screen (by sync from another device, or elsewhere on this one): their
    /// transcript or voice screen pops back to the screen before it, and a name sheet for such a recording closes.
    func dropGone(recordings: Set<UUID>, profiles: Set<UUID>) {
        guard !recordings.isEmpty || !profiles.isEmpty else { return }
        let pruned = GoneModels.prune(path) { route in
            switch route {
            case .transcript(let id): recordings.contains(id)
            case .person(let id): profiles.contains(id)
            default: false
            }
        }
        if pruned != path { path = pruned }
        if case .nameSpeaker(let ctx)? = sheet, recordings.contains(ctx.recordingID) { sheet = nil }
    }

    /// Shared copies that are no longer here (withdrawn, the user stopped receiving, another account): their screens
    /// pop back to the screen before them (`sharing-ui.md` "Withdrawn"). `live` is every copy key the visible pair
    /// holds.
    func dropGoneShared(live: Set<String>) {
        let pruned = GoneModels.prune(path) { route in
            switch route {
            case .sharedRecording(let key): !live.contains(key)
            default: false
            }
        }
        if pruned != path { path = pruned }
    }
}

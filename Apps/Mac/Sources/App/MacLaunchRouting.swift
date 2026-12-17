import Foundation
import TranscribeCore
import TranscribeKit

/// Applies a resolved `TRANSCRIBE_ROUTE` to the Mac window: a section of the home (Recordings or People) and its
/// selection, the recording window (through `MacRecordingStarter`, so the Mac audio explainer shows first when it should), or the Settings
/// window at a tab ("settings:<page>"). The lookups are shared with the iPhone (`LaunchRouting.resolve`).
@MainActor enum MacLaunchRouting {
    static func apply(_ route: ResolvedRoute, raw: LaunchRoute, selection: MacSelection, starter: MacRecordingStarter,
                      navigator: MacSettingsNavigator, router: Router, env: AppEnvironment,
                      openSettings: @escaping () -> Void) {
        // "settings:<page>" picks the tab before the window opens.
        if case .settingsPage(let page) = raw {
            navigator.show(page)
            openSettings()
            return
        }
        switch route {
        case .library:
            selection.sidebar = .all
        case .recording:
            Task {
                // Live text needs ready models; give the detached prepare a moment (fake engine: well under 1 s).
                for _ in 0..<40 where !env.models.isReady { try? await Task.sleep(for: .milliseconds(50)) }
                starter.start(origin: .launchRoute)
            }
        case .people:
            MacHomeState.shared.show(.people)
        case .settings:
            openSettings()
        case .models, .attributions:
            navigator.tab = route == .models ? .recording : .about
            openSettings()
        case .transcript(let id):
            selection.sidebar = .all
            selection.recording = id
        case .chat(let id):
            selection.sidebar = .all
            selection.recording = id
            selection.chatOpen = true
        case .name(let id, let key):
            selection.sidebar = .all
            selection.recording = id
            Task {
                // Let the transcript appear before presenting the sheet.
                try? await Task.sleep(for: .milliseconds(400))
                router.nameSpeaker(NameSpeakerContext(recordingID: id, key: key))
            }
        case .person(let id):
            MacHomeState.shared.show(.people)
            selection.voice = id
        case .sharedWithMe:
            MacRootView.showShared(copyKey: nil, ownerKey: nil, selection: selection, env: env)
        case .sharedItem(let key):
            MacRootView.showShared(copyKey: key, ownerKey: nil, selection: selection, env: env)
        case .manageSpaces:
            router.path = [.manageSpaces]   // MacRootView.absorb shows it as a sheet
        case .space(let id):
            router.path = [.space(id)]
        }
    }
}

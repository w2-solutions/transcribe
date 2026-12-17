import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

/// A `LaunchRoute` with its references looked up in the library: where the app should open.
enum ResolvedRoute: Equatable {
    /// `people` is the launch route `voices`: People (the iPhone's tab, the Mac home's section).
    case library, recording, people, settings, models, attributions
    case transcript(UUID)
    /// The transcript with its chat open.
    case chat(UUID)
    case name(UUID, SpeakerKey)
    /// A person's page (`PersonView`), the launch route `voice:<name>`.
    case person(UUID)
    /// The copies shared with this account (the iPhone's Recordings with Show → Shared with me; the Mac's first
    /// sender).
    case sharedWithMe
    /// A shared copy by its key (`SharedCopy.key`).
    case sharedItem(String)
    /// Manage Spaces, and a space's page (`spaces.md`).
    case manageSpaces
    case space(UUID)
}

/// Applies `TRANSCRIBE_ROUTE` once, after launch (§4.10). `resolve` is shared by both apps; each app then
/// applies the result to its own navigation (`apply` here for the iPhone's stack, `MacLaunchRouting` on the Mac).
@MainActor enum LaunchRouting {
    /// Looks up the route's references. A recording reference that matches nothing resolves to Recordings;
    /// a voice name that matches no profile resolves to People.
    static func resolve(_ route: LaunchRoute, env: AppEnvironment) async -> ResolvedRoute {
        switch route {
        case .library: return .library
        case .recording: return .recording
        case .voices: return .people
        case .settings: return .settings
        case .settingsPage: return .settings    // the page itself: `settingsPage(_:)` (iPhone), `MacLaunchRouting` (Mac)
        case .modelSettings: return .models
        case .attributions: return .attributions
        case .transcript(let ref):
            guard let id = recordingID(ref, env: env) else { return .library }
            return .transcript(id)
        case .nameSpeaker(let ref, let key):
            guard let id = recordingID(ref, env: env) else { return .library }
            return .name(id, key)
        case .chat(let ref):
            guard let id = recordingID(ref, env: env) else { return .library }
            return .chat(id)
        case .sharedWithMe:
            return env.sharedWithMe == nil ? .library : .sharedWithMe
        case .sharedItem(let n):
            // The launch's first fetch may still run: its copies are what `n` counts. An index past the end lands on
            // Recordings as it opens (tranche 3b).
            guard let shared = env.sharedWithMe else { return .library }
            await shared.fetchNow()
            let items = shared.sections().flatMap(\.items)
            return items.indices.contains(n) ? .sharedItem(items[n].key) : .library
        case .manageSpaces:
            return .manageSpaces
        case .space(let name):
            let folders = (try? env.container.mainContext.fetch(FetchDescriptor<Folder>())) ?? []
            guard let space = folders.first(where: { $0.isSpace && $0.title.caseInsensitiveCompare(name) == .orderedSame }) else {
                return .manageSpaces
            }
            return .space(space.id)
        case .voice(let name):
            let profiles = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
            guard let profile = profiles.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                return .people
            }
            return .person(profile.id)
        }
    }

    /// The phone's apply, called from `RootView`: a tab of `TabShell` (`Router.show(tab:path:)`) or a push on the tab
    /// showing (Recordings at launch).
    static func apply(_ route: ResolvedRoute, router: Router, env: AppEnvironment) {
        switch route {
        case .library:
            break
        case .recording:
            Task {
                // Live text needs ready models; give the detached prepare a moment (fake engine: well under 1 s).
                for _ in 0..<40 where !env.models.isReady { try? await Task.sleep(for: .milliseconds(50)) }
                do {
                    try await env.recorder.start()
                    router.isRecordingPresented = true
                } catch {
                    // Mic denied or engine failure: stay on Recordings.
                }
            }
        case .people:
            router.show(tab: .people)
        case .settings:
            router.show(tab: .settings)
        case .models:
            router.show(tab: .settings, path: [.modelSettings])
        case .attributions:
            router.show(tab: .settings, path: [.attributions])
        case .transcript(let id):
            router.showTranscript(id, replacingPath: true)
        case .chat(let id):
            // The transcript opens its sheet once it is on screen and ready.
            router.chatRequest = id
            router.showTranscript(id, replacingPath: true)
        case .name(let id, let key):
            router.showTranscript(id, replacingPath: true)
            Task {
                // Let the push settle before presenting the sheet.
                try? await Task.sleep(for: .milliseconds(400))
                router.nameSpeaker(NameSpeakerContext(recordingID: id, key: key))
            }
        case .person(let id):
            router.show(tab: .people, path: [.person(id)])
        case .sharedWithMe:
            router.showSharedWithMe()
        case .sharedItem(let key):
            // Pushed on Recordings with nothing under it: back is home (tranche 3b).
            env.sharedWithMe?.markSeen(key: key)
            router.show(tab: .recordings, path: [.sharedRecording(key)])
        case .manageSpaces:
            router.path = [.manageSpaces]
        case .space(let id):
            router.path = [.manageSpaces, .space(id)]
        }
    }

    /// "settings:<page>": the page asked for. `ResolvedRoute` keeps it as `.settings` (the Mac's launch routing
    /// switches over it), so each app reads the page from the route itself.
    static func settingsPage(_ route: LaunchRoute) -> SettingsPage? {
        if case .settingsPage(let page) = route { return page }
        return nil
    }

    #if os(iOS)
    /// iPhone: the Settings tab with the page pushed over its root; the Mac-only pages (Shortcuts, Claude, Updates)
    /// open the root (`settings-redesign.md`).
    static func apply(page: SettingsPage, router: Router) {
        router.show(tab: .settings, path: SettingsPagesModel.title(page) == nil ? [] : [.settingsPage(page)])
    }
    #endif

    /// "latest" = newest recording; "n" = n-th in library order (newest first).
    static func recordingID(_ ref: String, env: AppEnvironment) -> UUID? {
        let descriptor = FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let all = (try? env.container.mainContext.fetch(descriptor)) ?? []
        if ref == "latest" { return all.first?.id }
        if let i = Int(ref), all.indices.contains(i) { return all[i].id }
        return nil
    }
}

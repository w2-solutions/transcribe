import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var router = Router()

    /// The Library (the default), or the redesign's tab bar with `-newHome` or the Debug setting
    /// (`AppEnvironment.usesNewHome`, `redesign-skeleton.md`).
    @ViewBuilder private var root: some View {
        if env.usesNewHome {
            TabShell()
        } else {
            NavigationStack(path: $router.path) {
                LibraryView()
                    .navigationDestination(for: Route.self) { route in PhoneRouteDestination(route: route) }
            }
        }
    }

    var body: some View {
        root
        .presentRecording(isPresented: $router.isRecordingPresented) { RecordingView() }
        .sheet(item: $router.sheet) { sheet in
            switch sheet { case .nameSpeaker(let ctx): NameSpeakerSheet(context: ctx).id(ctx.id) }
        }
        // Outside the sheet, so the Undo toast outlives the Name sheet's close (`people.md`, tranche 2.5).
        .discardUndoHost(bottomInset: env.usesNewHome ? 88 : 0)
        .modifier(AutoCopyObserver())
        .modifier(GoneModelObserver())
        .syncPrompts()
        // After an accept (an invitation or a pasted link): Shared with me, where that sender's recordings are, once a
        // sender is here. With none yet (the fetch after the accept failed, or iCloud does not list the zone yet) the
        // Library stays, and its entry row comes when the sender does, as the Mac falls back to All Recordings.
        .sharingPrompts(onAccepted: { _ in
            if env.sharedWithMe?.hasSenders == true { router.path = [.sharedWithMe] }
        })
        // A system end while the recording screen is minimised: the recorder has already stopped and saved.
        // With the screen showing, RecordingView presents this alert instead.
        .alert(env.recorder.systemStop.map { RecordingStatus.systemStopTitle($0.reason) } ?? "Recording stopped",
               isPresented: Binding(get: { env.recorder.systemStop != nil && !router.isRecordingPresented },
                                    set: { if !$0 { env.recorder.acknowledgeSystemStop() } }),
               presenting: env.recorder.systemStop) { stop in
            Button("Show") {
                env.recorder.acknowledgeSystemStop()
                if let id = stop.recordingID { router.showTranscript(id, replacingPath: true) }
            }
            Button("OK", role: .cancel) { env.recorder.acknowledgeSystemStop() }
        } message: { stop in
            Text(RecordingStatus.systemStopMessage(stop.reason))
        }
        #if DEBUG
        // UI tests only: whether anything plays, after the screen that played it has gone (M25: a withdrawn copy's
        // audio stops).
        .overlay(alignment: .topLeading) { if env.config.uiTesting { PlaybackStateProbe() } }
        #endif
        .preferredColorScheme(env.settings.appearance == .light ? .light : env.settings.appearance == .dark ? .dark : nil)
        .environment(\.tagIconStyle, env.settings.tagIconStyle)
        .tint(DS.Colour.accent)
        .environment(router)
        .task {
            await env.onLaunch()
            if let route = env.config.route {
                if let page = LaunchRouting.settingsPage(route) {
                    LaunchRouting.apply(page: page, router: router)
                } else {
                    LaunchRouting.apply(await LaunchRouting.resolve(route, env: env), router: router, env: env)
                }
            }
        }
    }
}

/// Where each `Route` goes on the iPhone, for the Library's stack and the tab bar's (`TabShell`).
struct PhoneRouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .transcript(let id): TranscriptView(recordingID: id)
        case .voices: VoicesView()
        case .voice(let id): VoiceDetailView(profileID: id)
        case .settings: SettingsRootView()
        case .settingsPage(let page): SettingsPageView(page: page)
        case .modelSettings: ModelSettingsView()
        case .language: LanguagePickerView()
        case .attributions: AttributionsView()
        case .sharePerson(let id): SharePersonDetailView(personID: id)
        case .sharedWithMe: SharedWithMeView()
        case .sharedRecording(let key): SharedTranscriptView(copyKey: key)
        case .person(let id): PersonView(profileID: id)
        case .space(let id): SpaceDetailView(spaceID: id)
        case .manageSpaces: ManageSpacesView()
        }
    }
}

#if DEBUG
/// A 1 pt element whose value is "playing", "stopped" (a file loaded, not playing) or "unloaded" (none: a shared
/// copy's file deleted lets the player go, `PlaybackController.unload`) (`AX.Player.state`), for UI tests; only this
/// view observes the player.
private struct PlaybackStateProbe: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Playback state")
            .accessibilityValue(env.player.isPlaying ? "playing" : env.player.loadedURL == nil ? "unloaded" : "stopped")
            .accessibilityIdentifier(AX.Player.state)
    }
}
#endif

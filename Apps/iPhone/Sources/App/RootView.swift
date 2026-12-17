import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var router = Router()

    var body: some View {
        // The redesign's tab bar, the only root since the swap (2026-12-16; `redesign-skeleton.md`).
        TabShell()
        .presentRecording(isPresented: $router.isRecordingPresented) { RecordingView() }
        .sheet(item: $router.sheet) { sheet in
            switch sheet { case .nameSpeaker(let ctx): NameSpeakerSheet(context: ctx).id(ctx.id) }
        }
        // Outside the sheet, so the Undo toast outlives the Name sheet's close (`people.md`, tranche 2.5).
        .discardUndoHost(bottomInset: 88)
        .modifier(AutoCopyObserver())
        .modifier(GoneModelObserver())
        .syncPrompts()
        // After an accept (an invitation or a pasted link): Recordings at All with Show → Shared with me, where that
        // sender's recordings are, once a sender is here. With none yet (the fetch after the accept failed, or iCloud
        // does not list the zone yet) the screen stays, and the copies join the timeline when the sender does.
        .sharingPrompts(onAccepted: { _ in
            if env.sharedWithMe?.hasSenders == true { router.showSharedWithMe() }
        })
        // A w2solutions.ai invite link (a universal link) opens Accept. `ShareSceneDelegate` gets it too; the inbox
        // takes one tap once (contact-sharing.md "Release 2: the link, the invite page and accepting").
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { _ = ShareInviteInbox.shared.receive(link: url) }
        }
        .onOpenURL { url in _ = ShareInviteInbox.shared.receive(link: url) }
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

/// Where each `Route` goes on the iPhone, for each of the tab bar's stacks (`TabShell`).
struct PhoneRouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .transcript(let id): TranscriptView(recordingID: id)
        case .settings: SettingsRootView()
        case .settingsPage(let page): SettingsRedesignPageView(page: page)
        case .modelSettings: ModelSettingsView()
        case .language: LanguagePickerView()
        case .attributions: AttributionsView()
        case .sharePerson(let id): SharePersonDetailView(personID: id)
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

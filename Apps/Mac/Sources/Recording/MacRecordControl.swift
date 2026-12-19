import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The record control's shared pieces (glass build of 2026-12-19): the Record capsule itself is `MacTopBar`'s
// (`RecordCapsule`); the old sidebar capsule (`MacHomeRecordControl`) and the live strip with its stop button
// (`MacLiveStripDock`) are gone: while recording the capsule reads "Stop · 12:04" and the sidebar's Now area has the
// recording line.

/// The Record capsule's menu (board M-RecordMenu; `RecordMenuModel`): under "Record From" one verb per source, the
/// current one ticked, each starting a recording from that source and making it this Mac's source (as File → Record
/// From); then Import Audio… and Always-On Listening…. With no Mac audio on this engine there are no verbs. The
/// first-launch pane's source menu shows the same items.
struct MacRecordMenuItems: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacRecordingStarter.self) private var starter

    var body: some View {
        let model = RecordMenuModel.make(current: env.settings.recordingSource,
                                         macAudioAvailable: env.macAudioAvailable,
                                         busy: env.recorder.isActive || starter.isStarting)
        if !model.verbs.isEmpty {
            Section(RecordMenuModel.heading) {
                ForEach(model.verbs) { verb in
                    Toggle(isOn: Binding(get: { verb.isCurrent },
                                         // Any choice records, the current (ticked) source too: a toggle's set gets
                                         // false for the ticked one, which recorded nothing (G4).
                                         set: { _ in starter.record(from: verb.source, origin: .recordControl) })) {
                        Text(verb.title)
                    }
                    .accessibilityIdentifier(AX.Mac.toolbarRecordSource(verb.id))
                }
            }
            .disabled(!model.isEnabled)
            Divider()
        }
        Button("Import Audio…") { selection.importRequested = true }
        if AlwaysOnMenuItem.isOffered(env) {
            Button(AlwaysOnMenuItem.title) { AlwaysOnMenuItem.choose(env: env, selection: selection) }
        }
    }
}

/// "Always-On Listening…" in the record control's menu and the menu bar item: offered only while always-on is off and
/// can be turned on here. The first time it opens the consent sheet in the main window; afterwards it turns always-on
/// on.
@MainActor enum AlwaysOnMenuItem {
    static let title = "Always-On Listening…"

    static func isOffered(_ env: AppEnvironment) -> Bool {
        !env.settings.alwaysOn && env.alwaysOn.mayChangeSetting && env.alwaysOn.unavailableFootnote(whileOff: true) == nil
    }

    static func choose(env: AppEnvironment, selection: MacSelection) {
        guard isOffered(env) else { return }
        if env.settings.alwaysOnConsentShown {
            Task { await env.alwaysOn.enable() }
        } else {
            selection.alwaysOnConsentRequested = true
        }
    }
}

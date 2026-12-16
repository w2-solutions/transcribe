import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The iPhone's new root (redesign of 2026-12-16; board Main; `home-timeline.md` "iPhone shell"): a tab bar with
/// Recordings, People, the record key in the middle, Search and Settings. Shown instead of the Library with `-newHome`
/// or the Debug setting (`AppEnvironment.usesNewHome`) until the swap (tranche 3.1).
///
/// SKELETON (workstream 0.3; tranche 2.1 owns it): the record key is a plain tab that records when chosen and gives the
/// selection back; only the selected tab's stack follows `Router.path`, which is cleared when the tab changes.
struct TabShell: View {
    enum Slot: Hashable { case recordings, people, record, search, settings }

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var selection: Slot = .recordings
    @State private var isStarting = false
    @State private var isShowingMicDenied = false
    @State private var failure: String?

    var body: some View {
        TabView(selection: $selection) {
            Tab("Recordings", systemImage: "waveform", value: Slot.recordings) {
                stack(.recordings) { HomeView() }
                    .accessibilityIdentifier(AX.Tabs.recordings)
            }
            Tab("People", systemImage: "person.2", value: Slot.people) {
                stack(.people) { PeopleView() }
                    .accessibilityIdentifier(AX.Tabs.people)
            }
            Tab("Start recording", systemImage: "record.circle", value: Slot.record) {
                Color.clear
                    .accessibilityIdentifier(AX.Home.recordKey)
            }
            Tab("Search", systemImage: "magnifyingglass", value: Slot.search) {
                stack(.search) { SearchTabView() }
                    .accessibilityIdentifier(AX.Tabs.search)
            }
            Tab("Settings", systemImage: "gearshape", value: Slot.settings) {
                stack(.settings) { SettingsRootView() }
                    .accessibilityIdentifier(AX.Tabs.settings)
            }
        }
        .onChange(of: selection) { old, new in
            if new == .record {
                selection = old
                record()
            } else {
                router.path = []
            }
        }
        .sheet(isPresented: $isShowingMicDenied) { MicDeniedSheet(onImportInstead: {}) }
        .alert("Can't record", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    /// A tab's navigation stack: it follows `Router.path` while its tab is selected (the shared views push there).
    @ViewBuilder private func stack<Root: View>(_ slot: Slot, @ViewBuilder root: () -> Root) -> some View {
        let content = root().navigationDestination(for: Route.self) { route in PhoneRouteDestination(route: route) }
        if selection == slot {
            NavigationStack(path: Binding(get: { router.path }, set: { router.path = $0 })) { content }
        } else {
            NavigationStack { content }
        }
    }

    /// The record key: what the Library's key does (start, or show the running recording).
    private func record() {
        if env.recorder.isActive { router.presentRecording(); return }
        guard !isStarting else { return }
        isStarting = true
        env.player.stop()
        Task {
            defer { isStarting = false }
            do {
                try await env.recorder.start()
                router.presentRecording()
            } catch EngineError.microphoneDenied {
                isShowingMicDenied = true
            } catch {
                failure = LibraryErrors.message(for: error)
            }
        }
    }
}

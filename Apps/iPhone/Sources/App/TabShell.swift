import Combine
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UIKit

/// The iPhone's root (redesign of 2026-12-16; board Main; `home-timeline.md` "iPhone shell"): a floating glass tab bar
/// with Home (its id stays `AX.Tabs.recordings`; the label was "Recordings" until 2026-12-17, which ran off the
/// screen), People, the record key in the middle, Search and Settings. The only root since the swap
/// (2026-12-16, tranche 3.1), which removed the Library.
///
/// Each tab keeps its own navigation stack and path (`TabPaths`): the selected tab's stack follows `Router.path` (the
/// shared views push there), the others keep the path they had. Choosing the tab on screen again pops it to its root.
///
/// The stacks live in a system `TabView` whose own bar is hidden (F2, 2026-12-17; `redesign-gate-f1.md` "F2"): a tab's
/// screen is made the first time it is chosen and then kept, so a switch only shows it (its scroll position, Search's
/// chips and words, a person's page pushed in People all stay), and going back to Home no longer builds the whole
/// timeline again. `TabView` takes the tabs not shown out of the window, so they are neither drawn nor in the
/// accessibility tree (G3, 2026-12-16: tabs kept in a `ZStack`, at opacity 0 with `accessibilityHidden`, stayed visible
/// to VoiceOver and XCUITest, because `accessibilityHidden` does not reach the views UIKit hosts inside a
/// `NavigationStack`, so every id on two tabs matched twice). Before F2 each switch made the chosen tab from nothing
/// (since 4823c15), and before that `hidden()` in one branch of an `if` made the tab left again as a hidden copy too.
/// A tab asked for from elsewhere (`Router.tabRequest`: a launch route, an accepted share, a transcript's tag chip) is
/// selected with the path it names.
///
/// The bar is drawn here, not by `TabView`, because the record key (the existing `RecordKey`, 84 pt) sits in its
/// middle, over the capsule. It hides on a pushed transcript (board T-iPhone-Transcript has none) and while the
/// keyboard is up. The key starts a recording from any tab (as the Library's key: haptics, the microphone sheet, the
/// "Can't record" alert); while a recording runs it shows the live red key and brings the recording screen back.
struct TabShell: View {
    typealias Slot = HomeTab

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Slot = .recordings
    @State private var paths = TabPaths<Slot, Route>()
    @State private var isStarting = false
    @State private var isShowingMicDenied = false
    @State private var importAfterMicSheet = false
    @State private var failure: String?
    @State private var startCount = 0
    @State private var refusedCount = 0
    /// The keyboard is up: the bar steps aside, so a field at the bottom of a tab (Search) sits on the keyboard.
    @State private var keyboardShown = false

    var body: some View {
        // Every tab's stack, each made the first time its tab is chosen and kept after (F2, 2026-12-17). The system
        // bar is hidden in each stack (`stack(_:)`); the bar below is the only one.
        TabView(selection: tabSelection) {
            ForEach(Slot.allCases, id: \.self) { slot in
                stack(slot).tag(slot)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsBar { bar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(reduceMotion ? nil : .snappy, value: showsBar)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
        // A tab asked for from outside the bar: select it, then show the path it names.
        .onChange(of: router.tabRequest, initial: true) { _, request in
            guard let request else { return }
            router.tabRequest = nil
            if request.tab != selection { select(request.tab) }
            router.path = request.path
        }
        .sensoryFeedback(.start, trigger: startCount)
        .sensoryFeedback(.error, trigger: refusedCount)
        .sheet(isPresented: $isShowingMicDenied, onDismiss: {
            // "Import instead": home opens the file picker.
            guard importAfterMicSheet else { return }
            importAfterMicSheet = false
            select(.recordings)
            HomeImport.shared.requestPicker()
        }) {
            MicDeniedSheet { importAfterMicSheet = true }
        }
        .alert("Can't record", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Tabs.shell)
    }

    // MARK: Stacks

    /// A tab's stack: while selected it follows `Router.path`; otherwise it keeps the path stored for it.
    private func stack(_ slot: Slot) -> some View {
        let path = Binding<[Route]>(
            get: { slot == selection ? router.path : paths.path(for: slot) },
            set: { if slot == selection { router.path = $0 } })
        return NavigationStack(path: path) {
            // The bar's room at the bottom of every screen of the tab: its `safeAreaInset` below does not reach the
            // content of a `NavigationStack`, so the last rows of a list stayed behind the bar and the record key
            // (G3, 2026-12-16). Search's field sits above it the same way.
            root(slot)
                .safeAreaPadding(.bottom, clearance(slot))
                .hidesSystemTabBar()
                .navigationDestination(for: Route.self) { route in
                    PhoneRouteDestination(route: route)
                        .safeAreaPadding(.bottom, clearance(slot))
                        .hidesSystemTabBar()
                }
        }
        // On the stack too, so a screen a view pushes by itself (`navigationDestination(isPresented:)` or `item:`, as
        // Spaces' pages do) leaves the system bar hidden as well.
        .hidesSystemTabBar()
    }

    @ViewBuilder private func root(_ slot: Slot) -> some View {
        switch slot {
        case .recordings: HomeView()
        case .people: PeopleView()
        case .search: SearchTabView()
        case .settings: SettingsRootView()
        }
    }

    /// The `TabView`'s selection. Only the bar below changes it (the system bar is hidden); a change from anywhere else
    /// goes through `select(_:)` all the same, so the paths stay right.
    private var tabSelection: Binding<Slot> {
        Binding(get: { selection }, set: { slot in if slot != selection { select(slot) } })
    }

    private func select(_ slot: Slot) {
        router.path = paths.select(slot, from: selection, current: router.path)
        selection = slot
    }

    /// No bar over a pushed transcript (its own bar and player sit at the bottom), nor while the keyboard is up.
    private var showsBar: Bool {
        if keyboardShown { return false }
        return switch router.path.last {
        case .transcript?, .sharedRecording?: false
        default: true
        }
    }

    // MARK: The bar

    private var bar: some View {
        ZStack {
            HStack(spacing: 0) {
                tab(.recordings)
                tab(.people)
                Color.clear
                    .frame(width: RecordKeyGeometry.hero.hit)
                    .accessibilityHidden(true)
                tab(.search)
                tab(.settings)
            }
            .frame(height: Self.barHeight)
            .glassEffect(.regular, in: .capsule)
            recordKey
        }
        .padding(.horizontal, DS.Space.screenInset)
        .padding(.bottom, 4)
        .background(alignment: .bottom) {
            // The list fades out under the bar (board Main: 150 pt).
            LinearGradient(colors: [DS.Colour.ground.opacity(0), DS.Colour.ground], startPoint: .top,
                           endPoint: .bottom)
                .frame(height: Self.fadeHeight)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Tabs.bar)
    }

    private func tab(_ slot: Slot) -> some View {
        let isOn = slot == selection
        return Button { select(slot) } label: {
            // Board Main: the chosen tab sits in a pale accent capsule (64 × 52), icon and label in accent text.
            VStack(spacing: 2) {
                Image(systemName: Self.symbol(slot))
                    .font(.system(size: 20, weight: isOn ? .semibold : .regular))
                    .frame(height: 24)
                Text(Self.title(slot))
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn ? DS.Colour.accentText : DS.Colour.secondary)
            .frame(maxWidth: Self.selectedWidth, minHeight: Self.selectedHeight)
            .background {
                if isOn { Capsule(style: .continuous).fill(DS.Colour.accentFill) }
            }
            .frame(maxWidth: .infinity, minHeight: Self.barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.title(slot))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(Self.id(slot))
    }

    /// Start recording; while one runs, the live key that brings its screen back.
    private var recordKey: some View {
        let mode: RecordKey.Mode
        let label: String
        switch env.recorder.state {
        case .idle:
            mode = isStarting ? .starting : .idle
            label = isStarting ? "Starting recording" : "Start recording"
        case .starting:
            mode = .starting
            label = "Starting recording"
        case .recording:
            mode = .recording
            label = "Show recording"
        case .paused:
            mode = .paused
            label = "Show recording"
        case .stopping:
            mode = .stopping
            label = "Show recording"
        }
        return RecordKey(mode: mode, size: .hero, levels: env.recorder.isActive ? (env.recorder as any RecordKeyLevelSource) : nil,
                         label: label) { record() }
            .accessibilityIdentifier(AX.Home.recordKey)
    }

    /// What the Library's key does: start a recording, or show the running one.
    private func record() {
        if env.recorder.isActive { router.presentRecording(); return }
        guard !isStarting else { return }
        isStarting = true
        env.player.stop()
        Task {
            defer { isStarting = false }
            do {
                try await env.recorder.start()
                startCount += 1
                router.presentRecording()
            } catch EngineError.microphoneDenied {
                refusedCount += 1
                isShowingMicDenied = true
            } catch {
                refusedCount += 1
                failure = LibraryErrors.message(for: error)
            }
        }
    }

    // MARK: Constants

    private static let barHeight: CGFloat = 64
    private static let selectedWidth: CGFloat = 64
    private static let selectedHeight: CGFloat = 52
    private static let fadeHeight: CGFloat = 150
    /// How far the bar reaches above the bottom safe area: the 84 pt key over the 64 pt capsule, plus the 4 pt under it.
    private static let barClearance: CGFloat = 88
    /// The room the bar takes over the bottom safe area of the selected tab's screens; none while the bar is hidden
    /// (a transcript, the keyboard). A tab not shown keeps the full room, so it does not lay out again each time the
    /// shown tab pushes a transcript or the keyboard comes up; it is worked out again when its tab is chosen.
    private func clearance(_ slot: Slot) -> CGFloat {
        slot != selection || showsBar ? Self.barClearance : 0
    }

    private static func title(_ slot: Slot) -> String {
        switch slot {
        case .recordings: "Home"
        case .people: "People"
        case .search: "Search"
        case .settings: "Settings"
        }
    }

    private static func symbol(_ slot: Slot) -> String {
        switch slot {
        case .recordings: "waveform"
        case .people: "person.2"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        }
    }

    private static func id(_ slot: Slot) -> String {
        switch slot {
        case .recordings: AX.Tabs.recordings
        case .people: AX.Tabs.people
        case .search: AX.Tabs.search
        case .settings: AX.Tabs.settings
        }
    }
}

private extension View {
    /// Hides the system tab bar of the `TabView` this screen is in: `TabShell` draws its own bar with the record key.
    func hidesSystemTabBar() -> some View {
        toolbarVisibility(.hidden, for: .tabBar)
    }
}

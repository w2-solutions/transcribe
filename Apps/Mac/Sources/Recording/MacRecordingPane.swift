import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The running recording in the main window's detail pane (glass build of 2026-12-19, `recording-in-place.md`; boards
/// M-Recording, M-Recording-Chat, M-Recording-Silent): the dark `RecordingView(placement: .pane)` on its own rounded
/// surface and, while `MacHomeState.liveChatOpen`, the chat over the live text beside it on a glass inspector.
/// `MacHomeDetail` shows it while a recording runs, the selection is the live recording and the placement is the pane.
///
/// - Pop Out moves the recording to the small Recording window (`MacRecordingStarter.popOut()`).
/// - Chat (the button, and ⌘J through the menu) toggles `liveChatOpen`. The chat is a `LiveChatSession`: the first
///   ready model on this Mac as a transcript's chat uses, over the live text only, never saved, and it never touches
///   the recorder. It ends when the pane goes (Stop, Discard, Pop Out, another recording chosen).
/// - Stop lands on the recording's processing transcript (`MacSelection.showLibraryRecording`).
///
/// It sets no accessibility container of its own: the dark view is `recording.screen` and the chat `chat.panel`, and a
/// container round a single container would swallow its id.
struct MacRecordingPane: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(MacSettingsNavigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    @State private var home = MacHomeState.shared
    /// Made when the pane appears; follows the live text from then on, so the chat's times are close when it opens.
    @State private var session: LiveChatSession?
    /// Goes up each time the person opens the chat: its field then takes the focus.
    @State private var chatFocusRequest = 0

    /// The gap between the dark surface and the chat.
    private static let gap: CGFloat = 8
    /// Under this width the chat lies over the dark surface's trailing side, so the live text keeps its measure.
    private static let sideBySideMin: CGFloat = MacHomeLayout.paneMin + MacHomeLayout.inspectorWidth + gap

    init() {}

    var body: some View {
        GeometryReader { proxy in
            layout(width: proxy.size.width)
        }
        // Under the top bar, which floats over the top of the content; the same gaps as the other panes.
        .padding(.top, GlassMetrics.topBarHeight)
        .padding([.bottom, .trailing], GlassMetrics.sidebarInset)
        .background {
            if let session {
                LiveTextFollower(session: session)
            }
        }
        .onAppear {
            if session == nil { session = LiveChatSession(env: env) }
            if showsChat { openChat() }
        }
        .onChange(of: home.liveChatOpen) { _, open in
            if open, offersChat { openChat() }
        }
        // The pane goes with the recording, a Pop Out or another choice in the list: the chat ends, nothing is kept.
        .onDisappear {
            session?.end()
            session = nil
        }
    }

    @ViewBuilder private func layout(width: CGFloat) -> some View {
        if showsChat, let session, width >= Self.sideBySideMin {
            HStack(spacing: Self.gap) {
                recording
                chatColumn(session)
                    .frame(width: MacHomeLayout.inspectorWidth)
            }
        } else if showsChat, let session {
            ZStack(alignment: .trailing) {
                recording
                chatColumn(session)
                    .frame(width: Swift.max(200, Swift.min(MacHomeLayout.inspectorWidth, width - 48)))
                    .padding([.top, .bottom, .trailing], 6)
            }
        } else {
            recording
        }
    }

    /// The dark recording view, clipped to the pane's rounded surface.
    private var recording: some View {
        RecordingView(placement: .pane,
                      onPopOut: { starter.popOut() },
                      onChat: offersChat ? { toggleChat() } : nil,
                      chatIsOpen: showsChat)
            .environment(\.recordingFinished, { id in finished(id) })
            .clipShape(RoundedRectangle(cornerRadius: MacRecordingPaneMetrics.radius, style: .continuous))
            // The other panes' hairline (`paneSurface`): in dark mode the ink surface is close to the window's own
            // ground, and without it the pane has no edge.
            .overlay {
                RoundedRectangle(cornerRadius: MacRecordingPaneMetrics.radius, style: .continuous)
                    .strokeBorder(DS.Colour.divider, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private func chatColumn(_ session: LiveChatSession) -> some View {
        LiveChatColumn(session: session, focusRequest: chatFocusRequest,
                       onClose: { home.liveChatOpen = false },
                       onOpenSettings: {
                           navigator.show(MacSettingsPane.models)
                           openSettings()
                       })
    }

    /// Chat is offered where the app has language models at all, as a transcript's chat is. With none ready the panel
    /// opens and says what a transcript's chat says.
    private var offersChat: Bool { env.providers != nil || env.ranking != nil }

    private var showsChat: Bool { home.liveChatOpen && offersChat }

    private func toggleChat() {
        home.liveChatOpen.toggle()
    }

    private func openChat() {
        if session == nil { session = LiveChatSession(env: env) }
        session?.open()
        chatFocusRequest += 1
    }

    /// Stop from the pane: the recording's transcript (processing) takes the pane's place. Nothing saved: the pane
    /// just goes.
    private func finished(_ id: UUID?) {
        home.liveChatOpen = false
        session?.end()
        if let id {
            selection.showLibraryRecording(id)
        } else {
            selection.showsLiveRecording = false
        }
    }
}

enum MacRecordingPaneMetrics {
    /// The dark surface's corner radius (the other panes' 18).
    static let radius: CGFloat = 18
}

/// Notes the live text for the chat as it grows. A view of its own, so only it is rebuilt with every word (the
/// recording view's menus must not be rebuilt under the pointer).
private struct LiveTextFollower: View {
    let session: LiveChatSession
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: env.recorder.liveText.confirmed, initial: true) { _, _ in
                session.follow()
            }
    }
}

/// The chat over the live text, on the inspector's glass (board M-Recording-Chat). A view of its own, so the "Live ·
/// up to" line moving with the recording redraws only this column.
private struct LiveChatColumn: View {
    let session: LiveChatSession
    let focusRequest: Int
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        GlassInspector {
            if let chat = session.chat {
                ChatPanel(chat: chat,
                          onOpenSettings: onOpenSettings,
                          onNewChat: { session.newChat() },
                          onClose: onClose,
                          focusRequest: focusRequest,
                          showsHeader: true,
                          live: LiveChatPanelInfo(coveredUpTo: DisplayFormat.duration(session.coveredUpTo),
                                                  beforeSend: { session.refreshBeforeSend() }))
            }
        }
        .onAppear { session.open() }
        // An empty chat picks its model again when a model becomes ready or goes, as a transcript's chat does.
        .onChange(of: env.providers?.availabilityRevision) { _, _ in session.repickIfEmpty() }
        // A chat opened before the first words has nothing to read and shows no field: once words arrive, a new
        // chat over them takes its place (it held no messages).
        .onChange(of: session.coveredUpTo) { _, _ in
            if let chat = session.chat, case .noText = chat.availability { session.newChat() }
        }
    }
}

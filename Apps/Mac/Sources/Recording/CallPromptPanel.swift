import AppKit
import os
import SwiftUI
import TranscribeDesign
import TranscribeKit

/// What the call prompt shows for one call.
struct CallPromptContent: Equatable {
    enum Kind: Equatable {
        /// A call started: record it?
        case record(CallPromptRules.Prompt)
        /// A call the recording covered ended: stop recording?
        case stop(CallPromptRules.StopPrompt)
    }

    let kind: Kind
    /// `CallPromptRules.promptCall`, or the ended call's number: a new number is a new call, even from the same process.
    let call: Int
    /// "Microsoft Teams is in a call" (`CallPromptCopy.title`), or "The Microsoft Teams call ended" (`endedTitle`).
    let title: String
    /// What Record captures (`CallPromptCopy.body`), or `endedBody`.
    let body: String

    var asksToStop: Bool {
        if case .stop = kind { return true }
        return false
    }
}

/// The call prompt's window: a borderless panel at the top right of the screen that shows without activating
/// Transcribe or becoming key, so the call app keeps its focus. It becomes key only when the user clicks into the
/// recording name field (`becomesKeyOnlyIfNeeded`), and even then Transcribe stays in the background
/// (`.nonactivatingPanel`, set at init as `HUDPanel` explains). Left out of screen sharing (`sharingType = .none`):
/// the prompt is for the person at this Mac, not for the people on the call.
final class CallPromptPanel: NSPanel {
    /// - Parameter capturable: DEBUG screenshots only (`TRANSCRIBE_CALL_PROMPT`'s `offscreen`): `screencapture -l` may
    ///   take the panel.
    init(capturable: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: CallPromptPresenter.width, height: 160),
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        sharingType = capturable ? .readOnly : .none
        animationBehavior = .utilityWindow
    }

    /// Only for typing a recording name; the buttons work without it.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click on a button straight away: the panel is not key, and a click must not need a second one.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shows and hides the call prompt. It only ever orders the panel in front (`orderFrontRegardless`) and never activates
/// the app.
@MainActor final class CallPromptPresenter {
    /// The prompt's width, as on the boards (R-Mac-CallPrompt, R-Mac-CallEnded; 400 until the redesign of 2026-12-16).
    static let width: CGFloat = 300
    /// Its distance from the top and right edges of the screen's visible area.
    static let edgeInset: CGFloat = 12
    /// How much of an off-screen prompt stays on the main screen: `screencapture -l` cannot take a window wholly off it.
    static let offScreenSliver: CGFloat = 20

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")

    var onNotNow: ((CallPromptRules.Prompt) -> Void)?
    var onRecord: ((CallPromptRules.Prompt, String) -> Void)?
    var onKeepRecording: ((CallPromptRules.StopPrompt) -> Void)?
    var onStop: ((CallPromptRules.StopPrompt) -> Void)?
    /// ⋯ → Don't Ask About Calls: the setting goes off (`MacCallPrompt`), which takes the prompt away.
    var onDontAsk: (() -> Void)?
    /// ⋯ → Call Settings…: Settings → Calls.
    var onCallSettings: (() -> Void)?

    private let offScreen: Bool
    private var panel: CallPromptPanel?
    private var host: FirstClickHostingView<CallPromptView>?
    private var shown: CallPromptContent?

    init(offScreen: Bool) {
        self.offScreen = offScreen
    }

    /// Shows `content`, or keeps showing it. Returns whether a different call is now asked about.
    @discardableResult
    func show(_ content: CallPromptContent) -> Bool {
        guard content != shown else { return false }
        let isNewCall = content.call != shown?.call || content.asksToStop != shown?.asksToStop
        shown = content
        let view = CallPromptView(content: content,
                                  onDismiss: { [weak self] in
                                      switch content.kind {
                                      case .record(let prompt): self?.onNotNow?(prompt)
                                      case .stop(let stop): self?.onKeepRecording?(stop)
                                      }
                                  },
                                  onConfirm: { [weak self] name in
                                      switch content.kind {
                                      case .record(let prompt): self?.onRecord?(prompt, name)
                                      case .stop(let stop): self?.onStop?(stop)
                                      }
                                  },
                                  onDontAsk: { [weak self] in self?.onDontAsk?() },
                                  onCallSettings: { [weak self] in self?.onCallSettings?() })
        let panel = self.panel ?? makePanel(view)
        host?.rootView = view
        // Measured apart from the panel's hosting view: with `sizingOptions` empty its `fittingSize` is zero, and a
        // prompt placed as if it had no width lies past the screen's right edge but for `edgeInset`.
        let size = NSHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: Self.width, height: .greatestFiniteMagnitude))
        place(panel, size: size)
        panel.orderFrontRegardless()
        Self.log.notice("Call prompt: shown at \(NSStringFromRect(panel.frame), privacy: .public)")
        return isNewCall
    }

    func hide() {
        shown = nil
        panel?.orderOut(nil)
    }

    private func makePanel(_ view: CallPromptView) -> CallPromptPanel {
        let panel = CallPromptPanel(capturable: offScreen)
        let host = FirstClickHostingView(rootView: view)
        // The panel's frame follows the content (`place`); the hosting view must not size the window.
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        self.panel = panel
        self.host = host
        return panel
    }

    /// At the top right of the screen with the pointer (`NSScreen.main` follows the key window, which is the call app's).
    private func place(_ panel: CallPromptPanel, size: CGSize) {
        if offScreen, let main = NSScreen.screens.first {
            let origin = CGPoint(x: main.frame.maxX - Self.offScreenSliver, y: main.frame.midY)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            return
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let origin = CGPoint(x: visible.maxX - size.width - Self.edgeInset, y: visible.maxY - size.height - Self.edgeInset)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

/// The prompt (boards R-Mac-CallPrompt and R-Mac-CallEnded, drawn from the approved mock-up's call with no calendar):
/// a phone in an icon tile beside "<App> is in a call" with a ⋯ menu at its right (glass build of 2026-12-19, board
/// M-CallPrompt: "Don't Ask About Calls", which turns "Ask to record calls" off, and "Call Settings…"), the optional
/// recording name across the panel, what Record captures with the reminder to tell everyone, then Not Now and Record
/// (record red: it starts a recording). Return in the name
/// field records; Esc is Not Now once the panel has the keyboard. When a recorded call ends it asks instead whether to
/// stop: the title with "Transcribe is still recording." under it, then Keep Recording (also Esc) and Stop Recording
/// (ink), with no name field. Mac sizes, fixed (the Mac has no Dynamic Type): 300 wide, 14 pt padding, radius 16, a
/// 32 pt tile, the title 14 semibold, the field 28 high in 13 pt, the line 12 pt, buttons and ⋯ 28 high. The tile, the
/// words beside it and ⋯ share one centre line.
struct CallPromptView: View {
    let content: CallPromptContent
    /// Not Now, or Keep Recording.
    let onDismiss: () -> Void
    /// Record with the typed name, or Stop Recording.
    let onConfirm: (String) -> Void
    /// ⋯ → Don't Ask About Calls.
    var onDontAsk: () -> Void = {}
    /// ⋯ → Call Settings….
    var onCallSettings: () -> Void = {}
    @State private var name = ""

    static let more = "More"
    static let dontAsk = "Don’t Ask About Calls"
    static let callSettings = "Call Settings…"

    static let padding: CGFloat = 14
    static let cornerRadius: CGFloat = 16
    static let tileSide: CGFloat = 32
    static let controlHeight: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                // The same phone on both boards; "ended" is in the words.
                Image(systemName: "phone")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colour.ink)
                    .frame(width: Self.tileSide, height: Self.tileSide)
                    .background(DS.Colour.neutralFill, in: RoundedRectangle(cornerRadius: DS.Radius.iconTile, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title)
                        .font(DS.Typo.listTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.CallPrompt.title)
                    if content.asksToStop {
                        bodyText
                    }
                }
                Spacer(minLength: 0)
                if !content.asksToStop {
                    moreMenu
                }
            }
            if !content.asksToStop {
                TextField(CallPromptCopy.namePlaceholder, text: $name)
                    .textFieldStyle(.plain)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
                    .padding(.horizontal, 9)
                    .frame(height: Self.controlHeight)
                    .background(DS.Colour.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(DS.Colour.ink.opacity(0.14), lineWidth: 1))
                    .onSubmit { onConfirm(name) }
                    .accessibilityLabel(CallPromptCopy.namePlaceholder)
                    .accessibilityIdentifier(AX.CallPrompt.name)
                bodyText
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if content.asksToStop {
                    Button(CallPromptCopy.keepRecording, action: onDismiss)
                        .buttonStyle(CallPromptButtonStyle(role: .secondary))
                        .accessibilityIdentifier(AX.CallPrompt.keepRecording)
                    Button(CallPromptCopy.stopRecording) { onConfirm(name) }
                        .buttonStyle(CallPromptButtonStyle(role: .stop))
                        .accessibilityIdentifier(AX.CallPrompt.stopRecording)
                } else {
                    Button(CallPromptCopy.notNow, action: onDismiss)
                        .buttonStyle(CallPromptButtonStyle(role: .secondary))
                        .accessibilityIdentifier(AX.CallPrompt.notNow)
                    Button(CallPromptCopy.record) { onConfirm(name) }
                        .buttonStyle(CallPromptButtonStyle(role: .record))
                        .accessibilityIdentifier(AX.CallPrompt.record)
                }
            }
        }
        .padding(Self.padding)
        .frame(width: CallPromptPresenter.width)
        .glassPanel(radius: Self.cornerRadius)
        .tint(DS.Colour.accent)
        // The prompt shows while another app is in front: draw its controls as active, since greyed controls would
        // read as disabled.
        .environment(\.controlActiveState, .key)
        .onExitCommand(perform: onDismiss)
        // A new call starts with an empty name; the same call keeps what was typed when its line changes.
        .onChange(of: content.call) { name = "" }
        .onChange(of: content.asksToStop) { name = "" }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.CallPrompt.panel)
    }

    /// ⋯ on the question about a new call: the one switch that covers both prompts, and where it lives in Settings.
    private var moreMenu: some View {
        Menu {
            Button(Self.dontAsk, action: onDontAsk)
                .accessibilityIdentifier(AX.MacMenus.callPromptDontAsk)
            Button(Self.callSettings, action: onCallSettings)
                .accessibilityIdentifier(AX.MacMenus.callPromptSettings)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: Self.controlHeight, height: Self.controlHeight)
                .background(DS.Colour.neutralFill, in: Circle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(DS.Colour.ink)
        .accessibilityLabel(Self.more)
        .accessibilityIdentifier(AX.MacMenus.callPromptMore)
    }

    /// What Record captures, or "Transcribe is still recording.".
    private var bodyText: some View {
        Text(content.body)
            .font(DS.Typo.listMeta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(AX.CallPrompt.body)
    }
}

/// The prompt's buttons as the boards draw them (M-CallPrompt, M-CallEnded): capsules 28 high, 12 pt in, as the app's
/// other pills are. Not Now and Keep Recording on a grey fill; Record in record red (it starts a recording) after the
/// board's dot; Stop Recording in ink after the board's square.
private struct CallPromptButtonStyle: ButtonStyle {
    enum Role { case secondary, record, stop }
    let role: Role

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            mark
            configuration.label
        }
        .font(.system(size: 13, weight: role == .secondary ? .medium : .semibold))
        .foregroundStyle(foreground)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: CallPromptView.controlHeight)
        .background(fill, in: Capsule(style: .continuous))
        .opacity(configuration.isPressed ? 0.75 : (isEnabled ? 1 : 0.5))
        .contentShape(Capsule(style: .continuous))
    }

    /// The record dot and the stop square the boards draw before the words; drawings only.
    @ViewBuilder private var mark: some View {
        switch role {
        case .secondary:
            EmptyView()
        case .record:
            Circle()
                .fill(foreground)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
        case .stop:
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(foreground)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
        }
    }

    private var fill: Color {
        switch role {
        case .secondary: DS.Colour.neutralFill
        case .record: DS.Colour.record
        case .stop: DS.Colour.ink
        }
    }

    private var foreground: Color {
        switch role {
        case .secondary: DS.Colour.ink
        case .record: .white
        case .stop: DS.Colour.onInk
        }
    }
}

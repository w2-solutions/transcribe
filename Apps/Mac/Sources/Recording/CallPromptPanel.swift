import AppKit
import os
import SwiftUI
import TranscribeDesign
import TranscribeKit

/// What the call prompt shows for one call.
struct CallPromptContent: Equatable {
    let prompt: CallPromptRules.Prompt
    /// `CallPromptRules.promptCall`: a new number is a new call, even from the same process.
    let call: Int
    /// "Microsoft Teams is in a call" (`CallPromptCopy.title`).
    let title: String
    /// What Record captures (`CallPromptCopy.body`).
    let body: String
}

/// The call prompt's window: a borderless panel at the top right of the screen that shows without activating
/// Transcribe or becoming key, so the call app keeps its focus. It becomes key only when the user clicks into the
/// meeting name field (`becomesKeyOnlyIfNeeded`), and even then Transcribe stays in the background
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

    /// Only for typing a meeting name; the buttons work without it.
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
    /// The prompt's width, as in the mock-up.
    static let width: CGFloat = 400
    /// Its distance from the top and right edges of the screen's visible area.
    static let edgeInset: CGFloat = 12
    /// How much of an off-screen prompt stays on the main screen: `screencapture -l` cannot take a window wholly off it.
    static let offScreenSliver: CGFloat = 20

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")

    var onNotNow: ((CallPromptRules.Prompt) -> Void)?
    var onRecord: ((CallPromptRules.Prompt, String) -> Void)?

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
        let isNewCall = content.call != shown?.call
        shown = content
        let view = CallPromptView(content: content,
                                  onNotNow: { [weak self] in self?.onNotNow?(content.prompt) },
                                  onRecord: { [weak self] name in self?.onRecord?(content.prompt, name) })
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

/// The prompt (the approved mock-up's call with no calendar): the app in a call, an optional meeting name, what Record
/// captures with the reminder to tell everyone, then Not Now and Record. Return in the name field records; Esc is Not
/// Now once the panel has the keyboard.
struct CallPromptView: View {
    let content: CallPromptContent
    let onNotNow: () -> Void
    let onRecord: (String) -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .frame(width: 24, height: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(content.title)
                        .font(DS.Typo.headline)
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                        .accessibilityIdentifier(AX.CallPrompt.title)
                    TextField(CallPromptCopy.namePlaceholder, text: $name)
                        .textFieldStyle(.roundedBorder)
                        .font(DS.Typo.subheadline)
                        .padding(.top, 6)
                        .onSubmit { onRecord(name) }
                        .accessibilityIdentifier(AX.CallPrompt.name)
                }
                Spacer(minLength: 0)
            }
            Text(content.body)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 36)
                .padding(.top, 10)
                .accessibilityIdentifier(AX.CallPrompt.body)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(CallPromptCopy.notNow, action: onNotNow)
                    .accessibilityIdentifier(AX.CallPrompt.notNow)
                Button(CallPromptCopy.record) { onRecord(name) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AX.CallPrompt.record)
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: CallPromptPresenter.width)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .tint(DS.Colour.accent)
        // The prompt shows while another app is in front: draw its controls as active, since greyed buttons would read
        // as disabled.
        .environment(\.controlActiveState, .key)
        .onExitCommand(perform: onNotNow)
        // A new call starts with an empty name; the same call keeps what was typed when its line changes.
        .onChange(of: content.call) { name = "" }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.CallPrompt.panel)
    }
}

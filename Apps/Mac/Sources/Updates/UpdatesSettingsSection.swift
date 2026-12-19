import AppKit
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → About's updates (Mac only, §2; board S-Mac-About): the app's icon with "Transcribe" and "Version 0.8.0
/// (412)" beside it and Check for Updates… at the right ("Update Available… 0.8.1", in accent, while an update waits;
/// either way Sparkle's window), then "Check for updates automatically" (Sparkle's own setting, which it asks about
/// once, on the second launch) as the same card's second row, and what an update check sends, with "More". With
/// updates off (Debug, test runs, an unconfigured build) the controls are disabled and the note says why. The tabbed
/// Settings' Updates tab went at the swap (2026-12-16); this is only drawn in the sidebar window's About pane.
struct UpdatesSettingsSection: View {
    @Environment(AppUpdater.self) private var updater

    /// The About pane's footnote while updates are on, split at "More" (board S-Mac-About); together the two parts say
    /// what `UpdateCopy.note(for: .on)` says.
    static let paneNoteLead = "Transcribe asks w2solutions.ai whether a newer version exists: once a day if automatic checks are on, and whenever you choose Check for Updates. It sends no recordings, transcripts or names."
    static let paneNoteMore = "It sends only which version you have and what any web request carries, such as your Mac’s internet address and language. Updates are large because the speech models are inside. One installs only when you choose, and only if it comes from W2 Solutions."

    /// The board's app icon beside the name.
    static let iconSize: CGFloat = 58

    var body: some View {
        let pending = updater.pendingVersion
        let title = UpdateCopy.checkTitle(pendingVersion: pending)
        let enabled = updater.controlsEnabled
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            // Board S-Mac-About: the app's row and the switch are one card (the row 84 high round the 58 pt icon).
            ListCard {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: Self.iconSize, height: Self.iconSize)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Transcribe").font(.system(size: 17, weight: .bold)).foregroundStyle(DS.Colour.ink)
                        Text("Version \(AboutSettingsSection.versionText)")
                            .font(.system(size: 13)).foregroundStyle(DS.Colour.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(AX.MacSettings.aboutApp)
                    Spacer(minLength: 8)
                    Button { updater.checkForUpdates() } label: {
                        if let pending {
                            Text("\(title) \(pending)")
                        } else {
                            Text(title)
                        }
                    }
                    .buttonStyle(UpdatePillStyle(isProminent: pending != nil))
                    .fixedSize()
                    .disabled(!enabled)
                    .opacity(enabled ? 1 : 0.5)
                    .accessibilityLabel(title)
                    .accessibilityValue(pending ?? "")
                    .accessibilityIdentifier(AX.Updates.checkNow)
                }
                .padding(.vertical, 13)
                SettingsListToggle(title: "Check for updates automatically",
                                   isOn: Binding(get: { updater.automaticallyChecks },
                                                 set: { updater.setAutomaticallyChecks($0) }),
                                   isEnabled: updater.availability == .on)
                    .accessibilityIdentifier(AX.Updates.automatic)
            }
            if updater.availability == .on {
                MoreText(Self.paneNoteLead, more: Self.paneNoteMore, id: AX.Updates.note)
            } else {
                ListFootnote(UpdateCopy.note(for: updater.availability), id: AX.Updates.note)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Updates.section)
    }
}

/// The update button as a Mac pill, a capsule 28 high as `SettingsPillButtonStyle`: grey with ink text ("Check for
/// Updates…"), or white text on accent while an update waits ("Update Available… 0.8.1", the pane's one primary
/// action).
private struct UpdatePillStyle: ButtonStyle {
    let isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isProminent ? DS.Colour.onAccent : DS.Colour.ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule(style: .continuous)
                .fill(isProminent ? DS.Colour.accent : DS.Colour.neutralFill))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

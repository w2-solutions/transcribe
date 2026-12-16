import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Updates (Mac only, §2): "Check for updates automatically" (Sparkle's own setting, which it asks about
/// once, on the second launch), Check for Updates… (Update Available… and the new version while one waits), the
/// version, and what an update check sends. With updates off
/// (Debug, test runs, an unconfigured build) the controls are disabled and the note says why.
///
/// In the sidebar window's About pane (`inAboutPane`, board S-Mac-About) it is one card: "Transcribe" with "Version
/// 0.8.0 (412)" under it and the check button at its right ("Update Available… 0.8.1" while one waits), then the
/// automatic switch; the note opens with "More". The ids are the same as the tab's.
struct UpdatesSettingsSection: View {
    @Environment(AppUpdater.self) private var updater
    let inAboutPane: Bool

    init(inAboutPane: Bool = false) {
        self.inAboutPane = inAboutPane
    }

    var body: some View {
        if inAboutPane {
            aboutPane
        } else {
            tab
        }
    }

    private var tab: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("Updates")
            SettingsCard {
                ToggleRow(systemImage: "arrow.triangle.2.circlepath", tint: .neutral, title: "Check for updates automatically",
                          isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.setAutomaticallyChecks($0) }),
                          isEnabled: updater.availability == .on)
                    .accessibilityIdentifier(AX.Updates.automatic)
                // "Update Available…" with the version while an update waits (D23); either way Sparkle's window.
                let pending = updater.pendingVersion
                let title = UpdateCopy.checkTitle(pendingVersion: pending)
                Button { updater.checkForUpdates() } label: {
                    ValueRow(systemImage: "arrow.down.circle", tint: pending == nil ? .neutral : .accent, title: title,
                             value: pending)
                }
                .buttonStyle(.plain)
                .disabled(!updater.controlsEnabled)
                .accessibilityLabel(title)
                .accessibilityValue(pending ?? "")
                .accessibilityIdentifier(AX.Updates.checkNow)
                ValueRow(systemImage: "info.circle", tint: .neutral, title: "Version", value: AboutSettingsSection.versionText, accessory: .none)
                    .accessibilityIdentifier(AX.Settings.versionRow)
            }
            Text(UpdateCopy.note(for: updater.availability))
                .font(DS.Typo.meta)
                .lineSpacing(2)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .accessibilityIdentifier(AX.Updates.note)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Updates.section)
    }
}

extension UpdatesSettingsSection {
    /// The About pane's footnote while updates are on, split at "More" (board S-Mac-About); together the two parts say
    /// what `UpdateCopy.note(for: .on)` says.
    static let paneNoteLead = "Transcribe asks w2solutions.ai whether a newer version exists: once a day if automatic checks are on, and whenever you choose Check for Updates. It sends no recordings, transcripts or names."
    static let paneNoteMore = "It sends only which version you have and what any web request carries, such as your Mac's internet address and language. Updates are large because the speech models are inside. One installs only when you choose, and only if it comes from W2 Solutions."

    /// "Transcribe" / "Version 0.8.0 (412)" with the check button, the automatic switch, and the note.
    @ViewBuilder fileprivate var aboutPane: some View {
        let pending = updater.pendingVersion
        let title = UpdateCopy.checkTitle(pendingVersion: pending)
        VStack(alignment: .leading, spacing: 8) {
            ListCard {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Transcribe").font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.Colour.ink)
                        Text("Version \(AboutSettingsSection.versionText)")
                            .font(.system(size: 12)).foregroundStyle(DS.Colour.secondary)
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
                    .controlSize(.small)
                    .disabled(!updater.controlsEnabled)
                    .accessibilityLabel(title)
                    .accessibilityValue(pending ?? "")
                    .accessibilityIdentifier(AX.Updates.checkNow)
                }
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                Toggle(isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.setAutomaticallyChecks($0) })) {
                    Text("Check for updates automatically").font(.system(size: 13)).foregroundStyle(DS.Colour.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .tint(DS.Colour.accent)
                .disabled(updater.availability != .on)
                .frame(minHeight: 40)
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

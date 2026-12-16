import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCP
import TranscribeMCPHost

/// Settings → Claude (Mac only, §2.1): "Let Claude read transcripts" (off by default), its status, the setup rows for
/// Claude Code and Claude Desktop (each hands over a one-time setup ticket, so the Claude app added with it is allowed
/// without a prompt), any Claude app waiting for permission (with its code, Allow and Don't Allow), and the Allowed
/// apps, each with Remove. Read-only access; what Claude reads goes to Anthropic, and the text under the
/// card says so.
///
/// With the redesign of 2026-12-16 (`env.usesNewHome`; `spaces.md` "Let Claude read"): "Let Claude read recordings in
/// no space" under the main switch (`AppSettings.claudeReadsNoSpace`, per Mac), and under the card the spaces Claude
/// can't read ("Claude doesn't read: Personal", `ClaudeSpaceGate.unreadableSpaceNames`), each name opening that
/// space's page in a sheet.
struct ClaudeSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(ClaudeAccess.self) private var claude
    /// Shows a toast on the Settings screen's own overlay (text, SF Symbol).
    let showToast: (String, String) -> Void
    @State private var showDesktopHelp = false
    @State private var removing: AllowedClient?
    @State private var claudeInstalled = ClaudeDesktopInstaller.claudeURL != nil
    /// Every tag and space here; the spaces decide what Claude can't read.
    @Query private var tagModels: [Tag]
    /// The space whose page a name in "Claude doesn't read" opened.
    @State private var openSpace: OpenSpace?

    var body: some View {
        let on = claude.isEnabled
        let problem = HelperLocation.problem
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("Claude")
            SettingsCard {
                ToggleRow(systemImage: "sparkle", tint: .accent, title: "Let Claude read transcripts",
                          isOn: Binding(get: { claude.isEnabled }, set: { on in Task { await claude.setEnabled(on) } }))
                    .accessibilityIdentifier(AX.Claude.master)
                if on, showsSpaces {
                    ToggleRow(systemImage: "tray", tint: .neutral, title: Self.noSpaceTitle,
                              isOn: Binding(get: { env.settings.claudeReadsNoSpace },
                                            set: { env.settings.claudeReadsNoSpace = $0 }))
                        .accessibilityIdentifier(AX.MacSettings.Claude.noSpace)
                }
                if on {
                    ValueRow(systemImage: "dot.radiowaves.left.and.right", tint: .neutral, title: "Status",
                             value: Self.statusValue(claude.status), accessory: .none)
                        .accessibilityIdentifier(AX.Claude.status)
                    ForEach(claude.pendingRequests) { request in
                        requestRow(request)
                    }
                    setupRows(setupDisabled: Self.setupDisabled(problem))
                }
            }
            if on, showsSpaces {
                unreadSpaces
            }
            if on {
                allowedApps
            }
            note(explanation, id: AX.Claude.explanation)
            if on {
                note("Adding Claude with a button above also allows it to read: the setup carries a one-time code that works for 10 minutes. A Claude app set up any other way, or later than that, asks first: Transcribe shows the request, with a code to check against the one Claude shows. Allowed apps are listed above; remove one to stop it reading. No lasting key is stored in Claude's settings, but other apps on this Mac that can read your files could use an allowed app's permission, so turn this off when you stop using it.",
                     id: AX.Claude.allowNote)
                if showDesktopHelp {
                    note("In Claude, open Settings → Developer → Edit Config. Inside the braces after \"mcpServers\", paste the copied text (add a comma if another server is listed there), save, then quit and reopen Claude.",
                         id: AX.Claude.desktopHelp)
                }
                if let text = Self.problemText(claude.status) {
                    note(text, id: AX.Claude.problem, colour: DS.Colour.destructive)
                }
                if let text = Self.locationText(problem) {
                    note(text, id: AX.Claude.moveWarning)
                }
            } else if claude.wasSetUp {
                note("Claude may still list Transcribe, but it can't read anything. To remove it: in Claude Desktop, open Settings → Extensions and uninstall Transcribe; in Claude Code, run claude mcp remove --scope user transcribe",
                     id: AX.Claude.removeHelp)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Claude.section)
        .onAppear { claudeInstalled = ClaudeDesktopInstaller.claudeURL != nil }
        .sheet(item: $openSpace) { space in
            NavigationStack {
                SpaceDetailView(spaceID: space.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { openSpace = nil } }
                    }
            }
            .frame(minWidth: 480, minHeight: 520)
        }
        .confirmationDialog(removing.map { "Remove “\($0.name)”?" } ?? "", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { app in
            Button("Remove", role: .destructive) {
                claude.remove(app)
                showToast("Removed", "checkmark")
            }
            .accessibilityIdentifier(AX.Claude.removeConfirm)
            Button("Cancel", role: .cancel) {}
        } message: { app in
            Text("\(app.name) won't be able to read your transcripts. If it asks again, Transcribe shows a new request.")
        }
    }

    // MARK: Spaces

    /// The redesign's spaces show only with the new home (`redesign-skeleton.md`), so the tabbed window is unchanged.
    private var showsSpaces: Bool { env.usesNewHome }

    static let noSpaceTitle = "Let Claude read recordings in no space"
    static let unreadLead = "Claude doesn't read:"

    /// The spaces Claude can't read, in space order; empty when it reads every space.
    private var unreadableSpaces: [UnreadSpace] {
        let gate = ClaudeSpaceGate(folders: tagModels, readsNoSpace: env.settings.claudeReadsNoSpace)
        let spaces = tagModels.filter(\.isSpace)
        return gate.unreadableSpaceNames.compactMap { name in
            spaces.first(where: { $0.name == name }).map { UnreadSpace(id: $0.id, name: name) }
        }
    }

    /// "Claude doesn't read: Personal, Family", each name a link to its space's page. Nothing when every space is read.
    @ViewBuilder private var unreadSpaces: some View {
        let spaces = unreadableSpaces
        if !spaces.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Self.unreadLead).foregroundStyle(DS.Colour.secondary)
                ForEach(spaces.indices, id: \.self) { index in
                    let space = spaces[index]
                    Button { openSpace = OpenSpace(id: space.id) } label: {
                        Text(index < spaces.count - 1 ? space.name + "," : space.name)
                            .foregroundStyle(DS.Colour.accentText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(space.name)
                    .accessibilityHint("Opens the space")
                    .accessibilityIdentifier(AX.MacSettings.Claude.unreadSpace(index))
                }
            }
            .font(DS.Typo.meta)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Self.unreadLead)
            .accessibilityValue(spaces.map(\.name).joined(separator: ", "))
            .accessibilityIdentifier(AX.MacSettings.Claude.unreadSpaces)
        }
    }

    /// A Claude app waiting for permission: its claimed name, the code, Allow and Don't Allow.
    private func requestRow(_ request: PendingRequest) -> some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "questionmark.app", tint: .accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(request.name)” wants to read transcripts")
                    .font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
                Text("Code \(request.code)").font(.callout).monospacedDigit().foregroundStyle(DS.Colour.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Claude.request(request.id))
            Spacer(minLength: 8)
            Button("Don't Allow") { claude.deny(request) }
                .accessibilityIdentifier(AX.Claude.requestDeny(request.id))
            Button("Allow") {
                if claude.allow(request) {
                    showToast("Allowed. Ask Claude again.", "checkmark")
                } else {
                    showToast("That request has expired. Ask Claude again.", "exclamationmark.triangle")
                }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(AX.Claude.requestAllow(request.id))
        }
        .controlSize(.small)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .frame(minHeight: DS.Size.settingsRow)
    }

    /// The Claude apps the user allowed, each with the date and Remove.
    private var allowedApps: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Allowed apps").font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            SettingsCard {
                if claude.allowedApps.isEmpty {
                    ValueRow(systemImage: "checkmark.shield", tint: .neutral, title: "None yet", value: nil, accessory: .none)
                        .accessibilityIdentifier(AX.Claude.noAllowedApps)
                }
                ForEach(claude.allowedApps) { app in
                    HStack(spacing: 12) {
                        IconTile(systemImage: "checkmark.shield", tint: .accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink).lineLimit(1)
                            Text("Allowed \(app.allowedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.callout).foregroundStyle(DS.Colour.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(AX.Claude.allowedApp(app.id))
                        Spacer(minLength: 8)
                        Button("Remove…") { removing = app }
                            .controlSize(.small)
                            .accessibilityIdentifier(AX.Claude.removeApp(app.id))
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: DS.Size.settingsRow)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Claude.allowedApps)
    }

    /// Add to Claude Code, Add to Claude Desktop… and Copy Claude Desktop Config.
    @ViewBuilder private func setupRows(setupDisabled: Bool) -> some View {
        Button { addToClaudeCode() } label: {
            ValueRow(systemImage: "terminal", tint: .accent, title: "Add to Claude Code", value: "Copy Command", accessory: .none)
        }
        .buttonStyle(.plain)
        .disabled(setupDisabled)
        .accessibilityIdentifier(AX.Claude.addCode)
        Button { addToClaudeDesktop() } label: {
            ValueRow(systemImage: "macwindow", tint: .accent, title: "Add to Claude Desktop…",
                     value: claudeInstalled ? "Install" : "Not installed", accessory: .none)
        }
        .buttonStyle(.plain)
        .disabled(setupDisabled || !claudeInstalled)
        .accessibilityIdentifier(AX.Claude.addDesktop)
        Button { copyDesktopConfig() } label: {
            ValueRow(systemImage: "doc.on.clipboard", tint: .neutral, title: "Copy Claude Desktop Config", value: nil,
                     accessory: .none)
        }
        .buttonStyle(.plain)
        .disabled(setupDisabled)
        .accessibilityIdentifier(AX.Claude.copyDesktopConfig)
    }

    private var explanation: String {
        let base = "Claude Code and Claude Desktop on this Mac can list your recordings, and those others share with you, and read their transcripts and summaries, with times and speaker names. They can't change anything or play audio. What Claude reads is sent to Anthropic, and Claude keeps it in its own chats and logs; deleting a recording here doesn't remove those copies."
        let syncOn = env.sync != nil && env.settings.syncEnabled
        return syncOn ? base + " This includes recordings synced from your other devices." : base
    }

    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityIdentifier(id)
    }

    // MARK: Actions

    /// nil while off. Each read makes a new one-time setup ticket, so read it once per click, in the action.
    private var setup: ClientSetup? { claude.setup(helperPath: HelperLocation.path) }

    private func addToClaudeCode() {
        guard let setup else { return }
        Pasteboard.copyPrivate(setup.claudeCodeCommand)
        showToast("Command copied. Paste it into Terminal and press Return.", "checkmark")
    }

    private func addToClaudeDesktop() {
        guard let setup else { return }
        Task {
            do {
                if try await ClaudeDesktopInstaller.install(setup) {
                    showToast("In Claude, click Install.", "checkmark")
                }
            } catch {
                showDesktopHelp = true
                showToast("Couldn't open Claude. Use Copy Claude Desktop Config instead.", "exclamationmark.triangle")
            }
        }
    }

    private func copyDesktopConfig() {
        guard let setup else { return }
        Pasteboard.copyPrivate(setup.desktopConfigEntry)
        showDesktopHelp = true
        showToast("Config copied", "checkmark")
    }

    // MARK: Text

    static func statusValue(_ status: ClaudeAccess.Status) -> String {
        switch status {
        case .off: "Off"
        case .starting: "Starting…"
        case .ready: "On"
        case .otherCopy: "Another copy is sharing"
        case .portsInUse: "Ports in use"
        case .failed: "Couldn't start"
        }
    }

    /// Claude access as Settings' overview and sidebar read it (`SettingsOverview.ClaudeState`): off while the switch
    /// is off; starting until the server answers (also the moment before it starts); on when ready; another copy,
    /// ports in use and a failed start are unavailable, with the status value above ("On · Ports in use").
    static func overviewState(isEnabled: Bool, status: ClaudeAccess.Status) -> SettingsOverview.ClaudeState {
        guard isEnabled else { return .off }
        switch status {
        case .off, .starting: return .starting
        case .ready: return .on
        case .otherCopy, .portsInUse, .failed: return .unavailable(statusValue(status))
        }
    }

    static func problemText(_ status: ClaudeAccess.Status) -> String? {
        switch status {
        case .otherCopy:
            "Another copy of Transcribe on this Mac is already sharing with Claude. Quit it to share from this one."
        case .portsInUse(let ports):
            "Other apps are using the ports Transcribe needs for Claude (\(Self.list(ports))). Quit them, then turn this off and on."
        case .failed(let name):
            "Transcribe couldn't start the connection for Claude (\(name))."
        case .off, .starting, .ready:
            nil
        }
    }

    /// "41873, 44729 and 47461"
    static func list(_ ports: [UInt16]) -> String {
        let names = ports.map(String.init)
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// Setup rows are off without a helper, and (Release) while the app runs from outside Applications.
    static func setupDisabled(_ problem: HelperProblem?) -> Bool {
        #if DEBUG
        problem == .missing
        #else
        problem != nil
        #endif
    }

    static func locationText(_ problem: HelperProblem?) -> String? {
        if problem == .missing { return "This copy of Transcribe has no Claude helper. Reinstall Transcribe." }
        #if DEBUG
        return "Debug build: Claude can read this copy only while it's open, and the setup stops working if the build moves."
        #else
        return problem == .notInApplications
            ? "Move Transcribe to your Applications folder and open it from there, then add it to Claude." : nil
        #endif
    }
}

/// A space Claude can't read, for the line under the card.
private struct UnreadSpace {
    let id: UUID
    let name: String
}

/// The space a name in "Claude doesn't read" opened (`sheet(item:)` needs an `Identifiable`).
private struct OpenSpace: Identifiable {
    let id: UUID
}

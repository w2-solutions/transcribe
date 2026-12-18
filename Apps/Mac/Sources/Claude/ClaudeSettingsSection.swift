import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import TranscribeMCP
import TranscribeMCPHost

/// Settings → AI apps (Mac only, §2.1; board S-Mac-Claude; named "Claude" until 2026-12-18, when Liam asked for it to
/// cover any MCP app): "Let AI apps read transcripts" (off by default) with its
/// status under the title ("On"), the explanation (what Claude reads goes to Anthropic), "Waiting for you" (any Claude
/// app waiting for permission, with its code, Don't Allow and Allow), "Add Transcribe to Claude" (Claude Code and
/// Claude Desktop: each hands over a one-time setup ticket, so the Claude app added with it is allowed without a
/// prompt), "Allowed apps" (each with Remove…), and "How allowing works", a link that shows how that works.
/// Read-only access.
///
/// With the redesign of 2026-12-16 (`spaces.md` "Let Claude read"): "Let Claude read recordings in
/// no space" under the main switch (`AppSettings.claudeReadsNoSpace`, per Mac), and under the card the spaces Claude
/// can't read ("Claude doesn't read: Personal", `ClaudeSpaceGate.unreadableSpaceNames`), each name opening that
/// space's page in a sheet.
struct ClaudeSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(ClaudeAccess.self) private var claude
    /// Shows a toast on the Settings screen's own overlay (text, SF Symbol).
    let showToast: (String, String) -> Void
    @State private var showDesktopHelp = false
    /// Copy MCP Config was used: show where it goes.
    @State private var showMCPHelp = false
    /// "How allowing works" is open.
    @State private var showAllowNote = false
    @State private var removing: AllowedClient?
    @State private var claudeInstalled = ClaudeDesktopInstaller.claudeURL != nil
    /// Every tag and space here; the spaces decide what Claude can't read.
    @Query private var tagModels: [Tag]
    /// The space whose page a name in "Claude doesn't read" opened.
    @State private var openSpace: OpenSpace?

    var body: some View {
        let on = claude.isEnabled
        let problem = HelperLocation.problem
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            ListCard {
                masterRow(on: on)
                if on {
                    SettingsListToggle(title: Self.noSpaceTitle,
                                       isOn: Binding(get: { env.settings.claudeReadsNoSpace },
                                                     set: { env.settings.claudeReadsNoSpace = $0 }))
                        .accessibilityIdentifier(AX.MacSettings.Claude.noSpace)
                }
            }
            if on {
                unreadSpaces
            }
            note(explanation, id: AX.Claude.explanation)
            if on {
                if !claude.pendingRequests.isEmpty {
                    SectionHeading(Self.waitingHeading, style: .list)
                    ListCard {
                        ForEach(claude.pendingRequests) { request in
                            requestRow(request)
                        }
                    }
                }
                SectionHeading(Self.addHeading, style: .list)
                ListCard {
                    setupRows(setupDisabled: Self.setupDisabled(problem))
                }
                allowedApps
                howAllowing
                if showMCPHelp {
                    note(Self.mcpConfigHelp, id: AX.Claude.mcpConfigHelp)
                }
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
                note("Your AI apps may still list Transcribe, but they can’t read anything. To remove it: in Claude Desktop, open Settings → Extensions and uninstall Transcribe; in Claude Code, run claude mcp remove --scope user transcribe; in another app, remove “transcribe” from its MCP settings.",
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
            Text("\(app.name) won’t be able to read your transcripts. If it asks again, Transcribe shows a new request.")
        }
    }

    // MARK: Board S-Mac-Claude

    static let masterTitle = "Let AI apps read transcripts"
    static let waitingHeading = "Waiting for you"
    static let addHeading = "Add Transcribe to an app"
    static let allowedHeading = "Allowed apps"
    static let howAllowingTitle = "How allowing works"
    static let copyMCPConfigTitle = "Copy MCP Config for Another App"
    static let mcpConfigHelp = "Paste it into the app’s MCP settings or config file, merging it with any servers already listed. Use it within 10 minutes and the app is allowed straight away; after that, Transcribe asks you first."
    static let allowNoteText = "Adding an app with a button above also allows it to read: the setup carries a one-time code that works for 10 minutes. An app set up any other way, or later than that, asks first: Transcribe shows the request, with a code to check against the one the app shows. Allowed apps are listed above; remove one to stop it reading. No lasting key is stored in the app’s settings, but other apps on this Mac that can read your files could use an allowed app’s permission, so turn this off when you stop using it."

    /// The switch, with Claude access's status under its title while on ("On", "Starting…", "Ports in use"; a problem
    /// in amber). There is no separate Status row.
    private func masterRow(on: Bool) -> some View {
        let status = Self.statusValue(claude.status)
        return HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.masterTitle)
                    .modifier(SettingsListTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                if on {
                    Text(status)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Self.isProblem(claude.status) ? DS.Colour.warningText : DS.Colour.secondary)
                        .accessibilityLabel(status)
                        .accessibilityValue(status)
                        .accessibilityIdentifier(AX.Claude.status)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(Self.masterTitle,
                   isOn: Binding(get: { claude.isEnabled }, set: { on in Task { await claude.setEnabled(on) } }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(DS.Colour.accent)
                .accessibilityIdentifier(AX.Claude.master)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// "How allowing works": a link that shows how adding and allowing a Claude app works under it.
    @ViewBuilder private var howAllowing: some View {
        Button { showAllowNote.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: showAllowNote ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
                Text(Self.howAllowingTitle)
            }
            .font(.system(size: 12))
            .foregroundStyle(DS.Colour.accentText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .accessibilityLabel(Self.howAllowingTitle)
        .accessibilityValue(showAllowNote ? "expanded" : "collapsed")
        .accessibilityIdentifier(AX.MacSettings.Claude.howAllowing)
        if showAllowNote {
            note(Self.allowNoteText, id: AX.Claude.allowNote)
        }
    }

    // MARK: Spaces

    static let noSpaceTitle = "Let AI apps read recordings in no space"
    static let unreadLead = "AI apps don’t read:"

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
            .font(.system(size: 12))
            .padding(.horizontal, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Self.unreadLead)
            .accessibilityValue(spaces.map(\.name).joined(separator: ", "))
            .accessibilityIdentifier(AX.MacSettings.Claude.unreadSpaces)
        }
    }

    /// A Claude app waiting for permission: its claimed name, the code, Don't Allow and Allow (the primary action, in
    /// accent).
    private func requestRow(_ request: PendingRequest) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            VStack(alignment: .leading, spacing: 1) {
                Text("“\(request.name)” wants to read transcripts")
                    .modifier(SettingsListTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Code \(request.code)")
                    .modifier(SettingsListSubtitleFont())
                    .monospacedDigit()
                    .foregroundStyle(DS.Colour.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Claude.request(request.id))
            Spacer(minLength: 8)
            Button("Don’t Allow") { claude.deny(request) }
                .buttonStyle(SettingsPillButtonStyle())
                .accessibilityIdentifier(AX.Claude.requestDeny(request.id))
            Button("Allow") {
                if claude.allow(request) {
                    showToast("Allowed. Ask the app again.", "checkmark")
                } else {
                    showToast("That request has expired. Ask the app again.", "exclamationmark.triangle")
                }
            }
            .buttonStyle(ClaudePrimaryPillStyle())
            .accessibilityIdentifier(AX.Claude.requestAllow(request.id))
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    /// The Claude apps the user allowed, each with the date and Remove….
    private var allowedApps: some View {
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            SectionHeading(Self.allowedHeading, style: .list)
            ListCard {
                if claude.allowedApps.isEmpty {
                    SettingsListRow("None yet", titleColour: DS.Colour.secondary)
                        .accessibilityIdentifier(AX.Claude.noAllowedApps)
                }
                ForEach(claude.allowedApps) { app in
                    HStack(spacing: SettingsListMetrics.spacing) {
                        SettingsListRow(app.name,
                                        subtitle: "Allowed \(app.allowedAt.formatted(date: .abbreviated, time: .omitted))")
                            .accessibilityIdentifier(AX.Claude.allowedApp(app.id))
                        Button("Remove…") { removing = app }
                            .buttonStyle(SettingsPillButtonStyle())
                            .accessibilityIdentifier(AX.Claude.removeApp(app.id))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Claude.allowedApps)
    }

    /// Add to Claude Code, Add to Claude Desktop… and Copy Claude Desktop Config: each a title with its button at the
    /// right (the buttons carry the ids).
    @ViewBuilder private func setupRows(setupDisabled: Bool) -> some View {
        setupRow("Add to Claude Code", button: "Copy Command", disabled: setupDisabled, id: AX.Claude.addCode) {
            addToClaudeCode()
        }
        setupRow("Add to Claude Desktop…", button: claudeInstalled ? "Install" : "Not installed",
                 disabled: setupDisabled || !claudeInstalled, id: AX.Claude.addDesktop) {
            addToClaudeDesktop()
        }
        setupRow("Copy Claude Desktop Config", button: "Copy", disabled: setupDisabled,
                 id: AX.Claude.copyDesktopConfig) {
            copyDesktopConfig()
        }
        setupRow(Self.copyMCPConfigTitle, button: "Copy", disabled: setupDisabled, id: AX.Claude.copyMCPConfig) {
            copyMCPConfig()
        }
    }

    private func setupRow(_ title: String, button: String, disabled: Bool, id: String,
                          action: @escaping () -> Void) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            SettingsListRow(title, titleColour: disabled ? DS.Colour.secondary : DS.Colour.ink)
            Button(button, action: action)
                .buttonStyle(SettingsPillButtonStyle())
                .disabled(disabled)
                .opacity(disabled ? 0.5 : 1)
                .accessibilityLabel(title)
                .accessibilityValue(button)
                .accessibilityIdentifier(id)
        }
    }

    private var explanation: String {
        let base = "Apps that use MCP on this Mac, such as Claude Code, Claude Desktop, Cursor or VS Code, can list your recordings, and those others share with you, and read their transcripts and summaries, with times and speaker names. They can’t change anything or play audio. What an app reads is sent to the company behind it (Anthropic, for Claude), and the app may keep it in its own chats and logs; deleting a recording here doesn’t remove those copies."
        let syncOn = env.sync != nil && env.settings.syncEnabled
        return syncOn ? base + " This includes recordings synced from your other devices." : base
    }

    /// A footnote under a card (12 pt secondary, inset 4, as `ListFootnote`), in another colour for a problem.
    private func note(_ text: String, id: String, colour: Color = DS.Colour.secondary) -> some View {
        Text(text)
            .font(.system(size: 12))
            .lineSpacing(2)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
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
                showToast("Couldn’t open Claude. Use Copy Claude Desktop Config instead.", "exclamationmark.triangle")
            }
        }
    }

    /// Copy MCP Config (any other app that runs a local MCP command, such as Cursor or VS Code): a whole `mcpServers`
    /// config carrying a one-time setup ticket; the app is named by what it calls itself.
    private func copyMCPConfig() {
        guard let setup else { return }
        Pasteboard.copyPrivate(setup.genericConfig)
        showMCPHelp = true
        showToast("Config copied", "checkmark")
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
        case .failed: "Couldn’t start"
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

    /// Another copy, ports in use and a failed start: the status under the switch is drawn in amber.
    static func isProblem(_ status: ClaudeAccess.Status) -> Bool { problemText(status) != nil }

    static func problemText(_ status: ClaudeAccess.Status) -> String? {
        switch status {
        case .otherCopy:
            "Another copy of Transcribe on this Mac is already sharing with AI apps. Quit it to share from this one."
        case .portsInUse(let ports):
            "Other apps are using the ports Transcribe needs for AI apps (\(Self.list(ports))). Quit them, then turn this off and on."
        case .failed(let name):
            "Transcribe couldn’t start the connection for AI apps (\(name))."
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
        return "Debug build: AI apps can read this copy only while it’s open, and the setup stops working if the build moves."
        #else
        return problem == .notInApplications
            ? "Move Transcribe to your Applications folder and open it from there, then add it to your AI apps." : nil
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

/// A screen's one primary action as a Mac pill (board S-Mac-Claude's Allow): white text on accent, 24 high.
private struct ClaudePrimaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DS.Colour.onAccent)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.Colour.accent))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

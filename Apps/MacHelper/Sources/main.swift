import Foundation
import TranscribeMCP

// transcribe-mcp: the stdio MCP server Claude Code and Claude Desktop launch (§6). It answers the handshake itself
// and forwards each tools/call to the running Transcribe app over signed loopback HTTP, on the first of the
// well-known ports that answers. Each Claude app is paired once: with the one-time setup ticket from Settings → Claude
// (`--ticket`, or `transcribe-mcp pair …` in the command copied for Claude Code), else by an Allow prompt in
// Transcribe. The pairing keys live in ~/Library/Application Support/Transcribe MCP/. While serving, stdout carries
// JSON-RPC only; stderr carries short logs, never keys, codes, tickets, arguments or transcript text.

signal(SIGPIPE, SIG_IGN)

let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
let appURL = EnclosingApp.url(forHelper: exe)
let version = appURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "0"

let mode = HelperArguments.parse(Array(CommandLine.arguments.dropFirst()))
if mode == .version {
    print(version)
    exit(0)
}
if mode == .help || mode == .invalid {
    let usage = """
        usage: transcribe-mcp [--client <id>] [--ticket <setup ticket>]
               transcribe-mcp pair --client <id> --ticket <setup ticket>
               transcribe-mcp --version | --help
        The MCP server for the Transcribe app, spoken over stdio. Set it up from Transcribe: Settings → Claude,
        which writes these arguments. `pair` allows a Claude app with a one-time setup ticket, then exits.
        Claude's config needs no environment. For tests only: TRANSCRIBE_MCP_PORT (one port instead of the
        well-known ones) and TRANSCRIBE_MCP_STATE_DIR (another folder for the pairing keys).

        """
    FileHandle.standardError.write(Data(usage.utf8))
    exit(mode == .help ? 0 : 64)
}

let environment = HelperEnvironment(ProcessInfo.processInfo.environment)
let identities = HelperIdentityStore(directory: HelperIdentityStore.directory(environment: environment))
let launcher = WorkspaceLauncher(appURL: appURL, bundleID: appURL.flatMap { Bundle(url: $0)?.bundleIdentifier }
                                    ?? "ai.w2solutions.transcribe.mac", env: environment)
if case .pair(let client, let ticket) = mode {
    // A short timeout: this runs in the user's Terminal, and the app is on this Mac.
    let bridge = StdioBridge(transport: URLSessionAppTransport(timeout: 5), launcher: launcher, identities: identities,
                             ports: environment.ports, serverVersion: version, clientName: client, ticket: ticket)
    let (outcome, name) = await bridge.setUp()
    print(BridgeMessages.setup(outcome, name: name))
    // Always 0: the rest of the copied command adds Transcribe to Claude either way.
    exit(0)
}
guard case .serve(let client, let ticket) = mode else { exit(64) }
let bridge = StdioBridge(transport: URLSessionAppTransport(), launcher: launcher, identities: identities,
                         ports: environment.ports, serverVersion: version, clientName: client, ticket: ticket)
await StdioBridge.run(bridge, input: .standardInput, output: .standardOutput, onOutputClosed: { exit(0) })
exit(0)

// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "TranscribeKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v27), .macOS(.v27)],
    products: [
        .library(name: "TranscribeCore", targets: ["TranscribeCore"]),
        .library(name: "TranscribeKit", targets: ["TranscribeKit"]),
        .library(name: "TranscribeDesign", targets: ["TranscribeDesign"]),
        .library(name: "TranscribeFluid", targets: ["TranscribeFluid"]),
        .library(name: "TranscribeAppleModel", targets: ["TranscribeAppleModel"]),
        .library(name: "TranscribeLocalModel", targets: ["TranscribeLocalModel"]),
        .library(name: "TranscribeClaudeAPI", targets: ["TranscribeClaudeAPI"]),
        .library(name: "TranscribeFakes", targets: ["TranscribeFakes"]),
        .library(name: "TranscribeCloudKit", targets: ["TranscribeCloudKit"]),
        .library(name: "TranscribeMCP", targets: ["TranscribeMCP"]),
        .library(name: "TranscribeMCPHost", targets: ["TranscribeMCPHost"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.4", traits: ["Diarizer"]),
    ],
    targets: [
        .target(name: "TranscribeCore"),
        // Network: NWPathMonitor for audio sync's network rules (`LiveDeviceConditions`).
        .target(name: "TranscribeKit", dependencies: ["TranscribeCore"], linkerSettings: [.linkedFramework("Network")]),
        .target(name: "TranscribeDesign", dependencies: ["TranscribeCore"]),
        .target(name: "TranscribeFluid", dependencies: [
            "TranscribeCore", .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        // The only target that imports FoundationModels: Apple's on-device model behind TranscribeCore's language
        // protocols (`summaries-engine.md` "Targets"). Everything else in summaries is tested over the scripted fakes.
        .target(name: "TranscribeAppleModel", dependencies: ["TranscribeCore"],
                linkerSettings: [.linkedFramework("FoundationModels")]),
        // The only target that talks to a model server (`model-providers.md`): a loopback-only client for the
        // OpenAI-compatible API of Ollama, LM Studio, mlx_lm.server and llama.cpp, behind TranscribeCore's language
        // protocols. Foundation's URLSession only; the summariser, the chat and `Summaries/` stay free of network code.
        .target(name: "TranscribeLocalModel", dependencies: ["TranscribeCore"]),
        // The only target that reaches api.anthropic.com (`claude-summaries.md`): Claude's models with the user's own
        // API key, behind TranscribeCore's language protocols, and the key in the iCloud Keychain. URLSession and
        // Security only; linked by both apps.
        .target(name: "TranscribeClaudeAPI", dependencies: ["TranscribeCore"]),
        .target(name: "TranscribeFakes", dependencies: ["TranscribeCore", "TranscribeKit"]),
        // The only target that imports CloudKit (D23): CKSyncEngine behind `SyncTransport`, the record codec and the
        // account observer. Everything else in sync is tested over the fake in TranscribeKitTests.
        // One Objective-C function that returns an exception instead of ending the app (the temporary sharing test).
        .target(name: "TranscribeObjCGuard"),
        .target(name: "TranscribeCloudKit", dependencies: ["TranscribeKit", "TranscribeObjCGuard"],
                linkerSettings: [.linkedFramework("CloudKit")]),
        // Pure MCP: JSON-RPC, tool text, HMAC, the loopback HTTP server and the stdio bridge. Foundation, Network and
        // CryptoKit only; linked by the Mac app and the transcribe-mcp helper. Never imports SwiftData or UI.
        .target(name: "TranscribeMCP", dependencies: ["TranscribeCore"], linkerSettings: [.linkedFramework("Network")]),
        // The Mac app's side: reads the SwiftData library into TranscribeMCP's DTOs and owns the switch, key and port.
        .target(name: "TranscribeMCPHost", dependencies: ["TranscribeKit", "TranscribeMCP"]),
        .testTarget(name: "TranscribeCoreTests", dependencies: ["TranscribeCore", "TranscribeFakes"]),
        .testTarget(name: "TranscribeDesignTests", dependencies: ["TranscribeDesign"]),
        .testTarget(name: "TranscribeKitTests", dependencies: ["TranscribeKit", "TranscribeFakes"], resources: [.copy("Fixtures")]),
        .testTarget(name: "TranscribeCloudKitTests", dependencies: ["TranscribeCloudKit", "TranscribeKit", "TranscribeFakes"]),
        .testTarget(name: "TranscribeMCPTests", dependencies: ["TranscribeMCP"]),
        .testTarget(name: "TranscribeMCPHostTests", dependencies: ["TranscribeMCPHost", "TranscribeMCP", "TranscribeKit", "TranscribeFakes"]),
        // `AppleErrorsTests` always runs; `AppleModelTests` needs `TRANSCRIBE_APPLE_MODEL=1` and Apple Intelligence on.
        // TranscribeKit for the gated chat case (`TranscriptChat` over the real model).
        .testTarget(name: "TranscribeAppleModelTests",
                    dependencies: ["TranscribeAppleModel", "TranscribeCore", "TranscribeKit"],
                    resources: [.copy("Fixtures")]),
        // The client, the stream parser and the provider run against a small server the tests start on this Mac's
        // loopback; `LocalModelTests` needs `TRANSCRIBE_LOCAL_MODEL=<model>` and a running server (Ollama by default).
        .testTarget(name: "TranscribeLocalModelTests",
                    dependencies: ["TranscribeLocalModel", "TranscribeCore", "TranscribeKit"],
                    resources: [.copy("Fixtures")]),
        // The wire format, the stream, errors, chat rounds and the hub, over a scripted transport: no network.
        .testTarget(name: "TranscribeClaudeAPITests", dependencies: ["TranscribeClaudeAPI", "TranscribeCore"]),
        .testTarget(name: "TranscribeFluidTests", dependencies: ["TranscribeFluid"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]   // NO .defaultIsolation(MainActor.self): toolchain pitfall 2
)

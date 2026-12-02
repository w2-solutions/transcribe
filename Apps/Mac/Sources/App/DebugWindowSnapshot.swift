#if DEBUG
import AppKit

/// Screenshot hook for agents and reviewers (DEBUG, fake engine only): `TRANSCRIBE_SNAPSHOT=1` writes each visible
/// window of this copy as `window-<n>.png` into the sandbox's `tmp/Snapshots` after `TRANSCRIBE_SNAPSHOT_DELAY` seconds
/// (default 4), drawn by the app itself (`cacheDisplay`), so it works while the screen is locked, when `screencapture`
/// cannot. Glass and other window-server effects draw flatter than on screen. `TRANSCRIBE_WINDOW_SIZE=<w>x<h>` resizes
/// the main window first (narrow and wide checks).
@MainActor enum DebugWindowSnapshot {
    static func scheduleIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TRANSCRIBE_SNAPSHOT"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Snapshots")
        let delay = Double(environment["TRANSCRIBE_SNAPSHOT_DELAY"] ?? "") ?? 4
        let size = environment["TRANSCRIBE_WINDOW_SIZE"]?.split(separator: "x").compactMap { Double($0) }
        Task { @MainActor in
            if let size, size.count == 2 {
                try? await Task.sleep(for: .seconds(max(delay - 1.5, 0.5)))
                if let main = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 600 }) {
                    var frame = main.frame
                    frame.size = CGSize(width: size[0], height: size[1])
                    main.setFrame(frame, display: true)
                }
                try? await Task.sleep(for: .seconds(1.5))
            } else {
                try? await Task.sleep(for: .seconds(delay))
            }
            write(to: dir)
        }
    }

    private static func write(to dir: URL) {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var n = 0
        for window in NSApp.windows where window.isVisible && window.className != "NSStatusBarWindow" {
            guard let view = window.contentView?.superview ?? window.contentView else { continue }
            let bounds = view.bounds
            guard bounds.width > 40, bounds.height > 40,
                  let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            view.cacheDisplay(in: bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { continue }
            try? data.write(to: dir.appendingPathComponent("window-\(n).png"))
            n += 1
        }
        FileHandle.standardError.write(Data("snapshot: \(n) windows\n".utf8))
    }
}
#endif

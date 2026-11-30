import TranscribeCore
import TranscribeKit

/// User-facing wording for store and import errors shown in alerts (the Library, the Mac list and sidebar, the tag
/// picker, the always-on toast, the meeting shortcut's HUD). Moved here from `FoldersSheet.swift` so it outlives the
/// folder UI.
enum LibraryErrors {
    static func message(for error: Error) -> String {
        switch error {
        case StoreError.notFound: return "That item no longer exists."
        case StoreError.invalidName: return "Enter a name."
        case StoreError.invariant(let text): return text
        case StoreError.notImplemented: return "This isn't available yet."
        case AudioImportError.unreadable: return "This file can't be read as audio."
        case AudioImportError.tooLong(let duration):
            return "Files up to 3 hours can be imported. This one is \(DisplayFormat.duration(duration))."
        case AudioImportError.failed(let text): return text
        case EngineError.microphoneDenied: return "Microphone access is off."
        case EngineError.sourceUnavailable: return "Mac audio can't be recorded on this Mac."
        case EngineError.failed(let text): return text
        default: return error.localizedDescription
        }
    }
}

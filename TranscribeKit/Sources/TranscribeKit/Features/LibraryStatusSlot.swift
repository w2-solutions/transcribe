import Foundation

/// The one transient status the Library shows in the trailing capsule above the dock (redesign §2.1.5, §5.8).
public enum LibraryStatus: Equatable, Sendable {
    case setupFailed
    /// nil percent: the setup has no progress figure yet.
    case settingUp(percent: Int?)
    case importing
    case syncPaused
    case syncQuestion

    public static let setupFailedTitle = "Speech models couldn't load"
    public static let settingUpTitle = "Getting ready"
    public static let importingTitle = "Importing audio…"
    public static let syncPausedTitle = "iCloud sync paused"
    public static let syncQuestionTitle = "iCloud needs a decision"

    /// "Getting ready · 60%", "Speech models couldn't load", …
    public var title: String {
        switch self {
        case .setupFailed: Self.setupFailedTitle
        case .settingUp(let percent?): "\(Self.settingUpTitle) · \(percent)%"
        case .settingUp(nil): Self.settingUpTitle
        case .importing: Self.importingTitle
        case .syncPaused: Self.syncPausedTitle
        case .syncQuestion: Self.syncQuestionTitle
        }
    }

    /// A problem the user may need to act on (the capsule's warning look), as against work in progress.
    public var isProblem: Bool {
        switch self {
        case .setupFailed, .syncPaused, .syncQuestion: true
        case .settingUp, .importing: false
        }
    }
}

/// Picks the Library's transient status. Pure.
public enum LibraryStatusSlot {
    /// Nothing while a recording is minimised (the live strip has the space). The setup shows only when the library
    /// has recordings (an empty library shows the full setup card instead), a failure before progress; then an
    /// import; then a sync question; then paused sync. Healthy sync shows nothing.
    public static func resolve(libraryIsEmpty: Bool, setupFailed: Bool, settingUp: Bool, setupPercent: Int?,
                               isImporting: Bool, syncStatus: SyncStatus?, hasSyncQuestion: Bool,
                               recordingMinimised: Bool) -> LibraryStatus? {
        if recordingMinimised { return nil }
        if !libraryIsEmpty {
            if setupFailed { return .setupFailed }
            if settingUp { return .settingUp(percent: setupPercent) }
        }
        if isImporting { return .importing }
        if hasSyncQuestion { return .syncQuestion }
        if syncStatus?.isPaused == true { return .syncPaused }
        return nil
    }
}

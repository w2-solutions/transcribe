import Foundation

/// "Copy when a recording finishes" (`settings.autoCopy`). Manual copies never read it: they always include speakers
/// and times (redesign §5.1, §5.10).
public enum CopyFormat: String, Sendable, Codable, CaseIterable {
    case off, textOnly, withSpeakers
    public var title: String {
        switch self { case .off: "Off"; case .textOnly: "Text only"; case .withSpeakers: "With speakers and times" }
    }
}

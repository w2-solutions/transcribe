import Foundation

/// Whether a recording can be summarised at all (`summaries.md` "Eligibility"). It reads synced data only (the
/// recording's no-speech flag and its summary inputs), so every device decides alike, and a too-short recording says
/// "Too short to summarise." instead of waiting for another device.
public enum SummaryEligibility: Sendable, Equatable {
    case eligible
    /// The recording has no speech.
    case noSpeech
    /// Under `minimumWords` words.
    case tooShort

    /// The fewest words a summary is made from.
    public static let minimumWords = 25

    public static func check(noSpeech: Bool, input: SummaryInput) -> SummaryEligibility {
        if noSpeech { return .noSpeech }
        if input.wordCount < minimumWords { return .tooShort }
        return .eligible
    }

    public var isEligible: Bool { self == .eligible }
}

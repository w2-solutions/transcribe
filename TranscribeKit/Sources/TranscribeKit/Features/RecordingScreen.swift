import Foundation
import TranscribeCore

/// The redesigned recording screen's small decisions (redesign of 2026-12-16, `transcript-redesign.md` "Recording";
/// boards R-iPhone-Recording and R-Mac-Recording): what its chips, captions, note and the Mac's segmented meters show.
/// Pure; `RecordingView` and `RecordingChipsRow` only draw what these return.
public enum RecordingScreen {
    // MARK: Chips

    /// The language chip: "Automatic", or the language's English name ("French"). The ⋯ menu's Language picker and
    /// the chip's menu write the same setting (`AppSettings.language`), which the recording uses.
    public static func languageTitle(_ hint: LanguageHint) -> String {
        switch hint {
        case .automatic: return "Automatic"
        case .language(let code): return Languages.parakeetV3.first { $0.code == code }?.name ?? code
        }
    }

    /// What the space chip shows while recording.
    public struct SpaceChip: Equatable, Sendable {
        /// "Work", or "No space".
        public var title: String
        /// The space the chip names, nil for no space: the menu's selection.
        public var spaceID: UUID?
        /// The user chose it (here or elsewhere); false when it is the space the device rule will give.
        public var isSetByHand: Bool

        public init(title: String, spaceID: UUID?, isSetByHand: Bool) {
            self.title = title; self.spaceID = spaceID; self.isSetByHand = isSetByHand
        }
    }

    /// The chip's title for no space.
    public static let noSpaceTitle = "No space"
    /// The chip menu's item for no space (a menu item, so title case as on the Mac).
    public static let noSpaceMenuTitle = "No Space"

    /// The space chip, or nil when there is no space at all (the chip is not shown).
    ///
    /// The recording's own space when it names one of `spaces` (chosen by hand while recording, or written some other
    /// way); "No space" when the user chose no space by hand; else the space filing's device rule will give it on this
    /// device (`SpaceFiling`, no speakers yet: the person rule cannot decide before the recording is processed); else
    /// "No space". Choosing in the chip's menu sets the space by hand (`spaces.md`), so filing never changes it.
    ///
    /// - Parameters:
    ///   - currentSpaceID: `Recording.spaceID`.
    ///   - setByHand: `Recording.isSpaceSetByHand`.
    ///   - spaces: every space, in space order (`Spaces.items`).
    ///   - deviceID: this device's `LibraryDevice` id (`LibraryStore.deviceRecordID`), empty when not known.
    public static func spaceChip(currentSpaceID: UUID?, setByHand: Bool, spaces: [SpaceItem],
                                 deviceID: String) -> SpaceChip? {
        guard !spaces.isEmpty else { return nil }
        if let current = currentSpaceID, let space = spaces.first(where: { $0.id == current }) {
            return SpaceChip(title: space.name, spaceID: space.id, isSetByHand: setByHand)
        }
        if setByHand { return SpaceChip(title: noSpaceTitle, spaceID: nil, isSetByHand: true) }
        let input = SpaceFiling.Input(speakers: [], meProfileID: nil, deviceID: deviceID, spaces: spaces,
                                      spaceSetByHand: false, currentSpaceID: nil, trigger: .ready,
                                      madeOnThisDevice: true, spaceFieldsWritten: false)
        if let id = SpaceFiling.space(for: input), let space = spaces.first(where: { $0.id == id }) {
            return SpaceChip(title: space.name, spaceID: space.id, isSetByHand: false)
        }
        return SpaceChip(title: noSpaceTitle, spaceID: nil, isSetByHand: false)
    }

    /// The tag chip with no tags.
    public static let addTagTitle = "+ Tag"

    /// The tag chip: "+ Tag" with no tags, the tag's title with one ("Clients"), the first and how many more with
    /// several ("Clients +2"). `titles` are the recording's tags in display order; blank titles are skipped.
    public static func tagChipTitle(_ titles: [String]) -> String {
        let names = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = names.first else { return addTagTitle }
        return names.count == 1 ? first : "\(first) +\(names.count - 1)"
    }

    // MARK: Captions and note

    /// The caption under the stop key, on both platforms (glass build of 2026-12-19).
    public static let stopCaption = "Stop"

    /// The caption under the pause button: "Pause", or "Resume" while paused.
    public static func pauseCaption(isPaused: Bool) -> String { isPaused ? "Resume" : "Pause" }

    /// The caption under the iPhone's mark button: "Mark" until the first mark, then the count ("1 mark", "3 marks").
    public static func markCaption(_ count: Int) -> String {
        if count <= 0 { return "Mark" }
        return count == 1 ? "1 mark" : "\(count) marks"
    }

    /// The note under the live text: "Transcribed on this iPhone. Speakers are separated when you stop."
    public static func note(_ platform: DevicePlatform) -> String {
        "Transcribed on this \(platform.noun). Speakers are separated when you stop."
    }

    // MARK: The Mac's meters

    /// Segments in each of the Mac's two captioned meters (R-Mac-Recording).
    public static let meterSegmentCount = 16

    /// How many of `count` segments are lit for the latest levels (0...1, the recorder's smoothed levels): the loudest
    /// of `levels`, rounded to the nearest segment. Non-finite levels count as silence.
    public static func litSegments(_ levels: [Float], count: Int = meterSegmentCount) -> Int {
        guard count > 0 else { return 0 }
        let peak = levels.reduce(Float(0)) { best, level in level.isFinite ? Swift.max(best, level) : best }
        let lit = Int((Double(Swift.min(1, peak)) * Double(count)).rounded())
        return Swift.min(count, Swift.max(0, lit))
    }
}

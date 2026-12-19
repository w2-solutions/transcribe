import Foundation
import TranscribeCore

// The redesigned Settings pages' small decisions (redesign of 2026-12-16, `settings-redesign.md` "As built (tranche
// 2.10)"; boards S-iPhone-*): the page titles of the new iPhone root, each area's symbol, which steps of "Where your
// recordings are" this build shows, the speech model lines on Recording, the footnotes the boards cut with "More", and
// the scope beside the model list's heading. The row states themselves are `SettingsOverview`'s.

/// A footnote as the boards print it: the first sentences, then "More", which opens the rest (`MoreText`). `more` is nil
/// when nothing is left over (the view then shows a plain footnote).
public struct SettingsFootnoteSplit: Equatable, Sendable {
    public var text: String
    public var more: String?

    public init(text: String, more: String? = nil) { self.text = text; self.more = more }
}

public enum SettingsPagesModel {
    // MARK: Pages

    /// The title of a page pushed from the redesigned iPhone root (`Route.settingsPage`), shown inline with "Settings"
    /// as the back title. Nil for the Mac's own panes, which the iPhone does not have (Shortcuts, Claude, Updates).
    public static func title(_ page: SettingsPage) -> String? {
        switch page {
        case .icloud: "iCloud"
        case .sharing: SharingCopy.settingsTitle
        case .alwaysOn: "Always-on"
        case .recording: "Recording"
        case .summaries: SummaryCopy.settingsTitle
        case .general: "General"
        case .about: "About"
        case .troubleshooting: "Troubleshooting"
        case .models: SummaryCopy.modelsTitle
        case .summaryInstructions: SummaryCopy.instructionsTitle
        case .shortcuts, .claude, .updates: nil
        }
    }

    /// The SF Symbol of an area: the steps' accent circles and the rows' tiles (boards S-iPhone-Settings,
    /// S-Mac-Overview).
    public static func symbol(_ area: SettingsArea, platform: DevicePlatform) -> String {
        switch area {
        case .device:
            switch platform {
            case .iPhone: "iphone"
            case .iPad: "ipad"
            case .mac: "laptopcomputer"
            }
        case .icloud: "icloud"
        case .sharing: "person.2"
        case .claude: "sparkle"
        case .alwaysOn: "ear"
        case .recording: "mic"
        case .models: "cpu"
        case .summaries: "text.alignleft"
        case .general: "slider.horizontal.3"
        case .about: "info.circle"
        case .speechModels: "waveform"
        }
    }

    /// The rows the root shows: `rows` without iCloud where this build has no sync, and without Sharing where it has
    /// neither the owner's side nor Shared with me (as today's root hides them). Order unchanged.
    public static func shownRows(_ rows: [SettingsOverviewRow], hasSync: Bool,
                                 hasSharing: Bool) -> [SettingsOverviewRow] {
        rows.filter { row in
            switch row.area {
            case .icloud: hasSync
            case .sharing: hasSharing
            default: true
            }
        }
    }

    // MARK: The iPhone root's groups (glass build of 2026-12-19; board P-Set-Root)

    /// A headed card of the iPhone root.
    public struct PhoneGroup: Equatable, Sendable {
        public var heading: String
        public var rows: [SettingsOverviewRow]

        public init(heading: String, rows: [SettingsOverviewRow]) {
            self.heading = heading; self.rows = rows
        }
    }

    /// The areas of each group, in order. Models is in none: it is a row inside Summaries & Models.
    static let phoneGroupAreas: [(heading: String, areas: [SettingsArea])] = [
        ("Record", [.recording, .alwaysOn]),
        ("After recording", [.summaries]),
        ("Your data", [.icloud, .sharing]),
        ("App", [.general, .about]),
    ]

    /// The iPhone root under "Where your recordings are", grouped by job: "Record" (Recording, Always-on), "After
    /// recording" (Summaries & Models), "Your data" (iCloud, Sharing) and "App" (General, About). Built from the rows
    /// the root shows (`shownRows`), so a row this build hides stays hidden; a group left with no row is left out.
    public static func phoneGroups(_ rows: [SettingsOverviewRow]) -> [PhoneGroup] {
        phoneGroupAreas.compactMap { group -> PhoneGroup? in
            let found: [SettingsOverviewRow] = group.areas.compactMap { area in rows.first { $0.area == area } }
            return found.isEmpty ? nil : PhoneGroup(heading: group.heading, rows: found)
        }
    }

    // MARK: Recording

    /// The Speech models card's rows: "Parakeet TDT v3" with "Speech" under it, then "Speaker separation".
    public static let speechModelTitle = SettingsOverview.speechModelName
    public static let speechModelRole = "Speech"
    public static let separationTitle = "Speaker separation"
    public static let speechModelsHeading = "Speech models"
    public static let tryAgain = "Try Again"

    /// A speech model row's state: "Included · Ready", "Getting ready · 60%" ("Getting ready" before a percent is
    /// known), "Couldn't load" (a problem, with Try Again).
    public static func speechModelState(_ state: SettingsOverview.SpeechModelsState) -> String {
        switch state {
        case .ready: "Included · Ready"
        case .gettingReady(let percent?): "Getting ready · \(min(max(percent, 0), 100))%"
        case .gettingReady(nil): "Getting ready"
        case .failed: "Couldn't load"
        }
    }

    /// The footnote under the speech models. The board's "Nothing is downloaded." is left out on the iPhone and iPad,
    /// whose models are an Apple-hosted asset pack downloaded with the install (`iphone-models-pack.md`); the Mac's
    /// models are inside the app, so there it holds.
    public static func speechModelsFootnote(platform: DevicePlatform) -> String {
        switch platform {
        case .mac:
            "These come with Transcribe. Speech and speakers are processed on this Mac, even offline. Nothing is downloaded."
        case .iPhone, .iPad:
            "These come with Transcribe from the App Store. Speech and speakers are processed on this \(platform.noun), even offline."
        }
    }

    public static let speakersFootnote = "Speaker separation runs on-device once a recording ends."

    // MARK: General

    public static let tagsHeading = "Tags"

    /// Under Tag icons. The Mac board says "in the sidebar"; after the swap there is no sidebar, so the Mac's reads "in
    /// lists, menus and the tag picker" (`settings-redesign.md`, General).
    public static func tagIconsFootnote(platform: DevicePlatform) -> String {
        switch platform {
        case .mac:
            "Emoji or Symbols. Symbols draws each tag’s emoji as a matching SF Symbol in lists, menus and the tag picker; the tag’s name keeps its emoji. This Mac only."
        case .iPhone, .iPad:
            "Emoji or Symbols. Symbols draws each tag’s emoji as a matching symbol; the tag’s name keeps its emoji. This \(platform.noun) only."
        }
    }

    // MARK: Summaries

    /// At the right of the Models heading: the list is one across devices with sync on; with it off a device lists only
    /// its own models.
    public static func modelsScope(syncOn: Bool, platform: DevicePlatform) -> String {
        syncOn ? "All your devices" : "This \(platform.noun)"
    }

    /// The Summaries page's last footnote: its first sentence, the rest under "More".
    public static func summariesFootnote(_ footnote: String) -> SettingsFootnoteSplit {
        split(footnote, sentences: 1)
    }

    // MARK: About

    public static let troubleshootingHeading = "Troubleshooting"

    // MARK: iCloud

    /// The iCloud page's footnote (`SyncCopy.explanation`): what syncs and how audio moves, the rest under "More".
    public static func iCloudFootnote(_ explanation: String) -> SettingsFootnoteSplit {
        split(explanation, sentences: 2)
    }

    // MARK: Sharing

    /// The Sharing page's footnote: the first two sentences of `SharingCopy.footnote` on the iPhone (three on the Mac,
    /// whose board also says shared audio is kept once), the rest, and the receiving footnote when someone shares with
    /// this account, under "More".
    public static func sharingFootnote(receives: Bool, platform: DevicePlatform) -> SettingsFootnoteSplit {
        let base = split(SharingCopy.footnote, sentences: platform == .mac ? 3 : 2)
        guard receives else { return base }
        let more = [base.more, SharingCopy.receivingFootnote].compactMap { $0 }.joined(separator: "\n\n")
        return SettingsFootnoteSplit(text: base.text, more: more)
    }

    /// A person's disc initial ("Sam" → "S"); nil for an empty name (the disc then shows none).
    public static func initial(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return nil }
        return String(first).uppercased()
    }

    // MARK: Cutting a footnote

    /// `text` cut after its first `sentences` sentences (a sentence ends with ". "); the rest, trimmed, is `more`.
    /// A text with no more sentences than that is whole, with `more` nil.
    public static func split(_ text: String, sentences: Int) -> SettingsFootnoteSplit {
        guard sentences > 0 else { return SettingsFootnoteSplit(text: text) }
        var count = 0
        var searchStart = text.startIndex
        while let range = text.range(of: ". ", range: searchStart..<text.endIndex) {
            count += 1
            if count == sentences {
                let head = String(text[text.startIndex..<text.index(after: range.lowerBound)])
                let tail = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return SettingsFootnoteSplit(text: head, more: tail.isEmpty ? nil : tail)
            }
            searchStart = range.upperBound
        }
        return SettingsFootnoteSplit(text: text)
    }
}

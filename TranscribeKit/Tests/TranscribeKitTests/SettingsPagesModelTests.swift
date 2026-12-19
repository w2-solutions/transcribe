import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The redesigned Settings pages' small decisions (`settings-redesign.md` "As built (tranche 2.10)"): page titles,
/// symbols, which rows the root shows, the speech model lines, the footnotes cut with "More" and the models scope.
@Suite("SettingsPagesModel")
struct SettingsPagesModelTests {
    @Test func everyIPhonePageHasItsBoardTitle() {
        #expect(SettingsPagesModel.title(.icloud) == "iCloud")
        #expect(SettingsPagesModel.title(.sharing) == "Sharing")
        #expect(SettingsPagesModel.title(.alwaysOn) == "Always-on")
        #expect(SettingsPagesModel.title(.recording) == "Recording")
        #expect(SettingsPagesModel.title(.summaries) == "Summaries & Models")
        #expect(SettingsPagesModel.title(.general) == "General")
        #expect(SettingsPagesModel.title(.about) == "About")
        #expect(SettingsPagesModel.title(.troubleshooting) == "Troubleshooting")
        #expect(SettingsPagesModel.title(.models) == "Models")
        #expect(SettingsPagesModel.title(.summaryInstructions) == "Summary instructions")
    }

    @Test func theMacOnlyPanesAreNoIPhonePage() {
        #expect(SettingsPagesModel.title(.shortcuts) == nil)
        #expect(SettingsPagesModel.title(.claude) == nil)
        #expect(SettingsPagesModel.title(.updates) == nil)
    }

    @Test func everyAreaOfTheRootHasAPage() {
        // Each row the iPhone root shows opens a page the new root has.
        let input = SettingsOverview.Input(platform: .iPhone, appVersion: "0.8.0", build: "412")
        for row in SettingsOverview.rows(input) {
            #expect(SettingsPagesModel.title(row.area.page) != nil, "\(row.area)")
        }
    }

    @Test func theDeviceSymbolFollowsThePlatform() {
        #expect(SettingsPagesModel.symbol(.device, platform: .iPhone) == "iphone")
        #expect(SettingsPagesModel.symbol(.device, platform: .iPad) == "ipad")
        #expect(SettingsPagesModel.symbol(.device, platform: .mac) == "laptopcomputer")
        #expect(SettingsPagesModel.symbol(.icloud, platform: .iPhone) == "icloud")
        // Every area has a symbol.
        for area in SettingsArea.allCases {
            #expect(!SettingsPagesModel.symbol(area, platform: .iPhone).isEmpty)
        }
    }

    @Test func theRootHidesICloudAndSharingWhereThisBuildHasNone() {
        let rows = SettingsOverview.rows(SettingsOverview.Input(platform: .iPhone, appVersion: "0.8.0"))
        let all = SettingsPagesModel.shownRows(rows, hasSync: true, hasSharing: true).map(\.area)
        #expect(all == [.device, .icloud, .sharing, .alwaysOn, .recording, .models, .summaries, .general, .about])
        let noSync = SettingsPagesModel.shownRows(rows, hasSync: false, hasSharing: true).map(\.area)
        #expect(noSync == [.device, .sharing, .alwaysOn, .recording, .models, .summaries, .general, .about])
        let neither = SettingsPagesModel.shownRows(rows, hasSync: false, hasSharing: false).map(\.area)
        #expect(neither == [.device, .alwaysOn, .recording, .models, .summaries, .general, .about])
    }

    /// Board P-Set-Root: the root's rows by job. Models is a row inside Summaries & Models, not on the root.
    @Test func theRootsGroupsByJob() {
        let rows = SettingsOverview.rows(SettingsOverview.Input(platform: .iPhone, appVersion: "0.15.0"))
        let groups = SettingsPagesModel.phoneGroups(SettingsPagesModel.shownRows(rows, hasSync: true, hasSharing: true))
        #expect(groups.map(\.heading) == ["Record", "After recording", "Your data", "App"])
        #expect(groups.map { $0.rows.map(\.area) } == [[.recording, .alwaysOn], [.summaries], [.icloud, .sharing],
                                                        [.general, .about]])
        #expect(groups.map { $0.rows.map(\.title) } == [["Recording", "Always-on"], ["Summaries & Models"],
                                                         ["iCloud", "Sharing"], ["General", "About"]])
        #expect(!groups.flatMap(\.rows).contains { $0.area == .models || $0.area == .device })
        // A build without sync or sharing loses the whole "Your data" group; one without sync keeps Sharing.
        let neither = SettingsPagesModel.phoneGroups(SettingsPagesModel.shownRows(rows, hasSync: false, hasSharing: false))
        #expect(neither.map(\.heading) == ["Record", "After recording", "App"])
        let noSync = SettingsPagesModel.phoneGroups(SettingsPagesModel.shownRows(rows, hasSync: false, hasSharing: true))
        #expect(noSync.map { $0.rows.map(\.area) } == [[.recording, .alwaysOn], [.summaries], [.sharing], [.general, .about]])
        #expect(SettingsPagesModel.phoneGroups([]).isEmpty)
        // Every grouped row opens a page the iPhone has.
        for row in groups.flatMap(\.rows) { #expect(SettingsPagesModel.title(row.area.page) != nil, "\(row.area)") }
    }

    @Test func speechModelStatesAsTheBoardWritesThem() {
        #expect(SettingsPagesModel.speechModelState(.ready) == "Included · Ready")
        #expect(SettingsPagesModel.speechModelState(.gettingReady(percent: 60)) == "Getting ready · 60%")
        #expect(SettingsPagesModel.speechModelState(.gettingReady(percent: 140)) == "Getting ready · 100%")
        #expect(SettingsPagesModel.speechModelState(.gettingReady(percent: nil)) == "Getting ready")
        #expect(SettingsPagesModel.speechModelState(.failed) == "Couldn't load")
    }

    @Test func theIPhoneNeverSaysNothingIsDownloaded() {
        let phone = SettingsPagesModel.speechModelsFootnote(platform: .iPhone)
        #expect(phone == "These come with Transcribe from the App Store. Speech and speakers are processed on this iPhone, even offline.")
        #expect(!phone.contains("Nothing is downloaded"))
        #expect(SettingsPagesModel.speechModelsFootnote(platform: .iPad).contains("on this iPad"))
        #expect(SettingsPagesModel.speechModelsFootnote(platform: .mac).hasSuffix("Nothing is downloaded."))
    }

    @Test func tagIconsFootnotePerPlatform() {
        #expect(SettingsPagesModel.tagIconsFootnote(platform: .iPhone)
                == "Emoji or Symbols. Symbols draws each tag’s emoji as a matching symbol; the tag’s name keeps its emoji. This iPhone only.")
        let mac = SettingsPagesModel.tagIconsFootnote(platform: .mac)
        #expect(mac.contains("in lists, menus and the tag picker") && mac.hasSuffix("This Mac only."))
        #expect(!mac.contains("sidebar"))
    }

    @Test func theModelsScopeSaysWhoseListItIs() {
        #expect(SettingsPagesModel.modelsScope(syncOn: true, platform: .iPhone) == "All your devices")
        #expect(SettingsPagesModel.modelsScope(syncOn: false, platform: .iPhone) == "This iPhone")
        #expect(SettingsPagesModel.modelsScope(syncOn: false, platform: .mac) == "This Mac")
    }

    @Test func splitCutsAfterTheGivenSentences() {
        let text = "One. Two (\"Is this Karan?\") stays. Three."
        #expect(SettingsPagesModel.split(text, sentences: 1)
                == SettingsFootnoteSplit(text: "One.", more: "Two (\"Is this Karan?\") stays. Three."))
        #expect(SettingsPagesModel.split(text, sentences: 2)
                == SettingsFootnoteSplit(text: "One. Two (\"Is this Karan?\") stays.", more: "Three."))
        // No more sentences than asked: whole, nothing under More.
        #expect(SettingsPagesModel.split(text, sentences: 3) == SettingsFootnoteSplit(text: text))
        #expect(SettingsPagesModel.split("Just one.", sentences: 1) == SettingsFootnoteSplit(text: "Just one."))
        #expect(SettingsPagesModel.split(text, sentences: 0) == SettingsFootnoteSplit(text: text))
    }

    @Test func theICloudFootnoteMatchesTheBoard() {
        let split = SettingsPagesModel.iCloudFootnote(SyncCopy.explanation(audio: true, platform: .iPhone))
        #expect(split.text == "Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud. Audio moves on Wi-Fi as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage.")
        #expect(split.more?.hasPrefix("This iPhone downloads the last 30 days") == true)
    }

    @Test func theSharingFootnoteMatchesTheBoards() {
        let phone = SettingsPagesModel.sharingFootnote(receives: false, platform: .iPhone)
        #expect(phone.text == "Each person gets a copy of what you share, on their own devices, through iCloud. Voices are never shared; speaker names go as text.")
        #expect(phone.more?.hasPrefix("Shared audio is kept once in your iCloud") == true)
        #expect(phone.more?.contains(SharingCopy.receivingFootnote) == false)
        let mac = SettingsPagesModel.sharingFootnote(receives: false, platform: .mac)
        #expect(mac.text.hasSuffix("Shared audio is kept once in your iCloud, even when Sync audio is off."))
        let receiving = SettingsPagesModel.sharingFootnote(receives: true, platform: .iPhone)
        #expect(receiving.text == phone.text)
        #expect(receiving.more?.hasSuffix(SharingCopy.receivingFootnote) == true)
    }

    @Test func theSummariesFootnoteKeepsItsFirstSentence() {
        let split = SettingsPagesModel.summariesFootnote(SummaryCopy.listFootnote)
        #expect(split.text == "Summaries and titles are made by the first ready model in Settings → Models.")
        #expect(split.more?.hasPrefix("A model server on your Mac") == true)
    }

    @Test func aPersonsInitial() {
        #expect(SettingsPagesModel.initial("Sam") == "S")
        #expect(SettingsPagesModel.initial("  priya ") == "P")
        #expect(SettingsPagesModel.initial("") == nil)
        #expect(SettingsPagesModel.initial("   ") == nil)
    }
}

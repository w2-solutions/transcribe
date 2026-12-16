import Foundation
import Testing
@testable import TranscribeKit

// The iPhone home's small decisions (`HomeScreenModel.swift`, tranche 2.1; `home-timeline.md` "Screens as built"):
// the switcher's choice as a scope, the fallback to All, the ⋯ menu, Always-On Listening…, and each tab's own path.
@Suite("HomeScreenModel")
struct HomeScreenModelTests {
    static let work = SpaceItem(id: UUID(), name: "Work", order: 0)
    static let personal = SpaceItem(id: UUID(), name: "Personal", order: 1)
    static let spaces = [work, personal]

    // MARK: Place

    @Test func noSelectionIsAll() {
        #expect(HomeScreen.place(selected: nil, spaces: Self.spaces) == HomePlace(scope: .all))
    }

    @Test func aSpaceIsItsScopeWithItsName() {
        let place = HomeScreen.place(selected: Self.work.id, spaces: Self.spaces)
        #expect(place.scope == .space(Self.work.id))
        #expect(place.spaceName == "Work")
    }

    @Test func aSpaceThatIsGoneReadsAsAll() {
        #expect(HomeScreen.place(selected: UUID(), spaces: Self.spaces) == HomePlace(scope: .all))
        #expect(HomeScreen.place(selected: Self.work.id, spaces: []) == HomePlace(scope: .all))
    }

    @Test func theStoredChoiceFallsBackToAllOnlyWhenItsSpaceIsGone() {
        // Nothing to write: All, or a space that is here.
        #expect(HomeScreen.fallbackSelection(nil, spaces: Self.spaces) == nil)
        #expect(HomeScreen.fallbackSelection(Self.personal.id, spaces: Self.spaces) == nil)
        // A gone space: write nil (All).
        let gone = HomeScreen.fallbackSelection(UUID(), spaces: Self.spaces)
        #expect(gone != nil)
        #expect(gone! == nil)
    }

    // MARK: The ⋯ menu

    @Test func whoseIsOfferedUnderAllOnly() {
        #expect(HomeScreen.offersWhose(.all))
        #expect(!HomeScreen.offersWhose(.space(UUID())))
        #expect(!HomeScreen.offersWhose(.noSpace))
    }

    @Test func theMenuInOrder() {
        #expect(HomeScreen.moreItems(scope: .all, alwaysOn: .askConsent)
                == [.importAudio, .alwaysOn, .manageSpaces, .manageTags, .groupBy, .whose])
        #expect(HomeScreen.moreItems(scope: .space(UUID()), alwaysOn: nil)
                == [.importAudio, .manageSpaces, .manageTags, .groupBy])
    }

    @Test func theMenuTitlesAreTheRuleFiles() {
        #expect(HomeScreen.MoreItem.importAudio.title == "Import Audio File…")
        #expect(HomeScreen.MoreItem.alwaysOn.title == "Always-On Listening…")
        #expect(HomeScreen.MoreItem.manageSpaces.title == "Manage Spaces…")
        #expect(HomeScreen.MoreItem.manageTags.title == "Manage Tags…")
    }

    @Test func alwaysOnOpensThePanelWhenOnElseConsentOrTurnsOn() {
        #expect(HomeScreen.alwaysOnAction(isOn: true, consentShown: false, mayChangeSetting: false,
                                          isUnavailable: true) == .openPanel)
        #expect(HomeScreen.alwaysOnAction(isOn: false, consentShown: false, mayChangeSetting: true,
                                          isUnavailable: false) == .askConsent)
        #expect(HomeScreen.alwaysOnAction(isOn: false, consentShown: true, mayChangeSetting: true,
                                          isUnavailable: false) == .turnOnAndOpenPanel)
    }

    @Test func alwaysOnIsLeftOutWhenItCannotRunHere() {
        #expect(HomeScreen.alwaysOnAction(isOn: false, consentShown: true, mayChangeSetting: false,
                                          isUnavailable: false) == nil)
        #expect(HomeScreen.alwaysOnAction(isOn: false, consentShown: true, mayChangeSetting: true,
                                          isUnavailable: true) == nil)
    }

    // MARK: Tab paths

    enum Tab: Hashable { case recordings, people, search }

    @Test func eachTabKeepsItsOwnPath() {
        var paths = TabPaths<Tab, String>()
        // Recordings shows a transcript; People is new.
        #expect(paths.select(.people, from: .recordings, current: ["transcript"]) == [])
        // People shows a person; back to Recordings gives the transcript again.
        #expect(paths.select(.recordings, from: .people, current: ["person"]) == ["transcript"])
        #expect(paths.path(for: .people) == ["person"])
        #expect(paths.select(.people, from: .recordings, current: ["transcript"]) == ["person"])
    }

    @Test func choosingTheTabOnScreenPopsItToItsRoot() {
        var paths = TabPaths<Tab, String>()
        #expect(paths.select(.recordings, from: .recordings, current: ["transcript", "person"]) == [])
        #expect(paths.path(for: .recordings) == [])
    }
}

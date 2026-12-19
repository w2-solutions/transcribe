import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac window's shell: the sidebar's rows, its pinned Now area, and what fits the window.
@Suite("MacSidebarModel")
struct MacSidebarModelTests {
    static func make(pane: MacHomePane = .recordings, shared: Bool = false, recordings: Int = 18, copies: Int = 3,
                     senders: Bool = true, spaces: Int = 2) -> MacSidebarModel {
        MacSidebarModel.make(pane: pane, whoseIsShared: shared, recordings: recordings, sharedCopies: copies,
                             hasSenders: senders, spaces: spaces)
    }

    @Test func theBoardsLibrary() {
        let model = Self.make()
        #expect(model.library.map(\.item) == [.recordings, .sharedWithMe, .people])
        #expect(model.library.map(\.title) == ["Recordings", "Shared with Me", "People"])
        #expect(model.library.map(\.count) == [18, 3, nil])
        #expect(model.library.map(\.isSelected) == [true, false, false])
        #expect(model.library.map(\.id) == model.library.map(\.item))
        #expect(Set(model.library.map(\.systemImage)).count == 3)
        #expect(model.showsSpaces)
        #expect(MacSidebarModel.libraryHeading == "Library" && MacSidebarModel.spacesHeading == "Spaces")
    }

    @Test func sharedWithMeShowsOnlyWhileSomeoneShares() {
        #expect(Self.make(senders: false).library.map(\.item) == [.recordings, .people])
        let selected = Self.make(shared: true)
        #expect(selected.library.map(\.isSelected) == [false, true, false])
        // The filter is still on after the last sender left: the row stays while it is the selection.
        let left = Self.make(shared: true, copies: 0, senders: false)
        #expect(left.library.map(\.item) == [.recordings, .sharedWithMe, .people])
        #expect(left.library.map(\.isSelected) == [false, true, false])
        #expect(left.library[1].count == nil)
    }

    @Test func peopleSelectedAndZeroCountsShowNone() {
        let people = Self.make(pane: .people, shared: true, recordings: 0, copies: 0)
        #expect(people.library.map(\.isSelected) == [false, false, true], "the filter only counts on Recordings")
        #expect(people.library.map(\.count) == [nil, nil, nil])
    }

    @Test func spacesHideOnDayOneOnly() {
        #expect(!Self.make(recordings: 0, senders: false, spaces: 0).showsSpaces)
        #expect(Self.make(recordings: 1, spaces: 0).showsSpaces)
        #expect(Self.make(recordings: 0, spaces: 1).showsSpaces)
    }

    // MARK: The Now area

    @Test func theNowArea() {
        let empty = MacSidebarNow.make(card: NowCard(), alwaysOnOffered: true, placeLine: "On-device. Nothing is uploaded.",
                                       placeIsProblem: false)
        #expect(!empty.showsCard)
        #expect(empty.alwaysOnOffer == "Always-on · Off")
        #expect(empty.placeLine == "On-device. Nothing is uploaded." && !empty.placeIsProblem)
        #expect(MacSidebarNow.turnOn == "Turn On" && MacSidebarNow.heading == "Now")

        let notOffered = MacSidebarNow.make(card: NowCard(), alwaysOnOffered: false, placeLine: "x", placeIsProblem: true)
        #expect(notOffered.alwaysOnOffer == nil && notOffered.placeIsProblem)
    }

    @Test func noOfferWhileTheCardIsAlwaysOns() {
        func offer(_ state: NowCardState?) -> String? {
            MacSidebarNow.make(card: NowCard(main: state), alwaysOnOffered: true, placeLine: "", placeIsProblem: false)
                .alwaysOnOffer
        }
        #expect(offer(.listening(minutes: 48, saves: [])) == nil)
        #expect(offer(.keepGoing(keptSeconds: 600)) == nil)
        #expect(offer(.alwaysOnPaused(reason: "Paused · Low Power Mode")) == nil)
        #expect(offer(.recording(elapsed: 724, alwaysOnPaused: true, paused: false, sources: .both)) == nil)
        #expect(offer(.recording(elapsed: 724, alwaysOnPaused: false, paused: false, sources: .both)) == "Always-on · Off")
        #expect(offer(.settingUp(progress: 0.34)) == "Always-on · Off")
        #expect(offer(.importing) == "Always-on · Off")
        let recording = MacSidebarNow.make(card: NowCard(main: .importing), alwaysOnOffered: false, placeLine: "",
                                           placeIsProblem: false)
        #expect(recording.showsCard)
        let notice = MacSidebarNow.make(card: NowCard(notice: .syncPaused), alwaysOnOffered: true, placeLine: "",
                                        placeIsProblem: true)
        #expect(notice.showsCard && notice.alwaysOnOffer == "Always-on · Off")
    }

    // MARK: What fits

    @Test func theConstants() {
        #expect(MacHomeLayout.minWindow == CGSize(width: 700, height: 520))
        #expect(MacHomeLayout.sidebarWidth == 212 && MacHomeLayout.inspectorWidth == 280)
        #expect(MacHomeLayout.listMin == 260 && MacHomeLayout.paneMin == 400)
    }

    @Test @MainActor func aNarrowWindowDropsTheInspectorThenTheSidebar() {
        typealias Fit = MacHomeLayout.Fit
        func fit(_ width: CGFloat, list: CGFloat = 260, sidebar: Bool = true, inspector: Bool = true) -> Fit {
            MacHomeLayout.fit(windowWidth: width, listWidth: list, wantsSidebar: sidebar, wantsInspector: inspector)
        }
        // 212 + 260 + 400 + 280 = 1152.
        #expect(fit(1_280) == Fit(showsSidebar: true, showsInspector: true))
        #expect(fit(1_152) == Fit(showsSidebar: true, showsInspector: true))
        #expect(fit(1_151) == Fit(showsSidebar: true, showsInspector: false))
        // 212 + 260 + 400 = 872.
        #expect(fit(872) == Fit(showsSidebar: true, showsInspector: false))
        #expect(fit(871) == Fit(showsSidebar: false, showsInspector: false))
        #expect(fit(700) == Fit(showsSidebar: false, showsInspector: false), "the smallest window")
        // The default window with the default list width (320): everything shows.
        #expect(fit(1_280, list: AppSettings.macListWidthDefault) == Fit(showsSidebar: true, showsInspector: true))
        // Nothing shows that is not wanted.
        #expect(fit(2_000, sidebar: false, inspector: false) == Fit(showsSidebar: false, showsInspector: false))
        #expect(fit(2_000, inspector: false) == Fit(showsSidebar: true, showsInspector: false))
        // A hidden sidebar leaves its room to the inspector: 260 + 400 + 280 = 940.
        #expect(fit(940, sidebar: false) == Fit(showsSidebar: false, showsInspector: true))
        #expect(fit(939, sidebar: false) == Fit(showsSidebar: false, showsInspector: false))
        // A list narrower than its minimum counts as the minimum.
        #expect(fit(872, list: 100) == fit(872))
    }

    @Test func theListGivesWayToThePane() {
        let narrow = MacHomeLayout.Fit(showsSidebar: false, showsInspector: false)
        #expect(MacHomeLayout.listWidth(windowWidth: 700, listWidth: 352, fit: narrow) == 300, "700 - 400")
        #expect(MacHomeLayout.listWidth(windowWidth: 600, listWidth: 352, fit: narrow) == 260, "never under the minimum")
        let full = MacHomeLayout.Fit(showsSidebar: true, showsInspector: true)
        #expect(MacHomeLayout.listWidth(windowWidth: 1_280, listWidth: 352, fit: full) == 352)
        #expect(MacHomeLayout.listWidth(windowWidth: 1_280, listWidth: 600, fit: full) == 388, "1280 - 212 - 280 - 400")
        #expect(MacHomeLayout.listWidth(windowWidth: 1_280, listWidth: 100, fit: full) == 260)
    }
}

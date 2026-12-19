import Foundation
import TranscribeCore

// The Mac window's shell (glass build of 2026-12-19; boards Main, M-FirstLaunch, M-Spaces): what the sidebar lists,
// what its pinned Now area shows, and which of the sidebar and the inspector fit the window. Pure; `MacHomeSidebar`,
// `MacSidebarNowArea` and `MacHomeView` only draw what these return.

/// A row of the sidebar's Library list. Shared with Me is Recordings filtered to what others share (`SearchWhose
/// .sharedWithMe`), so it is a row of its own without being a pane.
public enum MacSidebarItem: Hashable, Sendable { case recordings, sharedWithMe, people }

public struct MacSidebarModel: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var item: MacSidebarItem
        public var title: String
        public var systemImage: String
        /// The count at the row's trailing edge; nil shows none.
        public var count: Int?
        public var isSelected: Bool
        public var id: MacSidebarItem { item }

        public init(item: MacSidebarItem, title: String, systemImage: String, count: Int? = nil,
                    isSelected: Bool = false) {
            self.item = item; self.title = title; self.systemImage = systemImage; self.count = count
            self.isSelected = isSelected
        }
    }

    /// Recordings always; "Shared with Me" only while someone shares with this account; People always.
    public var library: [Row]
    /// false while the library is empty and no space exists (day one); else the sidebar shows the Spaces heading,
    /// each space, No Space (by today's rule) and New Space.
    public var showsSpaces: Bool

    public init(library: [Row], showsSpaces: Bool) {
        self.library = library; self.showsSpaces = showsSpaces
    }

    public static let libraryHeading = "Library"
    public static let spacesHeading = "Spaces"
    public static let sharedWithMeTitle = "Shared with Me"

    /// - Parameters:
    ///   - pane: the Mac home's pane (`MacHomeState.pane`).
    ///   - whoseIsShared: Recordings is filtered to Shared with me (the query holds `.whose(.sharedWithMe)`).
    ///   - recordings: the user's own recordings; 0 shows no count.
    ///   - sharedCopies: the copies others share with this account; 0 shows no count.
    ///   - hasSenders: someone shares with this account (`SharedWithMeCoordinator.hasSenders`).
    ///   - spaces: how many spaces exist.
    public static func make(pane: MacHomePane, whoseIsShared: Bool, recordings: Int, sharedCopies: Int,
                            hasSenders: Bool, spaces: Int) -> MacSidebarModel {
        let onRecordings = pane == .recordings
        // The row stays while it is the one selected, so a sender leaving never leaves the list with no selection.
        let showsShared = hasSenders || (onRecordings && whoseIsShared)
        var rows: [Row] = [
            Row(item: .recordings, title: MacHomePane.recordings.title, systemImage: "waveform",
                count: recordings > 0 ? recordings : nil, isSelected: onRecordings && !whoseIsShared),
        ]
        if showsShared {
            rows.append(Row(item: .sharedWithMe, title: sharedWithMeTitle, systemImage: "person.crop.circle.badge.checkmark",
                            count: sharedCopies > 0 ? sharedCopies : nil, isSelected: onRecordings && whoseIsShared))
        }
        rows.append(Row(item: .people, title: MacHomePane.people.title, systemImage: "person.2",
                        isSelected: pane == .people))
        return MacSidebarModel(library: rows, showsSpaces: recordings > 0 || spaces > 0)
    }
}

/// The pinned Now area under the sidebar's lists.
public struct MacSidebarNow: Equatable, Sendable {
    /// The Now card has something to show: the view draws `NowCardView()`.
    public var showsCard: Bool
    /// "Always-on · Off" with a Turn On button, when always-on is offered here and the card's main state is not an
    /// always-on one; nil shows no offer.
    public var alwaysOnOffer: String?
    /// The place line ("On-device. Nothing is uploaded."; `SyncCopy.footer`).
    public var placeLine: String
    /// The place line is a problem (amber): sync is paused.
    public var placeIsProblem: Bool

    public init(showsCard: Bool, alwaysOnOffer: String?, placeLine: String, placeIsProblem: Bool) {
        self.showsCard = showsCard; self.alwaysOnOffer = alwaysOnOffer; self.placeLine = placeLine
        self.placeIsProblem = placeIsProblem
    }

    public static let heading = "Now"
    public static let alwaysOnOff = "Always-on · Off"
    public static let turnOn = "Turn On"

    /// - Parameters:
    ///   - card: the resolved Now card (`NowCard.resolve`).
    ///   - alwaysOnOffered: always-on is off and can be turned on here (`AlwaysOnMenuItem.isOffered`).
    ///   - placeLine: `SyncCopy.footer(status, copy:)`.
    ///   - placeIsProblem: the sync status is a pause.
    public static func make(card: NowCard, alwaysOnOffered: Bool, placeLine: String,
                            placeIsProblem: Bool) -> MacSidebarNow {
        let offer: String? = alwaysOnOffered && !isAlwaysOn(card.main) ? alwaysOnOff : nil
        return MacSidebarNow(showsCard: !card.isEmpty, alwaysOnOffer: offer, placeLine: placeLine,
                             placeIsProblem: placeIsProblem)
    }

    /// The card's main state is always-on's own (listening, Keep going, paused), or a recording that paused it.
    static func isAlwaysOn(_ state: NowCardState?) -> Bool {
        switch state {
        case .keepGoing?, .listening?, .alwaysOnPaused?: true
        case .recording(_, let alwaysOnPaused, _, _)?: alwaysOnPaused
        case .settingUp?, .setupFailed?, .importing?, nil: false
        }
    }
}

/// What fits the Mac window, so it works down to 700 pt wide.
public enum MacHomeLayout {
    public static let minWindow = CGSize(width: 700, height: 520)
    public static let sidebarWidth: CGFloat = 212
    public static let inspectorWidth: CGFloat = 280
    public static let listMin: CGFloat = 260
    public static let paneMin: CGFloat = 400

    public struct Fit: Equatable, Sendable {
        public var showsSidebar: Bool
        public var showsInspector: Bool

        public init(showsSidebar: Bool, showsInspector: Bool) {
            self.showsSidebar = showsSidebar; self.showsInspector = showsInspector
        }
    }

    /// Which of the sidebar and the inspector show at `windowWidth`, beside a list `listWidth` wide (never counted
    /// under `listMin`) and a transcript pane at least `paneMin` wide. A narrow window drops the inspector first, then
    /// the sidebar; neither shows unless it is wanted. The inspector does not come back once the sidebar has to go.
    public static func fit(windowWidth: CGFloat, listWidth: CGFloat, wantsSidebar: Bool,
                           wantsInspector: Bool) -> Fit {
        let list = max(listWidth, listMin)
        let sidebar: CGFloat = wantsSidebar ? sidebarWidth : 0
        let base = sidebar + list + paneMin
        if wantsInspector, base + inspectorWidth <= windowWidth {
            return Fit(showsSidebar: wantsSidebar, showsInspector: true)
        }
        if base <= windowWidth { return Fit(showsSidebar: wantsSidebar, showsInspector: false) }
        return Fit(showsSidebar: false, showsInspector: false)
    }

    /// The list's width to draw for `fit`: `listWidth`, cut so the pane keeps `paneMin`, and never under `listMin`.
    public static func listWidth(windowWidth: CGFloat, listWidth: CGFloat, fit: Fit) -> CGFloat {
        let taken = (fit.showsSidebar ? sidebarWidth : 0) + (fit.showsInspector ? inspectorWidth : 0) + paneMin
        return max(listMin, min(max(listWidth, listMin), windowWidth - taken))
    }
}

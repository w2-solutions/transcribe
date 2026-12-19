import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Which of People's lists show (glass build of 2026-12-19; boards P-People and M-People; `iphone-glass.md`
/// "People"): everyone (every list, as before), only the people the user shares with, or only those who share with
/// them. Kept for the session by the screen that draws it, never stored. The control shows only while one of the two
/// sharing lists has someone in it (and never under a space, where the lists are not shown): with no sharing there is
/// nothing to choose between.
enum PeopleFilter: String, CaseIterable, Hashable {
    case everyone, sharingWith, sharedWithYou

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .sharingWith: "Sharing With"
        case .sharedWithYou: "Shared With You"
        }
    }

    /// The control is offered: someone is shared with, or someone shares with the user.
    static func isOffered(_ content: PeopleListModel.Content) -> Bool {
        !content.sharingWith.isEmpty || !content.sharedWithYou.isEmpty
    }

    /// The filter in force: `.everyone` whenever the control is not offered (the last person shared with went, a
    /// space was chosen), so a hidden control never hides a list.
    func resolved(for content: PeopleListModel.Content) -> PeopleFilter {
        PeopleFilter.isOffered(content) ? self : .everyone
    }

    var showsUnnamed: Bool { self == .everyone }
    var showsPeople: Bool { self == .everyone }
    var showsSharingWith: Bool { self != .sharedWithYou }
    var showsSharedWithYou: Bool { self != .sharingWith }

    /// The line a filter shows with nobody in it; nil for Everyone (People has its own empty line).
    func emptyText(_ content: PeopleListModel.Content) -> String? {
        switch self {
        case .everyone: nil
        case .sharingWith: content.sharingWith.isEmpty ? "You aren’t sharing with anyone yet." : nil
        case .sharedWithYou: content.sharedWithYou.isEmpty ? "Nobody shares recordings with you yet." : nil
        }
    }

    /// "Needs a name · 2" (the heading of the unnamed voices; "Unnamed voices · 2" until the glass build).
    static func needsNameHeading(_ total: Int) -> String { "Needs a name · \(total)" }

    /// "1 person", "4 people" (the People heading's count).
    static func peopleCount(_ n: Int) -> String { n == 1 ? "1 person" : "\(n) people" }
}

/// The Everyone | Sharing With | Shared With You control (the kit's segmented control, sharing the width).
struct PeopleFilterControl: View {
    @Binding var selection: PeopleFilter

    var body: some View {
        CompactSegmentedControl("Show", options: PeopleFilter.allCases, selection: $selection,
                                title: { $0.title }, size: .regular, fillsWidth: true, id: AX.People.filter,
                                optionID: { AX.People.filterOption($0.rawValue) }, valueText: { $0.rawValue })
    }
}

// People's test ids (redesign of 2026-12-16, `people.md`): the People list and a person's page.
extension AX {
    enum People {
        static let screen = "people.screen"
        /// The Unnamed voices heading button; value expanded | collapsed.
        static let unnamed = "people.unnamed"
        static func unnamedRow(_ i: Int) -> String { "people.unnamed.row.\(i)" }
        static func unnamedRowName(_ i: Int) -> String { "people.unnamed.row.\(i).name" }
        static func unnamedRowDiscard(_ i: Int) -> String { "people.unnamed.row.\(i).discard" }
        static let unnamedShowAll = "people.unnamed.showAll"
        static let voices = "people.voices"
        /// Value: the name.
        static func voice(_ i: Int) -> String { "people.voice.\(i)" }
        static func sharingWith(_ i: Int) -> String { "people.sharingWith.\(i)" }
        static func sharedWithYou(_ i: Int) -> String { "people.sharedWithYou.\(i)" }
        static let speakerSettings = "people.speakerSettings"
        static let discardToast = "people.discardToast"
        static let discardUndo = "people.discardUndo"
        /// The Mac's People section (`MacPeopleView`).
        static let macScreen = "mac.people"
    }

    /// A person's page (`PersonView`).
    enum Person {
        static let screen = "person.screen"
        static let edit = "person.edit"
        static let colour = "person.colour"
        static let name = "person.name"
        static let status = "person.status"
        static func space(_ i: Int) -> String { "person.space.\(i)" }
        static let addToSpace = "person.addToSpace"
        static let autoLabel = "person.autoLabel"
        static let samples = "person.samples"
        static func group(_ i: Int) -> String { "person.group.\(i)" }
        static func groupEdit(_ i: Int) -> String { "person.group.\(i).edit" }
        static func sample(_ i: Int) -> String { "person.sample.\(i)" }
        static let addSample = "person.addSample"
        static func appearsIn(_ i: Int) -> String { "person.appearsIn.\(i)" }
        static let showAll = "person.showAll"
        static let merge = "person.merge"
        static let forget = "person.forget"
    }
}

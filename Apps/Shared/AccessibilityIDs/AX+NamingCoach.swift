// Test ids of the naming coach (glass build of 2026-12-19, `naming-coach.md`): the one-time "Who’s speaking?" card,
// the Mac's naming popover, the payoff toast and the first auto-label line.
extension AX {
    enum NamingCoach {
        static let card = "namingCoach.card"
        static let title = "namingCoach.title"
        static let body = "namingCoach.body"
        /// iPhone: "Name Speaker 2".
        static let nameButton = "namingCoach.nameButton"
        static let notNow = "namingCoach.notNow"
        /// The play disc of a candidate's clip (0 is the first row).
        static func clip(_ i: Int) -> String { "namingCoach.clip.\(i)" }
        /// Mac: a candidate's name field.
        static func field(_ i: Int) -> String { "namingCoach.field.\(i)" }
        /// Mac: what the card says when a save fails.
        static let error = "namingCoach.error"
        /// The payoff toast after a naming save ("Priya · 14 turns labelled. …").
        static let payoffToast = "namingCoach.payoffToast"
        /// "Recognised Karan automatically."
        static let recognisedLine = "namingCoach.recognisedLine"
    }

    enum NamingPopover {
        static let popover = "namingPopover.popover"
        static let subtitle = "namingPopover.subtitle"
        static let clip = "namingPopover.clip"
        static let nameField = "namingPopover.nameField"
        static func suggestion(_ slug: String) -> String { "namingPopover.suggestion.\(slug)" }
        /// "⇥ Next": the next speaker that still needs a name.
        static let nextButton = "namingPopover.nextButton"
        static let moreButton = "namingPopover.moreButton"
        static let error = "namingPopover.error"
    }
}

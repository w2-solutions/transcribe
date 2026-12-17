// The Now card's test ids added by tranche 2.2 (`home-timeline.md` "As built (tranche 2.2)"). The card's own ids
// (`home.nowCard`, its buttons and notice) are in AX+Home.swift. Compiled into both apps and both UI test targets.
extension AX.NowCard {
    /// The card's two lines (`NowCardHeading`): label the title and the detail.
    static let heading = "home.nowCard.heading"
    /// The part of the card that opens something: the whole red recording card, the grey always-on card, Keep going's
    /// heading. Label the card's accessibility sentence.
    static let open = "home.nowCard.open"
    /// The setup sheet the setting-up card opens (`NowCardTarget.setupStatus`): the full setup card, with its
    /// `library.setup.*` ids and how many recordings wait.
    static let setupSheet = "home.nowCard.setupSheet"
}

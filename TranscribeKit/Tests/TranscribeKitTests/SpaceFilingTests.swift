import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Filing a new recording into a space (decision 2, `spaces.md` "Filing a new recording"): the pure rule.
@Suite("SpaceFiling")
struct SpaceFilingTests {
    static let work = UUID(), personal = UUID(), footy = UUID(), reno = UUID()
    static let karan = UUID(), priya = UUID(), mei = UUID(), sam = UUID(), liam = UUID()
    static let mac = "mac-device", phone = "phone-device"

    /// Work, Personal, Footy club, Renovation, in that order; Work's rules name the Mac.
    static func spaces(workDevices: [String] = [SpaceFilingTests.mac], personalDevices: [String] = [],
                       renoDevices: [String] = []) -> [SpaceItem] {
        [SpaceItem(id: work, name: "Work", order: 0, rules: SpaceRules(filingDeviceIDs: workDevices)),
         SpaceItem(id: personal, name: "Personal", order: 1, rules: SpaceRules(filingDeviceIDs: personalDevices)),
         SpaceItem(id: footy, name: "Footy club", order: 2),
         SpaceItem(id: reno, name: "Renovation", order: 3, rules: SpaceRules(filingDeviceIDs: renoDevices))]
    }

    static func named(_ id: UUID, _ seconds: Double, in spaces: Set<UUID>,
                      label: SpeakerLabelState = .named, discarded: Bool = false) -> SpaceFiling.Speaker {
        SpaceFiling.Speaker(profileID: id, label: label, isDiscarded: discarded, seconds: seconds, spaceIDs: spaces)
    }

    static func input(_ speakers: [SpaceFiling.Speaker], me: UUID? = nil, device: String = SpaceFilingTests.phone,
                      spaces: [SpaceItem] = SpaceFilingTests.spaces(), byHand: Bool = false, current: UUID? = nil,
                      trigger: SpaceFiling.Trigger = .ready, madeHere: Bool = true,
                      written: Bool = true) -> SpaceFiling.Input {
        SpaceFiling.Input(speakers: speakers, meProfileID: me, deviceID: device, spaces: spaces, spaceSetByHand: byHand,
                          currentSpaceID: current, trigger: trigger, madeOnThisDevice: madeHere,
                          spaceFieldsWritten: written)
    }

    // MARK: Left alone

    @Test func aSpaceSetByHandIsNeverChanged() {
        let skeleton = SpaceFiling.Input(speakers: [], meProfileID: nil, deviceID: "device", spaces: [],
                                         spaceSetByHand: true)
        #expect(SpaceFiling.decide(skeleton) == .unchanged)
        #expect(SpaceFiling.space(for: skeleton) == nil)
        // Even when Karan of Work spoke most and the device rule names this device.
        let i = Self.input([Self.named(Self.karan, 300, in: [Self.work])], device: Self.mac, byHand: true,
                           current: Self.personal)
        #expect(SpaceFiling.decide(i) == .unchanged)
    }

    @Test func aRecordingMadeOnAnotherDeviceIsNeverFiled() {
        let i = Self.input([Self.named(Self.karan, 300, in: [Self.work])], madeHere: false)
        #expect(SpaceFiling.decide(i) == .unchanged)
        #expect(SpaceFiling.decide(Self.input([], device: Self.mac, madeHere: false)) == .unchanged)
    }

    @Test func withNoSpacesNothingIsFiled() {
        #expect(SpaceFiling.decide(Self.input([Self.named(Self.karan, 300, in: [Self.work])], spaces: [])) == .unchanged)
    }

    @Test func aNamingNeverFilesARecordingFilingNeverRanOn() {
        let speakers = [Self.named(Self.karan, 300, in: [Self.work])]
        #expect(SpaceFiling.decide(Self.input(speakers, trigger: .naming, written: false)) == .unchanged)
        #expect(SpaceFiling.decide(Self.input(speakers, trigger: .naming, written: true))
                == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
        // `.ready` files whatever the fields held.
        #expect(SpaceFiling.decide(Self.input(speakers, trigger: .ready, written: false))
                == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    // MARK: The person rule

    @Test func theTopRecognisedPersonsOneSpaceWins() {
        // Site handover with Karan: filed in Work, because Karan is a Work person.
        let i = Self.input([Self.named(Self.karan, 200, in: [Self.work]),
                            Self.named(Self.sam, 120, in: [Self.reno])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
        #expect(SpaceFiling.space(for: i) == Self.work)
    }

    @Test func autoLabelledCountsAsRecognised() {
        let i = Self.input([Self.named(Self.sam, 200, in: [Self.reno], label: .autoLabelled),
                            Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.reno, reason: .person(profileID: Self.sam)))
    }

    @Test func suggestedAndUnnamedVoicesNeverCount() {
        let i = Self.input([Self.named(Self.sam, 500, in: [Self.reno], label: .suggested),
                            SpaceFiling.Speaker(profileID: nil, label: .unnamed, seconds: 600),
                            Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    @Test func aNamedSpeakerWithNoSavedVoiceNeverCounts() {
        // Named with Remember off: a name, no profile.
        let i = Self.input([SpaceFiling.Speaker(profileID: nil, label: .named, seconds: 500, spaceIDs: [Self.reno]),
                            Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.space(for: i) == Self.work)
    }

    @Test func discardedVoicesAreIgnored() {
        let i = Self.input([Self.named(Self.sam, 500, in: [Self.reno], discarded: true),
                            Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    @Test func theUsersOwnVoiceNeverCounts() {
        let i = Self.input([Self.named(Self.liam, 900, in: [Self.personal]),
                            Self.named(Self.karan, 100, in: [Self.work])], me: Self.liam)
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
        // "You" alone: nobody recognised, so the device rule (none for the phone) → unchanged.
        #expect(SpaceFiling.decide(Self.input([Self.named(Self.liam, 900, in: [Self.personal])], me: Self.liam))
                == .unchanged)
    }

    @Test func aPersonInNoSpaceIsNotACandidate() {
        let i = Self.input([Self.named(Self.mei, 900, in: []), Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.space(for: i) == Self.work)
    }

    @Test func unknownSpaceIDsAreIgnored() {
        let gone = UUID()
        // Sam's only space is not here (deleted, or a tag): he is no candidate.
        let i = Self.input([Self.named(Self.sam, 500, in: [gone]), Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
        // Karan in Work and an unknown space is in one space.
        let j = Self.input([Self.named(Self.karan, 100, in: [Self.work, gone])])
        #expect(SpaceFiling.decide(j) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    @Test func oneSpeakersSecondsAreAddedUpPerPerson() {
        // Karan was named on two speakers: 80 + 80 beats Sam's 120.
        let i = Self.input([Self.named(Self.karan, 80, in: [Self.work]), Self.named(Self.sam, 120, in: [Self.reno]),
                            Self.named(Self.karan, 80, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    @Test func theSpeakersOrderNeverMatters() {
        let a = [Self.named(Self.karan, 200, in: [Self.work]), Self.named(Self.sam, 120, in: [Self.reno])]
        #expect(SpaceFiling.decide(Self.input(a)) == SpaceFiling.decide(Self.input(a.reversed())))
    }

    // MARK: Ties

    @Test func aTieInWholeSecondsFallsToTheDeviceRule() {
        let speakers = [Self.named(Self.karan, 120.2, in: [Self.work]), Self.named(Self.sam, 119.8, in: [Self.reno])]
        // The phone: no device rule → unchanged.
        #expect(SpaceFiling.decide(Self.input(speakers)) == .unchanged)
        // The Mac: Work's rule names it.
        #expect(SpaceFiling.decide(Self.input(speakers, device: Self.mac))
                == .file(spaceID: Self.work, reason: .device(deviceID: Self.mac)))
        // The phone with Renovation's rule naming it.
        #expect(SpaceFiling.decide(Self.input(speakers, spaces: Self.spaces(renoDevices: [Self.phone])))
                == .file(spaceID: Self.reno, reason: .device(deviceID: Self.phone)))
    }

    @Test func aTieBetweenPeopleInTheSameSpacesIsNoTie() {
        let i = Self.input([Self.named(Self.karan, 120, in: [Self.work]), Self.named(Self.priya, 120, in: [Self.work])])
        #expect(SpaceFiling.space(for: i) == Self.work)
        if case .file(_, .person(let who)) = SpaceFiling.decide(i) {
            #expect(who == Self.karan || who == Self.priya)
        } else {
            Issue.record("expected the person rule")
        }
    }

    /// Three people speaking the same whole seconds, two of them in Work and one in Renovation, are a tie whatever
    /// their ids: the device rule decides. Before the fix only the second candidate (by profile id) was compared, so
    /// the Renovation person sorting third filed the recording in Work.
    @Test func aThreeWayTieIsATieWhateverTheProfileIDs() {
        let ids = [UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                   UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
                   UUID(uuidString: "00000000-0000-4000-8000-000000000003")!]
        // Every way of handing the Renovation membership to one of the three ids.
        for reno in ids.indices {
            let speakers = ids.indices.map { i in
                Self.named(ids[i], 120, in: i == reno ? [Self.reno] : [Self.work])
            }
            #expect(SpaceFiling.decide(Self.input(speakers)) == .unchanged, "Renovation person \(reno)")
            #expect(SpaceFiling.decide(Self.input(speakers, device: Self.mac))
                    == .file(spaceID: Self.work, reason: .device(deviceID: Self.mac)), "Renovation person \(reno)")
        }
        // A third person a whole second behind is no part of the tie.
        let close = [Self.named(ids[0], 121, in: [Self.work]), Self.named(ids[1], 121, in: [Self.work]),
                     Self.named(ids[2], 120, in: [Self.reno])]
        #expect(SpaceFiling.space(for: Self.input(close)) == Self.work)
    }

    @Test func overASecondApartIsNoTie() {
        let i = Self.input([Self.named(Self.karan, 121.6, in: [Self.work]), Self.named(Self.sam, 120.2, in: [Self.reno])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.karan)))
    }

    // MARK: A person in several spaces

    @Test func aPersonInSeveralSpacesGoesWhereTheOthersAre() {
        // Mei is in Work and Footy club; Karan (Work) also spoke, so Work scores 300 + 100, Footy club 300.
        let i = Self.input([Self.named(Self.mei, 300, in: [Self.work, Self.footy]),
                            Self.named(Self.karan, 100, in: [Self.work])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.work, reason: .person(profileID: Self.mei)))
        // With Sam of Footy club instead, Footy club wins.
        let j = Self.input([Self.named(Self.mei, 300, in: [Self.work, Self.footy]),
                            Self.named(Self.sam, 100, in: [Self.footy])])
        #expect(SpaceFiling.decide(j) == .file(spaceID: Self.footy, reason: .person(profileID: Self.mei)))
    }

    @Test func equalScoresAcrossTheTopPersonsSpacesFallToTheDeviceRule() {
        let speakers = [Self.named(Self.mei, 300, in: [Self.work, Self.footy])]
        #expect(SpaceFiling.decide(Self.input(speakers)) == .unchanged)
        #expect(SpaceFiling.decide(Self.input(speakers, device: Self.mac))
                == .file(spaceID: Self.work, reason: .device(deviceID: Self.mac)))
        // Equal whole seconds count as equal scores.
        let close = [Self.named(Self.mei, 300, in: [Self.work, Self.footy]), Self.named(Self.karan, 50.2, in: [Self.work]),
                     Self.named(Self.sam, 49.9, in: [Self.footy])]
        #expect(SpaceFiling.decide(Self.input(close)) == .unchanged)
    }

    @Test func onlyTheTopPersonsSpacesAreScored() {
        // Sam (Renovation) and Priya (Renovation) add up to more than anyone, but Mei spoke most: Work or Footy club.
        let i = Self.input([Self.named(Self.mei, 300, in: [Self.work, Self.footy]),
                            Self.named(Self.sam, 200, in: [Self.reno]), Self.named(Self.priya, 200, in: [Self.reno]),
                            Self.named(Self.karan, 10, in: [Self.footy])])
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.footy, reason: .person(profileID: Self.mei)))
    }

    // MARK: The device rule

    @Test func nobodyRecognisedFallsToTheDeviceRule() {
        let unnamed = [SpaceFiling.Speaker(profileID: nil, label: .unnamed, seconds: 600)]
        #expect(SpaceFiling.decide(Self.input(unnamed, device: Self.mac))
                == .file(spaceID: Self.work, reason: .device(deviceID: Self.mac)))
        #expect(SpaceFiling.decide(Self.input([], device: Self.mac))
                == .file(spaceID: Self.work, reason: .device(deviceID: Self.mac)))
    }

    @Test func severalDeviceRulesPickTheFirstInSpaceOrder() {
        let spaces = Self.spaces(workDevices: [], personalDevices: [Self.phone], renoDevices: [Self.phone])
        #expect(SpaceFiling.decide(Self.input([], spaces: spaces))
                == .file(spaceID: Self.personal, reason: .device(deviceID: Self.phone)))
        // Space order is the input's order.
        #expect(SpaceFiling.decide(Self.input([], spaces: spaces.reversed()))
                == .file(spaceID: Self.reno, reason: .device(deviceID: Self.phone)))
    }

    @Test func noDeviceRuleLeavesTheRecordingAsItIs() {
        #expect(SpaceFiling.decide(Self.input([])) == .unchanged)
        // A recording already in a space is never moved to no space.
        #expect(SpaceFiling.decide(Self.input([], current: Self.footy, trigger: .naming)) == .unchanged)
        // An empty device id never matches.
        #expect(SpaceFiling.decide(Self.input([], device: "", spaces: Self.spaces(workDevices: [""]))) == .unchanged)
    }

    @Test func aLaterNamingMovesTheRecordingToAnotherSpace() {
        let i = Self.input([Self.named(Self.sam, 200, in: [Self.reno])], device: Self.mac, current: Self.work,
                           trigger: .naming)
        #expect(SpaceFiling.decide(i) == .file(spaceID: Self.reno, reason: .person(profileID: Self.sam)))
    }

    // MARK: The reason line

    @Test func reasonLines() {
        let names = [Self.karan: "Karan", Self.sam: "Sam"]
        let karanSpoke = [Self.named(Self.karan, 200, in: [Self.work])]
        func line(_ i: SpaceFiling.Input) -> String {
            SpaceFiling.explain(i, personNames: names, deviceName: "MacBook Pro").line
        }
        #expect(line(Self.input(karanSpoke, current: Self.work)) == "Filed in Work, because Karan is a Work person.")
        // The person line also on a device that did not make the recording.
        #expect(line(Self.input(karanSpoke, current: Self.work, madeHere: false))
                == "Filed in Work, because Karan is a Work person.")
        #expect(line(Self.input([], device: Self.mac, current: Self.work))
                == "Filed in Work, because it was recorded on MacBook Pro.")
        #expect(line(Self.input(karanSpoke, byHand: true, current: Self.personal)) == "You put this in Personal.")
        #expect(line(Self.input(karanSpoke)) == "Not in a space. Choose one to file it.")
        #expect(line(Self.input(karanSpoke, current: UUID())) == "Not in a space. Choose one to file it.")
        // Filed on another device by its device rule.
        #expect(line(Self.input([], device: Self.mac, current: Self.work, madeHere: false)) == "In Work.")
        // Karan decides Work, but the recording is in Renovation (filed before the people changed).
        #expect(line(Self.input(karanSpoke, current: Self.reno)) == "In Renovation.")
    }

    @Test func theArticleFollowsTheSpaceName() {
        #expect(SpaceFiling.Explanation.person(space: "Office", person: "Karan").line
                == "Filed in Office, because Karan is an Office person.")
        #expect(SpaceFiling.Explanation.person(space: "Footy club", person: "Mei").line
                == "Filed in Footy club, because Mei is a Footy club person.")
    }
}

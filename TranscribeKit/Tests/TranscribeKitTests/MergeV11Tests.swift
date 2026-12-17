import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Merging two people carries the V11 links (`LibraryStore+MergeV11.swift`): the merged voice's contact goes to a
/// survivor without one, and the people you share with who were joined to the merged voice are joined to the survivor.
@Suite("Merge: V11 links")
@MainActor
struct MergeV11Tests {
    private func harness() throws -> WP3Harness {
        let h = try WP3Harness()
        try h.seed(.library)
        return h
    }

    @Test func theSurvivorTakesTheContactOnlyWhenItHasNone() throws {
        let h = try harness()
        defer { h.cleanup() }
        let liam = try h.store.profile(Seeds.ID.liam), karan = try h.store.profile(Seeds.ID.karan)
        karan.contactIdentifier = "contact-karan"
        try h.store.carryV11Links(from: karan, into: liam)
        #expect(liam.contactIdentifier == "contact-karan")

        liam.contactIdentifier = "contact-liam"
        karan.contactIdentifier = "contact-other"
        try h.store.carryV11Links(from: karan, into: liam)
        #expect(liam.contactIdentifier == "contact-liam")

        // Nothing to carry: the survivor keeps none.
        liam.contactIdentifier = nil
        karan.contactIdentifier = nil
        try h.store.carryV11Links(from: karan, into: liam)
        #expect(liam.contactIdentifier == nil)
    }

    @Test func peopleJoinedToTheMergedVoiceAreJoinedToTheSurvivor() throws {
        let h = try harness()
        defer { h.cleanup() }
        let liam = try h.store.profile(Seeds.ID.liam), karan = try h.store.profile(Seeds.ID.karan)
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let dana = try h.store.createPerson(label: "Dana", senderName: "Liam")
        let eve = try h.store.createPerson(label: "Eve", senderName: "Liam")
        let pat = try h.store.createPerson(label: "Pat", senderName: "Liam")
        try h.store.person(sam).linkedVoiceProfileID = Seeds.ID.karan
        try h.store.person(dana).linkedVoiceProfileID = Seeds.ID.liam
        try h.store.person(pat).linkedVoiceProfileID = Seeds.ID.karan
        try h.store.person(pat).linkedVoiceProfileID = nil      // unlinked after a link: `unlinkedVoice`
        try h.context.save()

        try h.store.carryV11Links(from: karan, into: liam)
        #expect(try h.store.person(sam).linkedVoiceProfileID == Seeds.ID.liam)
        #expect(try h.store.person(dana).linkedVoiceProfileID == Seeds.ID.liam)
        #expect(try h.store.person(eve).voiceProfileID == nil)
        #expect(try h.store.person(pat).voiceProfileID == SharePerson.unlinkedVoice)
    }

    /// Needs the workstream 1.6 hand-back's one-line change to `LibraryStore.mergeProfiles` (it calls
    /// `carryV11Links` before deleting the merged voice).
    @Test func mergeProfilesCarriesTheLinks() throws {
        let h = try harness()
        defer { h.cleanup() }
        let karan = try h.store.profile(Seeds.ID.karan)
        karan.contactIdentifier = "contact-karan"
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.person(sam).linkedVoiceProfileID = Seeds.ID.karan
        try h.context.save()

        try h.store.mergeProfiles(source: Seeds.ID.karan, into: Seeds.ID.liam)
        let liam = try h.store.profile(Seeds.ID.liam)
        #expect(liam.contactIdentifier == "contact-karan")
        #expect(try h.store.person(sam).linkedVoiceProfileID == Seeds.ID.liam)
    }
}

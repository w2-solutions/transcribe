import Foundation
import SwiftData
import TranscribeCore

// Spaces in the store (redesign of 2026-12-16, `spaces.md` "Store"): create, rename, reorder and delete a space (its
// recordings and people stay), set a recording's space, the people in a space and its rules. Every write queues the
// changed `Folder`, `Recording` and `VoiceProfile` records for sync as tag and recording writes do; nothing deletes a
// recording, a voice or audio. The requirements are in `LibraryStoring` ("Spaces").
//
// SKELETON (workstream 0.3): every method is a stub; tranche 1.3 implements them here (`SpacesStoreTests`).
public extension LibraryStore {
    /// See `LibraryStoring.createSpace(name:)`.
    @discardableResult
    func createSpace(name: String) throws -> UUID { throw StoreError.notImplemented("createSpace") }

    /// See `LibraryStoring.renameSpace(id:name:)`.
    func renameSpace(id: UUID, name: String) throws { throw StoreError.notImplemented("renameSpace") }

    /// See `LibraryStoring.reorderSpaces(_:)`.
    func reorderSpaces(_ ids: [UUID]) throws { throw StoreError.notImplemented("reorderSpaces") }

    /// See `LibraryStoring.deleteSpace(id:)`.
    func deleteSpace(id: UUID) throws { throw StoreError.notImplemented("deleteSpace") }

    /// See `LibraryStoring.setSpace(_:for:byHand:)`.
    func setSpace(_ spaceID: UUID?, for recordingID: UUID, byHand: Bool) throws {
        throw StoreError.notImplemented("setSpace")
    }

    /// See `LibraryStoring.setPeople(_:inSpace:)`.
    func setPeople(_ profileIDs: Set<UUID>, inSpace spaceID: UUID) throws {
        throw StoreError.notImplemented("setPeople(inSpace:)")
    }

    /// See `LibraryStoring.setRules(_:forSpace:)`.
    func setRules(_ rules: SpaceRules, forSpace spaceID: UUID) throws {
        throw StoreError.notImplemented("setRules(forSpace:)")
    }

    /// See `LibraryStoring.spaces()`.
    func spaces() throws -> [Tag] { [] }

    /// See `LibraryStoring.spaceCounts()`.
    func spaceCounts() throws -> [UUID: SpaceCounts] { [:] }

    /// See `LibraryStoring.noSpaceCount()`.
    func noSpaceCount() throws -> Int { 0 }
}

import Foundation
import SwiftData
import TranscribeCore
import TranscribeKit

// Moved out of the old Library (`LibraryView`) when the swap removed it (2026-12-16, tranche 3.1). Home's Delete and
// always-on's toast use it.

extension AppEnvironment {
    /// Deleting a recording: the player stops if it holds this recording's audio, processing is cancelled, then the
    /// row, its speakers and its audio go (`LibraryStoring.delete`). Always-on's toast Delete uses it too.
    func deleteRecording(_ id: UUID, audioFileName: String?) async throws {
        if let audioFileName, player.loadedURL == paths.audioURL(fileName: audioFileName) { player.stop() }
        await coordinator.cancel(id)
        try store.delete(id: id)
    }

    /// `deleteRecording(_:audioFileName:)`, reading the audio file's name from the store.
    func deleteRecording(_ id: UUID) async throws {
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let fileName = try? container.mainContext.fetch(descriptor).first?.audioFileName
        try await deleteRecording(id, audioFileName: fileName)
    }
}

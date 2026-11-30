import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A recording dragged inside Transcribe (exported in TranscribeMac's Info.plist, conforming to `public.data`).
    nonisolated static let transcribeRecording = UTType(exportedAs: "ai.w2solutions.transcribe.recording", conformingTo: .data)
}

/// A recording row being dragged (redesign §3.10). Inside Transcribe it is the recording's id: dropped on a sidebar
/// tag it gains that tag, on Favourites it becomes a favourite. Dropped into another app it is the transcript as text,
/// with speakers and times (`RecordingText.copy`), worked out when the drag starts.
nonisolated struct RecordingDragItem: Codable, Transferable, Sendable {
    let id: UUID
    /// The transcript with speakers and times, filled in when the drag starts; empty while there is none yet.
    var text: String = ""

    private enum CodingKeys: String, CodingKey { case id }

    init(id: UUID, text: String = "") {
        self.id = id
        self.text = text
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .transcribeRecording)
        ProxyRepresentation(exporting: \.text)
            .exportingCondition { !$0.text.isEmpty }
    }
}

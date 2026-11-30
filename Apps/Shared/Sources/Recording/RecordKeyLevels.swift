import TranscribeDesign
import TranscribeKit

/// The record key's and the live strip's bars read the recorder's levels through this, so only their own bars child
/// view observes `levels` (20 changes a second) and the Library and recording screens' bodies never do.
/// `TranscribeKit` does not depend on `TranscribeDesign`, so the conformance lives in the app.
extension RecorderController: @retroactive RecordKeyLevelSource {
    public var recordKeyLevels: [Float] { levels }
}

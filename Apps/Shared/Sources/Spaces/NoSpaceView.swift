import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "No space" (Manage Spaces' "Not in a space" row): the library's recordings in no space, newest first, a `spaceID`
/// that names no space here included (as `noSpaceCount()` counts them). A row opens the recording. The home timeline
/// has no "no space" selection yet (`AppSettings.selectedSpaceID` is a space or All), so the list is drawn here.
struct NoSpaceView: View {
    @Environment(Router.self) private var router
    @Environment(\.spacesInSheetStack) private var inSheet
    @Environment(\.closeSpacesSheet) private var closeSheet
    @Query private var folders: [Folder]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]

    var body: some View {
        let spaceIDs = Spaces.spaceIDs(folders)
        let list = recordings.filter { r in r.spaceID.map { !spaceIDs.contains($0) } ?? true }
        SpacesPage {
            ListCard {
                if list.isEmpty {
                    SpacesNoteRow(text: SpacesCopy.noSpaceEmpty, id: AX.Spaces.noSpaceEmpty)
                } else {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, recording in
                        SpaceRecordingRow(title: recording.displayTitle,
                                          line: SpaceDetailModel.recordingLine(createdAt: recording.createdAt,
                                                                               duration: recording.duration),
                                          id: AX.Spaces.noSpaceRow(i)) {
                            open(recording.id)
                        }
                    }
                }
            }
        }
        .navigationTitle(SpacesCopy.noSpace)
        .inlineNavigationTitle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Spaces.noSpacePage)
    }

    private func open(_ id: UUID) {
        if inSheet, let closeSheet {
            closeSheet()
            router.showTranscript(id, replacingPath: true)
        } else {
            router.showTranscript(id)
        }
    }
}

import SwiftData
import SwiftUI
import TranscribeDesign
import TranscribeKit

/// After sync (§8.6): one banner per name that two saved voices share (Merge… opens `VoiceMergeSheet` on the newer
/// voice), and "Update Transcribe on your other devices" while another device is on a different build. They were at
/// the top of the old Voices list (iPhone `VoicesView`, Mac `MacVoiceList`) until the swap (2026-12-16, tranche 3.1)
/// removed it; People shows them now, above its list (iPhone `PeopleView`, Mac `MacPeopleView`).
struct PeopleSyncBanners: View {
    /// Every saved voice (`DuplicateVoiceBanner.duplicates` compares their names).
    let profiles: [VoiceProfile]

    @Environment(AppEnvironment.self) private var env
    @State private var mergeRequest: PeopleMergeRequest?

    /// Whether anything shows (the callers leave the banners' row out otherwise).
    static func shows(profiles: [VoiceProfile], env: AppEnvironment) -> Bool {
        !DuplicateVoiceBanner.duplicates(profiles).isEmpty || env.sync?.otherDeviceNeedsUpdate == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(DuplicateVoiceBanner.duplicates(profiles), id: \.newer) { d in
                DuplicateVoiceBanner(name: d.name) { mergeRequest = PeopleMergeRequest(id: d.newer) }
            }
            if env.sync?.otherDeviceNeedsUpdate == true {
                UpdateOtherDevicesBanner()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $mergeRequest) { request in
            VoiceMergeSheet(profileID: request.id) { mergeRequest = nil }
                .sheetSizing(minWidth: 480, minHeight: 560)
        }
        // The voice to merge went (merged or deleted elsewhere): the sheet goes with it.
        .onChange(of: profiles.map(\.id)) { _, ids in
            if let id = mergeRequest?.id, !ids.contains(id) { mergeRequest = nil }
        }
    }
}

/// The voice a duplicate-name banner merges away.
private struct PeopleMergeRequest: Identifiable, Hashable { let id: UUID }

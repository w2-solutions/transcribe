import Foundation
import SwiftData
import SwiftUI
import TranscribeKit

/// Recordings and voices deleted while on screen (§8.4: sync applies another device's delete, or a delete elsewhere
/// on this device). Their screens and name sheets are dropped (`Router.dropGone`), and the player stops when the
/// audio it holds was deleted with its recording. A tag deleted before the Library could act on a request to show it
/// (`Router.libraryTagRequest`) drops the request. The Mac lists clear their own selection; the Library and the tag
/// picker drop a deleted tag themselves.
struct GoneModelObserver: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]
    @Query private var tags: [Tag]

    func body(content: Content) -> some View {
        content
            .onChange(of: recordings.map(\.id)) { old, new in
                let gone = GoneModels.removed(before: old, after: new)
                guard !gone.isEmpty else { return }
                router.dropGone(recordings: gone, profiles: [])
                if let url = env.player.loadedURL, !FileManager.default.fileExists(atPath: url.path) { env.player.stop() }
            }
            .onChange(of: profiles.map(\.id)) { old, new in
                router.dropGone(recordings: [], profiles: GoneModels.removed(before: old, after: new))
            }
            .onChange(of: tags.map(\.id)) { old, new in
                let gone = GoneModels.removed(before: old, after: new)
                if let id = router.libraryTagRequest, gone.contains(id) { router.libraryTagRequest = nil }
                if let id = router.voicesTagRequest, gone.contains(id) { router.voicesTagRequest = nil }
            }
    }
}

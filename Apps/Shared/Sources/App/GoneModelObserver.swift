import Combine
import Foundation
import SwiftData
import SwiftUI
import TranscribeKit

/// Recordings and voices deleted while on screen (§8.4: sync applies another device's delete, or a delete elsewhere
/// on this device). Their screens and name sheets are dropped (`Router.dropGone`), and the player stops when the
/// audio it holds was deleted with its recording. A tag deleted before the Library could act on a request to show it
/// (`Router.libraryTagRequest`) drops the request. The Mac lists clear their own selection; the Library and the tag
/// picker drop a deleted tag themselves.
///
/// After each save of the library's context it checks only what is on screen: the recordings and voices the path
/// shows, the name sheet's recording and the tag request, one counted fetch each (`GoneModels.missingRecordings`), plus
/// one count of the recordings for the player. Until 2026-12-17 it held `@Query`s of every recording, voice and tag,
/// so every save fetched them all and compared their ids (`home-scroll.md`).
struct GoneModelObserver: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    /// How many recordings the library held at the last save; nil before the first.
    @State private var recordingCount: Int?

    func body(content: Content) -> some View {
        content
            // The next turn of the main queue, after the views that read the save (as Search's and home's counters).
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: env.store.context)
                .receive(on: DispatchQueue.main)) { _ in check() }
            .onAppear {
                if recordingCount == nil { recordingCount = try? env.store.context.fetchCount(FetchDescriptor<Recording>()) }
            }
    }

    private func check() {
        let context = env.store.context
        var recordings: Set<UUID> = []
        var profiles: Set<UUID> = []
        for route in router.path {
            switch route {
            case .transcript(let id): recordings.insert(id)
            case .person(let id): profiles.insert(id)
            default: break
            }
        }
        if case .nameSpeaker(let ctx)? = router.sheet { recordings.insert(ctx.recordingID) }
        let goneRecordings = recordings.isEmpty ? [] : GoneModels.missingRecordings(recordings, in: context)
        let goneProfiles = profiles.isEmpty ? [] : GoneModels.missingProfiles(profiles, in: context)
        router.dropGone(recordings: goneRecordings, profiles: goneProfiles)
        if let id = router.libraryTagRequest, !GoneModels.missingTags([id], in: context).isEmpty {
            router.libraryTagRequest = nil
        }
        // A recording went: the player stops if the audio it holds went with it.
        let count = try? context.fetchCount(FetchDescriptor<Recording>())
        if let count, let before = recordingCount, count < before || !goneRecordings.isEmpty,
           let url = env.player.loadedURL, !FileManager.default.fileExists(atPath: url.path) {
            env.player.stop()
        }
        if let count { recordingCount = count }
    }
}

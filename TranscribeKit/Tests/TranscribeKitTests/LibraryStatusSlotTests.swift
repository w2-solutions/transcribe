import Foundation
import Testing
@testable import TranscribeKit

/// The Library's transient status capsule (redesign §5.8).
@Suite("Library status slot")
struct LibraryStatusSlotTests {
    static func resolve(empty: Bool = false, setupFailed: Bool = false, settingUp: Bool = false, percent: Int? = nil,
                        importing: Bool = false, sync: SyncStatus? = nil, question: Bool = false,
                        minimised: Bool = false) -> LibraryStatus? {
        LibraryStatusSlot.resolve(libraryIsEmpty: empty, setupFailed: setupFailed, settingUp: settingUp,
                                  setupPercent: percent, isImporting: importing, syncStatus: sync,
                                  hasSyncQuestion: question, recordingMinimised: minimised)
    }

    @Test func recordingMinimisedShowsNothing() {
        #expect(Self.resolve(setupFailed: true, importing: true, sync: .paused(.quotaFull), question: true,
                             minimised: true) == nil)
    }

    @Test func setupShowsOnlyWhenTheLibraryIsNotEmpty() {
        #expect(Self.resolve(settingUp: true, percent: 60) == .settingUp(percent: 60))
        #expect(Self.resolve(empty: true, settingUp: true, percent: 60) == nil, "the empty state is the setup card")
        #expect(Self.resolve(empty: true, setupFailed: true) == nil)
        #expect(Self.resolve(empty: true, setupFailed: true, importing: true) == .importing)
    }

    @Test func setupFailedComesBeforeSettingUp() {
        #expect(Self.resolve(setupFailed: true, settingUp: true, percent: 10, importing: true) == .setupFailed)
    }

    @Test func settingUpComesBeforeImporting() {
        #expect(Self.resolve(settingUp: true, importing: true, question: true) == .settingUp(percent: nil))
    }

    @Test func importingComesBeforeSync() {
        #expect(Self.resolve(importing: true, sync: .paused(.noAccount), question: true) == .importing)
    }

    @Test func syncQuestionComesBeforeSyncPaused() {
        #expect(Self.resolve(sync: .paused(.massDelete), question: true) == .syncQuestion)
        #expect(Self.resolve(sync: .paused(.massDelete)) == .syncPaused)
    }

    @Test func healthySyncShowsNothing() {
        for status: SyncStatus? in [nil, .off, .idle(lastSync: nil), .syncing(pending: 3), .joining("Adding…")] {
            #expect(Self.resolve(sync: status) == nil)
        }
    }

    @Test func titles() {
        #expect(LibraryStatus.setupFailed.title == "Speech models couldn't load")
        #expect(LibraryStatus.settingUp(percent: 60).title == "Getting ready · 60%")
        #expect(LibraryStatus.settingUp(percent: nil).title == "Getting ready")
        #expect(LibraryStatus.importing.title == "Importing audio…")
        #expect(LibraryStatus.syncQuestion.title == "iCloud needs a decision")
        #expect(LibraryStatus.syncPaused.title == "iCloud sync paused")
    }
}

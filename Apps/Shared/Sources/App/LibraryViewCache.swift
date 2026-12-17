import Foundation
import SwiftData
import SwiftUI

/// A value a screen works out from the library, kept until its key changes (performance, 2026-12-17;
/// `redesign-status.md` "Performance (2026-12-17)"). People and a person's page used to work out their lists, counts,
/// waveform bars and sound groups on every draw, and a draw came with every keystroke, toast, playback change and sync
/// revision. Held in `@State`; it is not observable, so filling it inside `body` never asks for another draw.
///
/// The key carries what the value is made from: the library's save count (`onLibrarySave`), plus anything else the
/// value reads that can change without a save.
@MainActor
final class LibraryViewCache<Key: Equatable, Value> {
    private var key: Key?
    private var value: Value?

    /// The value kept now, whatever its key (a key that depends on what the last value read).
    var current: Value? { value }

    /// The kept value while `key` is the one it was made for; otherwise `make()`'s, kept for `key`.
    func value(for key: Key, make: () -> Value) -> Value {
        if let value, self.key == key { return value }
        let made = make()
        self.key = key
        self.value = made
        return made
    }
}

extension View {
    /// Runs `action` after every save of the library's context (`ModelContext.didSave`): every write goes through the
    /// store's one main-actor context in one save (`LibraryStore`), sync's included. A screen counts the saves in its
    /// `LibraryViewCache` key.
    func onLibrarySave(_ context: ModelContext, perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: context)) { _ in action() }
    }
}

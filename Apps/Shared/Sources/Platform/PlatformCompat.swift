import SwiftUI
#if os(iOS)
import UIKit
#endif
#if os(macOS)
import TranscribeCore
import TranscribeFluid
#endif

/// iOS-only SwiftUI modifiers and values, wrapped so the shared views compile for both apps.
/// On iOS every helper expands to exactly the modifier it replaces; the macOS branches arrive with the Mac app.
extension View {
    /// Mac: gives a one-element row (`.accessibilityElement(children: .ignore)`) the static text role. Without a role
    /// SwiftUI on macOS makes it AXUnknown with no frame and publishes no value (XCUITest read "" and an infinite
    /// frame for a chat question); with it the row is a static text whose label is its text and whose value is its
    /// value, as on iOS (F2, 2026-12-04). It does nothing for a `.contain` container, which stays a group: see
    /// `macStateProbe`. iOS: unchanged.
    func staticTextOnMac() -> some View {
        #if os(macOS)
        accessibilityAddTraits(.isStaticText)
        #else
        self
        #endif
    }

    /// Mac: `label` as the element's accessibility label. A Mac menu button otherwise takes its title from every text
    /// in its label view, the value included ("Sam, Not shared" with the value "Not shared"), so VoiceOver read the
    /// value twice (2026-12-05). iOS: unchanged (its label already reads as the row).
    func accessibilityLabelOnMac(_ label: String) -> some View {
        #if os(macOS)
        accessibilityLabel(label)
        #else
        self
        #endif
    }

    /// Mac Debug builds: a 1 pt static text over the view's top leading corner whose value is `value`, under `id`, for
    /// the UI tests to read a container's state. A container (`.accessibilityElement(children: .contain)`) is an
    /// AXGroup on the Mac, and SwiftUI publishes no value for a group, whatever its traits (F2, 2026-12-04). Not in
    /// Release builds, and nothing on iOS, where the container's own value reaches XCUITest.
    func macStateProbe(_ id: String, value: String) -> some View {
        #if os(macOS) && DEBUG
        overlay(alignment: .topLeading) {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier(id)
                .accessibilityValue(value)
        }
        #else
        self
        #endif
    }

    /// iOS: `.navigationBarTitleDisplayMode(.inline)`.
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// The title of a top-level pushed screen (Voices, Settings): inline in the toolbar row beside the back button, as
    /// the Library and the transcript are (redesign §2.1, "words first"). The spec's inline-large draws a band of its
    /// own under the back button on iOS 27 whenever a back button shows (about 55 pt), so these take the spec's
    /// day-one fallback, as the Library already does.
    /// The title of a tab's root screen (Search, Settings under the new home): the large title the boards draw, which
    /// collapses into the toolbar on scroll. No back button shows there, so the band `largeNavigationTitle()` avoids
    /// does not arise.
    func tabRootTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }

    func largeNavigationTitle() -> some View {
        #if os(iOS)
        toolbarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// iOS: `.textInputAutocapitalization(_:)`. (Not named `autocapitalization`: that clashes with UIKit's deprecated modifier.)
    func inputCapitalization(_ kind: CompatCapitalization) -> some View {
        #if os(iOS)
        textInputAutocapitalization(kind.uiValue)
        #else
        self
        #endif
    }

    /// iOS: `.keyboardType(.numberPad)`. The Mac has no on-screen keyboard to choose.
    func numberPadKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// iOS: `.fullScreenCover(isPresented:content:)`. The Mac app shows recording in its own window instead.
    func presentRecording(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        self
        #endif
    }

    /// iOS: unchanged (the sheet's root carries its identifier). On the Mac a sheet whose root is a `NavigationStack`
    /// loses the root's identifier, so the content inside the stack carries it as well.
    func macSheetIdentifier(_ id: String) -> some View {
        #if os(iOS)
        self
        #else
        accessibilityElement(children: .contain).accessibilityIdentifier(id)
        #endif
    }

    /// iOS: unchanged (sheets fill the screen). Sizes a sheet on the Mac.
    func sheetSizing(minWidth: CGFloat, minHeight: CGFloat) -> some View {
        #if os(iOS)
        self
        #else
        frame(minWidth: minWidth, minHeight: minHeight)
        #endif
    }

    /// iOS: `.padding(.bottom, -length)`, so the bottom of a sheet's button bar sits over the home-indicator inset.
    /// Unchanged on the Mac, whose sheets have no such inset: there it would push the bar past the sheet's edge.
    func overlapHomeIndicator(by length: CGFloat) -> some View {
        #if os(iOS)
        padding(.bottom, -length)
        #else
        self
        #endif
    }
}

enum CompatCapitalization {
    case never, words, sentences

    #if os(iOS)
    var uiValue: TextInputAutocapitalization {
        switch self {
        case .never: .never
        case .words: .words
        case .sentences: .sentences
        }
    }
    #endif
}

extension ToolbarItemPlacement {
    /// iOS: `.topBarTrailing`.
    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    /// iOS: `.topBarLeading`.
    static var leadingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .cancellationAction
        #endif
    }
}

extension SearchFieldPlacement {
    /// iOS: `.navigationBarDrawer(displayMode: .always)`.
    static var librarySearch: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .always)
        #else
        .toolbar
        #endif
    }
}

enum Platform {
    /// Where the microphone permission is changed: the app's page in Settings on iOS.
    static var micSettingsURL: URL {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)!
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        #endif
    }

    /// Mac only: where "Screen & System Audio Recording" is allowed (the Mac audio silent note's button). Not yet
    /// checked by hand on macOS 27: if it opens the wrong pane, Privacy & Security is one level up.
    static var macAudioSettingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
    }

    /// DEBUG test runs only (`TRANSCRIBE_OUTPUT_ROUTE`, set by `Composition` with the fake engine or UI tests): the
    /// output route to report instead of the Mac's ("builtInSpeaker", "headphones", …; `CaptureDetail.OutputRoute`).
    static var outputRouteOverride: String?

    /// The Mac's sound plays through its built-in speakers now, so a microphone recording at the same time hears the
    /// far side of a call too (the headphones hint). False on the iPhone, and whenever the route cannot be read.
    static func outputIsBuiltInSpeaker() -> Bool {
        if let outputRouteOverride { return outputRouteOverride == "builtInSpeaker" }
        #if os(macOS)
        // Where the playing apps send their sound, not only macOS's default output (`SystemOutputRoute`).
        return SystemOutputRoute.current() == CaptureDetail.OutputRoute.builtInSpeaker
        #else
        return false
        #endif
    }
}

/// The Mac main window's title and subtitle, as the detail column asks for them (redesign §3.1).
struct MacWindowTitle: Equatable {
    var title: String
    var subtitle: String
}

/// Carries `MacWindowTitle` from the detail column up to `MacRootView`, which sets it on the window.
struct MacWindowTitleKey: PreferenceKey {
    static let defaultValue: MacWindowTitle? = nil
    static func reduce(value: inout MacWindowTitle?, nextValue: () -> MacWindowTitle?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Mac: asks the main window to show this title and subtitle while this view is in its detail column (a
    /// `navigationTitle` there never reaches the window). iPhone: nothing.
    func macWindowTitle(_ title: String, subtitle: String) -> some View {
        #if os(macOS)
        preference(key: MacWindowTitleKey.self, value: MacWindowTitle(title: title, subtitle: subtitle))
        #else
        self
        #endif
    }
}

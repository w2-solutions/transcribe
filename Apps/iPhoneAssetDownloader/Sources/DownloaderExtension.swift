import BackgroundAssets
import ExtensionFoundation
import StoreKit

/// The extension Background Assets needs beside an app that uses Apple-hosted asset packs (prototype, 2026-11-30:
/// the speech models; see `.claude/rules/iphone-models-pack.md`). The system runs it at install and update time to
/// schedule the packs' downloads; it has no code of its own, so the default applies: every pack whose download
/// policy covers the event is downloaded. As Xcode's "Background Download" template (Apple-Hosted, Managed) makes it.
@main
struct DownloaderExtension: StoreDownloaderExtension {}

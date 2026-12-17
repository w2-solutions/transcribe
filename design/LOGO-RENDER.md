# Rendering the logo of 2026-12-17 (run on the Mac)

The logo changed on 2026-12-17 at Liam's request (board Logo-Vertical on the redesign canvas): six bars, one solid
colour each, left to right green, yellow, orange, red, purple, cyan, no gradient. The vector sources were changed
without Xcode or rsvg (`design/AppIcon.svg`, `design/AppIcon.icon/Assets/Bars.svg`, the three `MenuBarIcon*` SVGs);
the PNGs still show the old seven bars. Regenerate them on the Mac, from the repository root:

```sh
# 1. Render all six looks to a folder for review and rewrite the Mac fallback PNGs
#    (needs Xcode 27's Icon Composer ictool and ImageMagick's `magick`).
#    It also rewrites Assets/Bars.svg from AppIcon.svg; that must come out unchanged.
design/render-icon.sh --mac-fallback "$TMPDIR/logo-render"
open "$TMPDIR/logo-render"     # check icon-{ios,macos}-{default,dark,tintedlight,tinteddark,clearlight,cleardark}.png

# 2. Redraw the Debug icon (the yellow DEBUG band) from the new AppIcon.appiconset.
swift scripts/make-debug-icon.swift

# 3. Check and commit.
git status --short             # expect only the PNGs below (no change to design/AppIcon.icon/Assets/Bars.svg)
cd TranscribeKit && swift test --filter 'RecordKeyGeometryTests|SpeakerPaletteTests' && cd ..
git add Apps/Mac/Resources/Assets.xcassets/AppIcon.appiconset/icon_*.png \
        Apps/Mac/Resources/Assets.xcassets/AppIconDebug.appiconset/icon_*.png
git commit -m "Render the six-bar logo: Mac fallback and Debug icons"
```

There is no iPhone appiconset (deleted in round 2): both apps' real icon is compiled from `design/AppIcon.icon` at
build time, so nothing else is rendered. The review renders in step 1 are not committed. Worth a look by eye: the
glass on the solid bars (`lighting: individual` in `icon.json`), the tinted and clear looks (white bars), the menu bar
item at 18 pt, and the Mac Dock icon after a Release build.

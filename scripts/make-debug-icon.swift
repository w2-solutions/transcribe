// Draws the Mac app's Debug icon: the app icon with a yellow DEBUG band across its foot, so a Debug build can't be
// mistaken for the installed Transcribe in Spotlight, Finder or the Dock (project.yml gives Debug this icon set).
// Rewrites AppIconDebug.appiconset from AppIcon.appiconset's 1024-pixel image; run it again after the icon changes:
//   swift scripts/make-debug-icon.swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let assets = URL(fileURLWithPath: "Apps/Mac/Resources/Assets.xcassets")
let source = assets.appending(path: "AppIcon.appiconset")
let target = assets.appending(path: "AppIconDebug.appiconset")
let canvas = 1024
let sizes = [16, 32, 64, 128, 256, 512, 1024]
/// The band covers the icon's empty foot, below the tallest bar (which ends 192 px from the bottom).
let bandHeight: CGFloat = 176
let bandColour = CGColor(srgbRed: 0xFF / 255, green: 0xC7 / 255, blue: 0x2C / 255, alpha: 1)
let label = "DEBUG"
let labelPointSize: CGFloat = 120
let labelKerning: CGFloat = 14

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func context(_ size: Int) -> CGContext {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("no \(size) px context") }
    ctx.interpolationQuality = .high
    return ctx
}

func write(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fail("cannot write \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fail("cannot write \(url.path)") }
}

guard let input = CGImageSourceCreateWithURL(source.appending(path: "icon_1024.png") as CFURL, nil),
      let icon = CGImageSourceCreateImageAtIndex(input, 0, nil),
      icon.width == canvas, icon.height == canvas else {
    fail("run from the repository root; needs \(source.path)/icon_1024.png at \(canvas) px")
}

// The full-size drawing: the icon, the band, and the label centred in the band (CoreGraphics' origin is bottom left).
let full = context(canvas)
let side = CGFloat(canvas)
full.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
full.setFillColor(bandColour)
full.fill(CGRect(x: 0, y: 0, width: side, height: bandHeight))
let font = CTFontCreateUIFontForLanguage(.system, labelPointSize, nil)!
let heavy = CTFontCreateCopyWithSymbolicTraits(font, labelPointSize, nil, .traitBold, .traitBold) ?? font
let text = NSAttributedString(string: label, attributes: [
    NSAttributedString.Key(kCTFontAttributeName as String): heavy,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    NSAttributedString.Key(kCTKernAttributeName as String): labelKerning,
])
let line = CTLineCreateWithAttributedString(text)
let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
full.textPosition = CGPoint(x: (side - bounds.width) / 2 - bounds.minX, y: (bandHeight - bounds.height) / 2 - bounds.minY)
CTLineDraw(line, full)
guard let drawn = full.makeImage() else { fail("no image") }

try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
for size in sizes {
    let image: CGImage
    if size == canvas {
        image = drawn
    } else {
        let small = context(size)
        small.draw(drawn, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let scaled = small.makeImage() else { fail("no \(size) px image") }
        image = scaled
    }
    write(image, to: target.appending(path: "icon_\(size).png"))
}
// The same slots and file names as the app icon.
do {
    let contents = try Data(contentsOf: source.appending(path: "Contents.json"))
    try contents.write(to: target.appending(path: "Contents.json"))
} catch {
    fail("cannot copy Contents.json: \(error)")
}
print("Wrote \(target.path)")

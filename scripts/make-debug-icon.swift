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
/// The band fills the icon's empty foot, from the bottom of its shape to this far under its lowest bar, cut to the
/// shape. Both edges are measured from the icon, so a new icon needs only a rerun.
let barGap = 18
/// A pixel belongs to a bar when its colour channels differ by more than this (the icon's ground is white to grey).
let barSaturation = 60
let bandColour = CGColor(srgbRed: 0xFF / 255, green: 0xC7 / 255, blue: 0x2C / 255, alpha: 1)
let label = "DEBUG"
/// The label's point size as a share of the band's height, and its kerning as a share of the point size.
let labelScale: CGFloat = 0.68
let kerningScale: CGFloat = 0.12

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func context(_ size: Int) -> CGContext {
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fail("no \(size) px context") }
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

let side = CGFloat(canvas)
let whole = CGRect(x: 0, y: 0, width: side, height: side)

/// The bottom of the icon's opaque shape and of its lowest bar, in pixels from the bottom edge.
func measure(_ icon: CGImage) -> (shapeBottom: Int, barsBottom: Int) {
    let ctx = context(canvas)
    ctx.draw(icon, in: whole)
    guard let data = ctx.data else { fail("cannot read the icon's pixels") }
    let pixels = data.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * canvas)
    var shapeBottom = canvas, barsBottom = canvas
    for row in 0..<canvas {  // The buffer's first row is the top of the image.
        for x in 0..<canvas {
            let i = row * ctx.bytesPerRow + x * 4
            guard pixels[i + 3] > 128 else { continue }
            let fromBottom = canvas - 1 - row
            shapeBottom = min(shapeBottom, fromBottom)
            let channels = [pixels[i], pixels[i + 1], pixels[i + 2]].map(Int.init)
            if channels.max()! - channels.min()! > barSaturation { barsBottom = min(barsBottom, fromBottom) }
        }
    }
    guard barsBottom < canvas, barsBottom - barGap > shapeBottom else { fail("found no room under the icon's bars") }
    return (shapeBottom, barsBottom)
}

// The full-size drawing: the icon, the band cut to its shape, and the label centred in the band (CoreGraphics' origin
// is bottom left).
let (shapeBottom, barsBottom) = measure(icon)
let band = CGRect(x: 0, y: CGFloat(shapeBottom), width: side, height: CGFloat(barsBottom - barGap - shapeBottom))
let bandLayer = context(canvas)
bandLayer.setFillColor(bandColour)
bandLayer.fill(band)
bandLayer.setBlendMode(.destinationIn)  // Keeps the band only where the icon is opaque.
bandLayer.draw(icon, in: whole)
guard let bandImage = bandLayer.makeImage() else { fail("no band image") }
let full = context(canvas)
full.draw(icon, in: whole)
full.draw(bandImage, in: whole)
let labelPointSize = band.height * labelScale
let font = CTFontCreateUIFontForLanguage(.system, labelPointSize, nil)!
let heavy = CTFontCreateCopyWithSymbolicTraits(font, labelPointSize, nil, .traitBold, .traitBold) ?? font
let text = NSAttributedString(string: label, attributes: [
    NSAttributedString.Key(kCTFontAttributeName as String): heavy,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    NSAttributedString.Key(kCTKernAttributeName as String): labelPointSize * kerningScale,
])
let line = CTLineCreateWithAttributedString(text)
let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
full.textPosition = CGPoint(x: (side - bounds.width) / 2 - bounds.minX,
                            y: band.minY + (band.height - bounds.height) / 2 - bounds.minY)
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

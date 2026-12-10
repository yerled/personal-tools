import AppKit
import CoreText
import Foundation

// Draws the drag-install background. Finder shows this image behind two icons:
// the app on the left and the Applications folder on the right. The image is
// rendered at BACKGROUND_SCALE so a Retina window stays sharp.
//
// Usage:
//   render_dmg_background <out.png> <width> <height> <scale> <leftX> <leftY> <rightX> <iconSize>

struct Layout {
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
    let leftX: CGFloat
    let iconY: CGFloat
    let rightX: CGFloat
    let iconSize: CGFloat
}

let caption = "拖到这里安装"

func fail(_ message: String) -> Never {
    fputs("render_dmg_background: \(message)\n", stderr)
    exit(1)
}

func number(_ raw: String, name: String) -> CGFloat {
    guard let value = Double(raw), value > 0 else {
        fail("bad \(name): \(raw)")
    }
    return CGFloat(value)
}

func parse() -> (URL, Layout) {
    let args = CommandLine.arguments
    guard args.count == 9 else {
        fail("usage: render_dmg_background <out.png> <width> <height> <scale> <leftX> <leftY> <rightX> <iconSize>")
    }
    let layout = Layout(
        width: number(args[2], name: "width"),
        height: number(args[3], name: "height"),
        scale: number(args[4], name: "scale"),
        leftX: number(args[5], name: "leftX"),
        iconY: number(args[6], name: "leftY"),
        rightX: number(args[7], name: "rightX"),
        iconSize: number(args[8], name: "iconSize")
    )
    return (URL(fileURLWithPath: args[1]), layout)
}

func fontCoversCaption(_ font: NSFont) -> Bool {
    let ctFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil)
    let units = Array(caption.utf16)
    var glyphs = [CGGlyph](repeating: 0, count: units.count)
    let covered = units.withUnsafeBufferPointer { names in
        glyphs.withUnsafeMutableBufferPointer { glyphBuffer in
            CTFontGetGlyphsForCharacters(ctFont, names.baseAddress!, glyphBuffer.baseAddress!, units.count)
        }
    }
    return covered && glyphs.allSatisfy { $0 != 0 }
}

func captionFont(size: CGFloat) -> NSFont {
    let names = ["PingFangSC-Semibold", "PingFangSC-Medium", "PingFangSC-Regular", "HiraginoSans-W6"]
    for name in names {
        guard let font = NSFont(name: name, size: size), fontCoversCaption(font) else {
            continue
        }
        fputs("dmg background font: \(font.fontName)\n", stdout)
        return font
    }
    let families = NSFontManager.shared.availableFontFamilies.joined(separator: ", ")
    fail("no installed font can draw \(caption). Families: \(families)")
}

func arrowPath(from startX: CGFloat, to endX: CGFloat, centerY: CGFloat) -> CGPath {
    let head: CGFloat = 22
    let shaft: CGFloat = 7
    let headHalf: CGFloat = 16
    let path = CGMutablePath()
    path.move(to: CGPoint(x: startX, y: centerY - shaft))
    path.addLine(to: CGPoint(x: endX - head, y: centerY - shaft))
    path.addLine(to: CGPoint(x: endX - head, y: centerY - headHalf))
    path.addLine(to: CGPoint(x: endX, y: centerY))
    path.addLine(to: CGPoint(x: endX - head, y: centerY + headHalf))
    path.addLine(to: CGPoint(x: endX - head, y: centerY + shaft))
    path.addLine(to: CGPoint(x: startX, y: centerY + shaft))
    path.closeSubpath()
    return path
}

func draw(layout: Layout) -> CGImage {
    let pixelsW = Int((layout.width * layout.scale).rounded())
    let pixelsH = Int((layout.height * layout.scale).rounded())
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
            data: nil,
            width: pixelsW,
            height: pixelsH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        fail("could not create the bitmap")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: layout.scale, y: layout.scale)
    ctx.translateBy(x: 0, y: layout.height)
    ctx.scaleBy(x: 1, y: -1)

    let background = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(srgbRed: 0.957, green: 0.969, blue: 0.984, alpha: 1),
            CGColor(srgbRed: 0.886, green: 0.914, blue: 0.953, alpha: 1),
        ] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(
        background,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: 0, y: layout.height),
        options: []
    )

    let card = CGRect(x: 28, y: 24, width: layout.width - 56, height: layout.height - 48)
    let cardPath = CGPath(roundedRect: card, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 18, color: CGColor(gray: 0.15, alpha: 0.12))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.96))
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setStrokeColor(CGColor(srgbRed: 0.82, green: 0.855, blue: 0.90, alpha: 1))
    ctx.setLineWidth(1)
    ctx.addPath(cardPath)
    ctx.strokePath()

    let gapStart = layout.leftX + layout.iconSize / 2 + 18
    let gapEnd = layout.rightX - layout.iconSize / 2 - 18
    guard gapEnd - gapStart > 48 else {
        fail("icon positions leave no room for the arrow")
    }
    let arrow = arrowPath(from: gapStart, to: gapEnd, centerY: layout.iconY)
    ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: CGColor(srgbRed: 0.12, green: 0.29, blue: 0.72, alpha: 0.28))
    ctx.setFillColor(CGColor(srgbRed: 0.184, green: 0.424, blue: 0.965, alpha: 1))
    ctx.addPath(arrow)
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    let font = captionFont(size: 28)
    let text = NSAttributedString(
        string: caption,
        attributes: [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 0.106, green: 0.141, blue: 0.188, alpha: 1),
        ]
    )
    let line = CTLineCreateWithAttributedString(text)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
    let textTop = layout.iconY + layout.iconSize / 2 + 48
    let baseline = textTop + ascent
    ctx.saveGState()
    ctx.translateBy(x: (layout.width - textWidth) / 2, y: baseline)
    ctx.scaleBy(x: 1, y: -1)
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    guard let image = ctx.makeImage() else {
        fail("could not read the bitmap")
    }
    return image
}

let (output, layout) = parse()
let image = draw(layout: layout)
let rep = NSBitmapImageRep(cgImage: image)
rep.size = NSSize(width: layout.width, height: layout.height)
guard let png = rep.representation(using: .png, properties: [:]) else {
    fail("could not encode PNG")
}
do {
    try png.write(to: output, options: .atomic)
} catch {
    fail("could not write \(output.path): \(error)")
}
fputs("wrote \(output.path) \(image.width)x\(image.height)\n", stdout)

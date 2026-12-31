// Draws Boopnook's app icon and writes the PNGs `iconutil` expects.
//   swift scripts/make_icon.swift <folder.iconset>
import AppKit

guard CommandLine.arguments.count == 2 else {
    print("usage: swift scripts/make_icon.swift <folder.iconset>")
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func draw(size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Everything is laid out on a 1024-point canvas with a bottom-left origin.
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.addPath(tilePath)
    context.clip()
    let night = CGGradient(colorsSpace: space, colors: [color(0.15, 0.15, 0.22), color(0.05, 0.05, 0.08)] as CFArray,
                           locations: [0, 1])!
    context.drawLinearGradient(night, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // The island hangs from the top edge of the tile.
    let island = CGMutablePath()
    island.move(to: CGPoint(x: 232, y: 924))
    island.addLine(to: CGPoint(x: 232, y: 580))
    island.addQuadCurve(to: CGPoint(x: 362, y: 450), control: CGPoint(x: 232, y: 450))
    island.addLine(to: CGPoint(x: 662, y: 450))
    island.addQuadCurve(to: CGPoint(x: 792, y: 580), control: CGPoint(x: 792, y: 450))
    island.addLine(to: CGPoint(x: 792, y: 924))

    context.saveGState()
    context.addPath(island)
    context.setFillColor(color(0, 0, 0))
    context.fillPath()
    context.restoreGState()

    // The rim: the same outline, stroked with the accent and a soft glow.
    let rim = island.copy(strokingWithWidth: 34, lineCap: .round, lineJoin: .round, miterLimit: 10)
    context.saveGState()
    context.setShadow(offset: .zero, blur: 90 * CGFloat(size) / 1024, color: color(0.35, 0.75, 0.95, 0.9))
    context.addPath(rim)
    context.setFillColor(color(0.4, 0.7, 0.95))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(rim)
    context.clip()
    let aurora = CGGradient(colorsSpace: space, colors: [color(0.25, 0.90, 0.76), color(0.58, 0.46, 1.0)] as CFArray,
                            locations: [0, 1])!
    context.drawLinearGradient(aurora, start: CGPoint(x: 232, y: 512), end: CGPoint(x: 792, y: 512),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    let image = NSBitmapImageRep(cgImage: context.makeImage()!)
    return image.representation(using: .png, properties: [:])!
}

for (name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                       ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512),
                       ("512x512@2x", 1024)] {
    try draw(size: pixels).write(to: folder.appendingPathComponent("icon_\(name).png"))
}

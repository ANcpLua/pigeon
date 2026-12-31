// Draws the pictures for Pigeon.icns out of pigeon.svg beside it. build.sh calls it: swift draw.swift FOLDER.iconset
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
guard let drawing = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("pigeon.svg"))
else { fatalError("icon/pigeon.svg cannot be read.") }
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
// Nothing of 16 or 32 pixels: macOS 27 does not know the shape of the tile in so few and puts it on a grey one (seen
// 2026-12-31). Without them it makes the small ones out of a larger one.
for (points, scale) in [(32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let side = points * scale
    let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
    drawing.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x.png" : ".png")
    try picture.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}

// Draws AppIcon.icns. Run after changing the design: swift make-icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024) // design size is 1024

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.91, green: 0.20, blue: 0.24, alpha: 1),
               ending: NSColor(srgbRed: 1, green: 0.54, blue: 0.30, alpha: 1))!.draw(in: tile, angle: 90)

    // Three corners of a selection. The pointer takes the place of the fourth.
    context.setStrokeColor(.white)
    context.setFillColor(.white)
    context.setLineWidth(60)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let low: CGFloat = 270, high: CGFloat = 754, arm: CGFloat = 130
    for (x, y, dx, dy) in [(low, high, arm, -arm), (high, high, -arm, -arm), (low, low, arm, arm)] {
        context.addLines(between: [CGPoint(x: x + dx, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + dy)])
    }
    context.strokePath()

    // The pointer lies on the diagonal, with its right and bottom edges level with the corners' outer edges.
    context.translateBy(x: 466, y: 558)
    context.rotate(by: -.pi / 4)
    context.setLineWidth(24) // rounds the pointer's corners
    context.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 307, y: 126), CGPoint(x: 242, y: 35),
                               CGPoint(x: 365, y: 35), CGPoint(x: 365, y: -35), CGPoint(x: 242, y: -35),
                               CGPoint(x: 307, y: -126)])
    context.closePath()
    context.drawPath(using: .fillStroke)
    return bitmap.representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                               arguments: ["-c", "icns", folder.path, "-o", "AppIcon.icns"])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: folder)
exit(iconutil.terminationStatus)

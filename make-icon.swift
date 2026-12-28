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
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.28, blue: 0.75, alpha: 1),
               ending: NSColor(srgbRed: 0.22, green: 0.62, blue: 0.98, alpha: 1))!.draw(in: tile, angle: 90)

    // Four corners of a selection.
    context.setStrokeColor(.white)
    context.setLineWidth(52)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let low: CGFloat = 270, high: CGFloat = 754, arm: CGFloat = 130
    for (x, dx) in [(low, arm), (high, -arm)] {
        for (y, dy) in [(low, arm), (high, -arm)] {
            context.addLines(between: [CGPoint(x: x + dx, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + dy)])
        }
    }
    context.strokePath()

    // The arrow marking, pointing up and right.
    context.translateBy(x: 390, y: 390)
    context.rotate(by: .pi / 4)
    context.setFillColor(CGColor(srgbRed: 1, green: 0.80, blue: 0.16, alpha: 1))
    context.addLines(between: [CGPoint(x: 0, y: -34), CGPoint(x: 190, y: -34), CGPoint(x: 190, y: -112),
                               CGPoint(x: 370, y: 0),
                               CGPoint(x: 190, y: 112), CGPoint(x: 190, y: 34), CGPoint(x: 0, y: 34)])
    context.fillPath()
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

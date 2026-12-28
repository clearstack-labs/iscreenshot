import AppKit
import Testing
import UniformTypeIdentifiers
@testable import iScreenshot

@MainActor
struct RenderTests {
    /// Left half red, right half blue; top-left 10×10 green. 200×100 pixels at 2x.
    let shot: Screenshot = {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ rect: CGRect) {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            context.fill(rect)
        }
        fill(1, 0, 0, CGRect(x: 0, y: 0, width: 100, height: 100))
        fill(0, 0, 1, CGRect(x: 100, y: 0, width: 100, height: 100))
        fill(0, 1, 0, CGRect(x: 0, y: 90, width: 10, height: 10))
        return Screenshot(image: context.makeImage()!, scale: 2)
    }()

    func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let data = image.dataProvider!.data! as Data
        let start = y * image.bytesPerRow + x * 4
        return Array(data[start..<start + 4])
    }

    func mark(_ tool: Tool, _ a: CGPoint, _ b: CGPoint) -> Annotation {
        Annotation(tool: tool, start: a, end: b, color: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), width: 8,
                   text: "Hi", number: 1)
    }

    @Test func plainExportIsIdentical() {
        let output = shot.render(Markup(crop: shot.fullRect))!
        #expect(output.width == 200 && output.height == 100)
        #expect(pixel(output, 2, 2) == [0, 255, 0, 255])
        #expect(pixel(output, 50, 95) == [255, 0, 0, 255])
        #expect(pixel(output, 150, 50) == [0, 0, 255, 255])
    }

    @Test func cropOffsetsImageAndMarkings() {
        let bar = mark(.rectangle, CGPoint(x: 120, y: 40), CGPoint(x: 160, y: 80))
        let output = shot.render(Markup(annotations: [bar], crop: CGRect(x: 90, y: 30, width: 100, height: 60)))!
        #expect(output.width == 100 && output.height == 60)
        #expect(pixel(output, 5, 30) == [255, 0, 0, 255])
        #expect(pixel(output, 15, 30) == [0, 0, 255, 255])
        #expect(pixel(output, 30, 30) == [255, 255, 255, 255]) // left edge of the rectangle, 120 - 90
    }

    @Test func blurHidesOnlyItsArea() {
        let blur = mark(.blur, CGPoint(x: 80, y: 20), CGPoint(x: 120, y: 60))
        let output = shot.render(Markup(annotations: [blur], crop: shot.fullRect))!
        let hidden = pixel(output, 99, 40)
        #expect(hidden[0] < 250 && hidden[2] > 5)
        #expect(pixel(output, 99, 70) == [255, 0, 0, 255])
        #expect(pixel(output, 79, 40) == [255, 0, 0, 255])
    }

    @Test func blurCoversItsAreaToTheVeryEdge() {
        let blur = mark(.blur, .zero, CGPoint(x: 200, y: 100))
        let output = shot.render(Markup(annotations: [blur], crop: shot.fullRect))!
        for (x, y) in [(0, 0), (199, 0), (0, 99), (199, 99), (100, 50)] { #expect(pixel(output, x, y)[3] == 255) }
        #expect(pixel(output, 0, 0) != [0, 255, 0, 255]) // the green corner is gone
        #expect(pixel(output, 5, 95)[0] > 240 && pixel(output, 195, 50)[2] > 240) // and nothing moved or flipped
    }

    @Test func blurLeaksNothingThroughTransparency() {
        // One opaque black dot on a clear image: after blurring, no pixel may stay fully opaque.
        let context = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.fill([CGRect(x: 48, y: 48, width: 4, height: 4)])
        let clear = Screenshot(image: context.makeImage()!, scale: 1)
        let blur = mark(.blur, .zero, CGPoint(x: 100, y: 100))
        let output = clear.render(Markup(annotations: [blur], crop: clear.fullRect))!
        #expect(pixel(clear.image, 50, 50)[3] == 255)
        #expect(pixel(output, 50, 50)[3] < 128)
    }

    @Test(arguments: [Tool.arrow, .rectangle, .ellipse, .text, .highlight, .step])
    func everyToolPaints(_ tool: Tool) {
        let item = mark(tool, CGPoint(x: 120, y: 30), CGPoint(x: 180, y: 80))
        let output = shot.render(Markup(annotations: [item], crop: shot.fullRect))!
        #expect(output.dataProvider!.data! as Data != shot.render(Markup(crop: shot.fullRect))!.dataProvider!.data! as Data)
        #expect(pixel(output, 50, 50) == [255, 0, 0, 255])
    }

    @Test(arguments: [Tool.arrow, .rectangle, .ellipse, .text, .step])
    func shadowDarkensBelowTheMarking(_ tool: Tool) {
        let context = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let white = Screenshot(image: context.makeImage()!, scale: 2)
        // White on white: anything visible is shadow.
        var item = mark(tool, CGPoint(x: 60, y: 100), CGPoint(x: 140, y: tool == .arrow ? 100 : 140))
        func darkness(_ rows: Range<Int>) -> Int {
            let output = white.render(Markup(annotations: [item], crop: white.fullRect))!
            return rows.reduce(0) { sum, y in sum + (0..<200).reduce(0) { $0 + 255 - Int(pixel(output, $1, y)[0]) } }
        }
        let bottom = Int(tool == .arrow ? 100 : item.bounds.maxY), top = Int(tool == .arrow ? 100 : item.bounds.minY)
        if tool != .step { #expect(darkness(0..<200) == 0) } // a white step has a black number
        item.hasShadow = true
        #expect(darkness(bottom..<min(bottom + 40, 200)) > 0)
        if tool != .text { #expect(darkness(bottom..<min(bottom + 40, 200)) > darkness(max(top - 40, 0)..<top)) }
    }

    @Test func exportKeepsPixelsAndRetinaDensity() throws {
        for type in [UTType.png, .jpeg] {
            let data = try #require(shot.export(Markup(crop: shot.fullRect), as: type))
            let reopened = try #require(Screenshot(data: data))
            #expect(reopened.image.width == 200)
            #expect(reopened.scale == 2)
        }
    }
}

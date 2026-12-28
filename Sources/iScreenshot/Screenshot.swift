import AppKit
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

enum Tool: Int, CaseIterable {
    case select, arrow, rectangle, ellipse, text, highlight, step, blur, crop
}

/// One marking. All geometry is in image pixels, origin top-left.
struct Annotation: Equatable {
    var tool: Tool
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var width: CGFloat
    var text = ""
    var number = 0
    var hasShadow = false

    var attributedText: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }
    var font: NSFont { .boldSystemFont(ofSize: width * 6) }

    var bounds: CGRect {
        switch tool {
        case .text:
            return CGRect(origin: start, size: attributedText.size())
        case .step:
            return CGRect(origin: start, size: .zero).insetBy(dx: -width * 4, dy: -width * 4)
        default:
            return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))
        }
    }

    /// Everything the marking may paint, including stroke, arrow head and shadow.
    var paintBounds: CGRect { bounds.insetBy(dx: -width * 7, dy: -width * 7) }

    /// Draggable points. Text and steps are sized with the thickness control instead.
    var handles: [CGPoint] {
        switch tool {
        case .text, .step: []
        case .arrow: [start, end]
        default: [start, end, CGPoint(x: start.x, y: end.y), CGPoint(x: end.x, y: start.y)]
        }
    }

    mutating func moveHandle(_ index: Int, to point: CGPoint) {
        switch index {
        case 0: start = point
        case 1: end = point
        case 2: start.x = point.x; end.y = point.y
        default: end.x = point.x; start.y = point.y
        }
    }

    mutating func move(dx: CGFloat, dy: CGFloat) {
        start.x += dx; start.y += dy
        end.x += dx; end.y += dy
    }

    /// A flat outline still shows as a line, but a flat highlight or blur shows nothing.
    func isSmaller(than size: CGFloat) -> Bool {
        let box = bounds
        return (tool == .highlight || tool == .blur ? min(box.width, box.height) : max(box.width, box.height)) < size
    }

    func isHit(_ point: CGPoint, slop: CGFloat) -> Bool {
        let outline = CGMutablePath()
        switch tool {
        case .arrow: outline.addLines(between: [start, end])
        case .rectangle: outline.addRect(bounds)
        case .ellipse: outline.addEllipse(in: bounds)
        default: return bounds.contains(point)
        }
        return outline.copy(strokingWithWidth: width + slop * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
            .contains(point)
    }
}

/// Everything undo has to restore.
struct Markup: Equatable {
    var annotations: [Annotation] = []
    var crop: CGRect
}

/// A captured image plus the one renderer used by the screen, copy and save.
@MainActor
final class Screenshot {
    let image: CGImage
    /// Pixels per point: 2 for a Retina capture.
    let scale: CGFloat
    var fullRect: CGRect { CGRect(x: 0, y: 0, width: image.width, height: image.height) }

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }

    convenience init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        if let orientation = info[kCGImagePropertyOrientation] as? Int, orientation != 1 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height),
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? image
        }
        let dpi = info[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
        self.init(image: image, scale: min(max(dpi / 72, 1), 3))
    }

    /// The whole image, blurred at a quarter of the size: no visible difference, a sixteenth of the memory.
    /// Mosaic first, then blur, so neither the exact block averages nor fine detail survive.
    private lazy var blurred: CGImage? = {
        let size = CGSize(width: (image.width + 3) / 4, height: (image.height + 3) / 4)
        guard let context = makeContext(size) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        guard let small = context.makeImage() else { return nil }
        let mosaic = CIFilter.pixellate()
        mosaic.inputImage = CIImage(cgImage: small).clampedToExtent()
        mosaic.scale = Float(3 * scale)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = mosaic.outputImage
        blur.radius = Float(1.5 * scale)
        guard let output = blur.outputImage else { return nil }
        return CIContext(options: [.cacheIntermediates: false])
            .createCGImage(output, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: colorSpace)
    }()

    private var colorSpace: CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    // MARK: Drawing (into a top-left-origin context in image pixels)

    func draw(_ markup: Markup, hiding hidden: Int? = nil, in context: CGContext) {
        drawImage(image, in: fullRect, context)
        for (index, annotation) in markup.annotations.enumerated() where index != hidden {
            context.saveGState()
            if annotation.hasShadow, annotation.tool.usesShadow {
                // Shadows ignore the current zoom, so convert to keep screen and export alike.
                let toBase = context.ctm
                context.setShadow(offset: CGSize(width: 0, height: 1.5 * scale).applying(toBase),
                                  blur: 4 * scale * hypot(toBase.a, toBase.b),
                                  color: CGColor(gray: 0, alpha: 0.6))
                // One layer, so an arrow's head casts no shadow on its own shaft.
                context.beginTransparencyLayer(in: annotation.paintBounds, auxiliaryInfo: nil)
                draw(annotation, in: context)
                context.endTransparencyLayer()
            } else {
                draw(annotation, in: context)
            }
            context.restoreGState()
        }
    }

    private func drawImage(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func draw(_ item: Annotation, in context: CGContext) {
        context.setStrokeColor(item.color.cgColor)
        context.setFillColor(item.color.cgColor)
        context.setLineWidth(item.width)
        context.setLineJoin(.round)
        switch item.tool {
        case .select, .crop:
            break
        case .rectangle:
            context.stroke(item.bounds, width: item.width)
        case .ellipse:
            context.strokeEllipse(in: item.bounds)
        case .highlight:
            context.setAlpha(0.35)
            context.fill(item.bounds)
        case .blur:
            // Whole pixels and .copy: no original pixel may shine through a soft edge or a see-through area.
            let rect = item.bounds.integral.intersection(fullRect)
            guard !rect.isEmpty else { return }
            if let blurred {
                context.clip(to: rect)
                context.setBlendMode(.copy)
                context.interpolationQuality = .high
                drawImage(blurred, in: fullRect, context)
            } else {
                context.setFillColor(.black)
                context.fill(rect)
            }
        case .arrow:
            let dx = item.end.x - item.start.x, dy = item.end.y - item.start.y
            let length = hypot(dx, dy)
            guard length > 0 else { return }
            let head = min(item.width * 4.5, length)
            context.translateBy(x: item.start.x, y: item.start.y)
            context.rotate(by: atan2(dy, dx))
            context.setLineCap(.round)
            context.strokeLineSegments(between: [.zero, CGPoint(x: length - head, y: 0)])
            context.addLines(between: [CGPoint(x: length, y: 0),
                                       CGPoint(x: length - head, y: head * 0.5),
                                       CGPoint(x: length - head, y: -head * 0.5)])
            context.fillPath()
        case .text:
            drawText(item.attributedText, at: item.start, context)
        case .step:
            context.fillEllipse(in: item.bounds)
            let color = item.color.usingColorSpace(.sRGB) ?? item.color
            let luminance = 0.3 * color.redComponent + 0.59 * color.greenComponent + 0.11 * color.blueComponent
            let label = NSAttributedString(string: String(item.number), attributes: [
                .font: NSFont.boldSystemFont(ofSize: item.width * 4.5),
                .foregroundColor: luminance > 0.6 ? NSColor.black : .white,
            ])
            let size = label.size()
            drawText(label, at: CGPoint(x: item.start.x - size.width / 2, y: item.start.y - size.height / 2), context)
        }
    }

    private func drawText(_ text: NSAttributedString, at point: CGPoint, _ context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        text.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Export

    func render(_ markup: Markup) -> CGImage? {
        guard let context = makeContext(markup.crop.size) else { return nil }
        context.translateBy(x: 0, y: markup.crop.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -markup.crop.minX, y: -markup.crop.minY)
        draw(markup, in: context)
        return context.makeImage()
    }

    func export(_ markup: Markup, as type: UTType) -> Data? {
        guard var output = render(markup) else { return nil }
        if type == .jpeg { // JPEG has no transparency; without this, window shadows turn black.
            guard let context = makeContext(markup.crop.size) else { return nil }
            let rect = CGRect(origin: .zero, size: markup.crop.size)
            context.setFillColor(.white)
            context.fill(rect)
            context.draw(output, in: rect)
            guard let flattened = context.makeImage() else { return nil }
            output = flattened
        }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, output, [
            kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    private func makeContext(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}

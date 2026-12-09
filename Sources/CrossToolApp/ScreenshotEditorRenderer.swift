import AppKit
import CoreText
import CoreImage
import CoreImage.CIFilterBuiltins
import CrossToolCore
import Foundation
import ImageIO

private let screenshotEditorMaximumPixelCount = 50_000_000

enum ScreenshotEditorRenderError: LocalizedError {
    case unreadableImage
    case unsupportedImageSize
    case bitmapCreationFailed
    case pngEncodingFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "无法读取这张截图"
        case .unsupportedImageSize:
            return "截图尺寸无效或过大"
        case .bitmapCreationFailed:
            return "无法创建图片画布"
        case .pngEncodingFailed:
            return "无法生成 PNG 图片"
        }
    }
}

struct ScreenshotEditorImageMetadata: Equatable, Sendable {
    let pixelWidth: Int
    let pixelHeight: Int
}

/// `CGImage` instances are immutable and Core Graphics permits them to be used
/// across threads. The SDK does not currently declare that contract as
/// `Sendable`, so keep the unchecked boundary in this small value wrapper.
struct ScreenshotEditorDecodedImage: @unchecked Sendable {
    let image: CGImage
}

/// ImageIO does not expose mid-decode cancellation. Serializing full screenshot
/// decodes prevents a close-and-recapture sequence from piling several large
/// HDR images onto the global executor. Cancellation is checked both before
/// and after the unavoidable synchronous ImageIO call, so queued or completed
/// work is discarded promptly.
private actor ScreenshotEditorImageDecodeQueue {
    func decode(at imageURL: URL) throws -> ScreenshotEditorDecodedImage {
        try Task.checkCancellation()
        let decodedImage = try ScreenshotEditorRenderer.decodeImageSynchronously(
            at: imageURL
        )
        try Task.checkCancellation()
        return decodedImage
    }
}

private let screenshotEditorImageDecodeQueue = ScreenshotEditorImageDecodeQueue()

@MainActor
final class ScreenshotEditorRenderer {
    let originalImage: CGImage
    let pixelWidth: Int
    let pixelHeight: Int

    private lazy var ciContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: false
    ])
    // Keep only one full-resolution mosaic/blur cache to bound memory on 6K images.
    private var cachedMosaic: (pixelSize: Int, style: ScreenshotMosaicStyle, width: Int, height: Int, image: CGImage)?

    convenience init(imageURL: URL) throws {
        try self.init(decodedImage: Self.decodeImageSynchronously(at: imageURL))
    }

    init(decodedImage: ScreenshotEditorDecodedImage) throws {
        let image = decodedImage.image
        try Self.validate(pixelWidth: image.width, pixelHeight: image.height)

        originalImage = image
        pixelWidth = image.width
        pixelHeight = image.height
    }

    nonisolated static func imageMetadata(at imageURL: URL) throws -> ScreenshotEditorImageMetadata {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false
        ] as CFDictionary),
        let properties = CGImageSourceCopyPropertiesAtIndex(
            source,
            0,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
        let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            throw ScreenshotEditorRenderError.unreadableImage
        }

        let metadata = ScreenshotEditorImageMetadata(
            pixelWidth: width.intValue,
            pixelHeight: height.intValue
        )
        try validate(
            pixelWidth: metadata.pixelWidth,
            pixelHeight: metadata.pixelHeight
        )
        return metadata
    }

    nonisolated static func decodeImage(at imageURL: URL) async throws -> ScreenshotEditorDecodedImage {
        try await screenshotEditorImageDecodeQueue.decode(at: imageURL)
    }

    nonisolated fileprivate static func decodeImageSynchronously(
        at imageURL: URL
    ) throws -> ScreenshotEditorDecodedImage {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary),
        let image = CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: false
        ] as CFDictionary) else {
            throw ScreenshotEditorRenderError.unreadableImage
        }
        try validate(pixelWidth: image.width, pixelHeight: image.height)
        return ScreenshotEditorDecodedImage(image: image)
    }

    nonisolated private static func validate(
        pixelWidth: Int,
        pixelHeight: Int
    ) throws {
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= 32_768, pixelHeight <= 32_768,
              pixelWidth * pixelHeight <= screenshotEditorMaximumPixelCount else {
            throw ScreenshotEditorRenderError.unsupportedImageSize
        }
    }

    func render(operations: [ScreenshotEditOperation]) throws -> CGImage {
        var currentImage = originalImage
        var currentWidth = currentImage.width
        var currentHeight = currentImage.height

        guard var context = makeBitmapContext(width: currentWidth, height: currentHeight) else {
            throw ScreenshotEditorRenderError.bitmapCreationFailed
        }

        var bounds = CGRect(x: 0, y: 0, width: currentWidth, height: currentHeight)
        context.interpolationQuality = .high
        context.draw(currentImage, in: bounds)

        for operation in operations {
            if case .crop(let crop) = operation {
                guard let preCropImage = context.makeImage() else {
                    throw ScreenshotEditorRenderError.bitmapCreationFailed
                }
                let x = max(0, min(currentWidth - 1, Int(crop.minX.rounded(.down))))
                let y = max(0, min(currentHeight - 1, Int(crop.minY.rounded(.down))))
                let maxX = max(x + 1, min(currentWidth, Int(crop.maxX.rounded(.up))))
                let maxY = max(y + 1, min(currentHeight, Int(crop.maxY.rounded(.up))))
                let cropRect = CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
                guard let cropped = preCropImage.cropping(to: cropRect) else {
                    continue
                }
                currentImage = cropped
                currentWidth = cropped.width
                currentHeight = cropped.height
                bounds = CGRect(x: 0, y: 0, width: currentWidth, height: currentHeight)
                guard let nextContext = makeBitmapContext(width: currentWidth, height: currentHeight) else {
                    throw ScreenshotEditorRenderError.bitmapCreationFailed
                }
                nextContext.interpolationQuality = .high
                nextContext.draw(currentImage, in: bounds)
                context = nextContext
                continue
            }

            context.saveGState()
            switch operation {
            case .freehand(let stroke):
                drawFreehand(stroke, in: context, imageHeight: currentHeight)
            case .highlighter(let stroke):
                drawHighlighter(stroke, in: context, imageHeight: currentHeight)
            case .mosaic(let stroke):
                let source = (currentWidth == originalImage.width && currentHeight == originalImage.height)
                    ? originalImage
                    : currentImage
                try drawMosaic(stroke, in: context, bounds: bounds, imageHeight: currentHeight, sourceImage: source)
            case .mosaicRect(let annotation):
                let source = (currentWidth == originalImage.width && currentHeight == originalImage.height)
                    ? originalImage
                    : currentImage
                try drawMosaicRect(annotation, in: context, bounds: bounds, imageHeight: currentHeight, sourceImage: source)
            case .rectangle(let annotation):
                drawRectangle(annotation, in: context, imageHeight: currentHeight)
            case .ellipse(let annotation):
                drawEllipse(annotation, in: context, imageHeight: currentHeight)
            case .line(let annotation):
                drawLine(annotation, in: context, imageHeight: currentHeight)
            case .arrow(let annotation):
                drawArrow(annotation, in: context, imageHeight: currentHeight)
            case .text(let annotation):
                drawText(annotation, in: context, imageHeight: currentHeight)
            case .sequence(let annotation):
                drawSequence(annotation, in: context, imageHeight: currentHeight)
            case .crop:
                break
            }
            context.restoreGState()
        }

        guard let image = context.makeImage() else {
            throw ScreenshotEditorRenderError.bitmapCreationFailed
        }
        return image
    }

    func mosaicImage(
        pixelSize: Double,
        style: ScreenshotMosaicStyle = .pixelate,
        sourceImage: CGImage? = nil
    ) throws -> CGImage {
        let baseImage = sourceImage ?? originalImage
        let normalizedSize = max(4, min(80, Int(pixelSize.rounded())))
        if let cachedMosaic,
           cachedMosaic.pixelSize == normalizedSize,
           cachedMosaic.style == style,
           cachedMosaic.width == baseImage.width,
           cachedMosaic.height == baseImage.height {
            return cachedMosaic.image
        }

        let input = CIImage(cgImage: baseImage)
        let filteredOutput: CIImage?
        switch style {
        case .pixelate:
            let filter = CIFilter.pixellate()
            filter.inputImage = input
            filter.scale = Float(normalizedSize)
            filter.center = CGPoint(x: input.extent.midX, y: input.extent.midY)
            filteredOutput = filter.outputImage?.cropped(to: input.extent)
        case .blur:
            let clamped = input.clampedToExtent()
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = clamped
            filter.radius = Float(max(4, Double(normalizedSize) * 0.75))
            filteredOutput = filter.outputImage?.cropped(to: input.extent)
        }

        guard let output = filteredOutput,
              let image = ciContext.createCGImage(output, from: input.extent) else {
            throw ScreenshotEditorRenderError.bitmapCreationFailed
        }
        cachedMosaic = (normalizedSize, style, baseImage.width, baseImage.height, image)
        return image
    }

    static func pngData(from image: CGImage) throws -> Data {
        let representation = NSBitmapImageRep(cgImage: image)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            throw ScreenshotEditorRenderError.pngEncodingFailed
        }
        return data
    }

    private func makeBitmapContext(width: Int, height: Int) -> CGContext? {
        let colorSpace = originalImage.colorSpace
            ?? CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private func drawFreehand(
        _ stroke: ScreenshotFreehandStroke,
        in context: CGContext,
        imageHeight: Int
    ) {
        guard let first = stroke.points.first else { return }
        context.setStrokeColor(stroke.color.cgColor)
        context.setFillColor(stroke.color.cgColor)
        context.setLineWidth(CGFloat(max(1, stroke.lineWidth)))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if stroke.points.count == 1 {
            let point = canvasPoint(first, imageHeight: imageHeight)
            let radius = CGFloat(max(1, stroke.lineWidth)) / 2
            context.fillEllipse(in: CGRect(
                x: point.x - radius,
                y: point.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return
        }

        context.beginPath()
        context.move(to: canvasPoint(first, imageHeight: imageHeight))
        for point in stroke.points.dropFirst() {
            context.addLine(to: canvasPoint(point, imageHeight: imageHeight))
        }
        context.strokePath()
    }

    private func drawHighlighter(
        _ stroke: ScreenshotHighlighterStroke,
        in context: CGContext,
        imageHeight: Int
    ) {
        guard let first = stroke.points.first else { return }
        let color = ScreenshotRGBAColor(
            red: stroke.color.red,
            green: stroke.color.green,
            blue: stroke.color.blue,
            alpha: stroke.opacity
        )
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineWidth(CGFloat(max(4, stroke.lineWidth)))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if stroke.points.count == 1 {
            let point = canvasPoint(first, imageHeight: imageHeight)
            let radius = CGFloat(max(4, stroke.lineWidth)) / 2
            context.fillEllipse(in: CGRect(
                x: point.x - radius,
                y: point.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return
        }

        context.beginPath()
        context.move(to: canvasPoint(first, imageHeight: imageHeight))
        for point in stroke.points.dropFirst() {
            context.addLine(to: canvasPoint(point, imageHeight: imageHeight))
        }
        context.strokePath()
    }

    private func drawMosaic(
        _ stroke: ScreenshotMosaicStroke,
        in context: CGContext,
        bounds: CGRect,
        imageHeight: Int,
        sourceImage: CGImage
    ) throws {
        guard let first = stroke.points.first else { return }
        let diameter = CGFloat(max(2, stroke.brushDiameter))

        if stroke.points.count == 1 {
            let point = canvasPoint(first, imageHeight: imageHeight)
            context.addEllipse(in: CGRect(
                x: point.x - diameter / 2,
                y: point.y - diameter / 2,
                width: diameter,
                height: diameter
            ))
            context.clip()
        } else {
            context.beginPath()
            context.move(to: canvasPoint(first, imageHeight: imageHeight))
            for point in stroke.points.dropFirst() {
                context.addLine(to: canvasPoint(point, imageHeight: imageHeight))
            }
            context.setLineWidth(diameter)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.replacePathWithStrokedPath()
            context.clip()
        }

        context.interpolationQuality = stroke.style == .pixelate ? .none : .high
        context.draw(
            try mosaicImage(pixelSize: stroke.pixelSize, style: stroke.style, sourceImage: sourceImage),
            in: bounds
        )
    }

    private func drawMosaicRect(
        _ annotation: ScreenshotMosaicRectAnnotation,
        in context: CGContext,
        bounds: CGRect,
        imageHeight: Int,
        sourceImage: CGImage
    ) throws {
        let targetRect = rect(from: annotation.start, to: annotation.end, imageHeight: imageHeight)
        guard targetRect.width >= 1, targetRect.height >= 1 else { return }
        context.clip(to: targetRect)
        context.interpolationQuality = annotation.style == .pixelate ? .none : .high
        context.draw(
            try mosaicImage(pixelSize: annotation.pixelSize, style: annotation.style, sourceImage: sourceImage),
            in: bounds
        )
    }

    private func drawRectangle(
        _ annotation: ScreenshotRectangleAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let targetRect = rect(from: annotation.start, to: annotation.end, imageHeight: imageHeight)
        if annotation.isFilled {
            context.setFillColor(annotation.color.cgColor)
            context.fill(targetRect)
        } else {
            context.setStrokeColor(annotation.color.cgColor)
            context.setLineWidth(CGFloat(max(1, annotation.lineWidth)))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.stroke(targetRect)
        }
    }

    private func drawEllipse(
        _ annotation: ScreenshotEllipseAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let targetRect = rect(from: annotation.start, to: annotation.end, imageHeight: imageHeight)
        if annotation.isFilled {
            context.setFillColor(annotation.color.cgColor)
            context.fillEllipse(in: targetRect)
        } else {
            context.setStrokeColor(annotation.color.cgColor)
            context.setLineWidth(CGFloat(max(1, annotation.lineWidth)))
            context.strokeEllipse(in: targetRect)
        }
    }

    private func drawLine(
        _ annotation: ScreenshotLineAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let start = canvasPoint(annotation.start, imageHeight: imageHeight)
        let end = canvasPoint(annotation.end, imageHeight: imageHeight)
        context.setStrokeColor(annotation.color.cgColor)
        context.setLineWidth(CGFloat(max(1, annotation.lineWidth)))
        context.setLineCap(.round)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
    }

    private func drawArrow(
        _ annotation: ScreenshotArrowAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let start = canvasPoint(annotation.start, imageHeight: imageHeight)
        let end = canvasPoint(annotation.end, imageHeight: imageHeight)
        let lineWidth = CGFloat(max(1, annotation.lineWidth))
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 1 else { return }

        let headLength = min(max(lineWidth * 4.5, 12), max(12, length * 0.36))
        let angle = atan2(dy, dx)
        let spread = CGFloat.pi / 6
        let left = CGPoint(
            x: end.x - headLength * cos(angle - spread),
            y: end.y - headLength * sin(angle - spread)
        )
        let right = CGPoint(
            x: end.x - headLength * cos(angle + spread),
            y: end.y - headLength * sin(angle + spread)
        )

        context.setStrokeColor(annotation.color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.beginPath()
        context.move(to: start)
        context.addLine(to: end)
        context.move(to: left)
        context.addLine(to: end)
        context.addLine(to: right)
        context.strokePath()
    }

    private func drawText(
        _ annotation: ScreenshotTextAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let text = annotation.text.trimmingCharacters(in: .newlines)
        guard !text.isEmpty else { return }
        let textColor = annotation.hasBackground
            ? annotation.color.contrastingTextColor
            : annotation.color
        let metrics = textLine(
            text,
            fontSize: annotation.fontSize,
            color: textColor,
            weight: .medium
        )
        let topY = Double(imageHeight) - annotation.origin.y
        if annotation.hasBackground {
            let padX = max(8, annotation.fontSize * 0.32)
            let padY = max(5, annotation.fontSize * 0.18)
            let pillHeight = metrics.ascent + metrics.descent + padY * 2
            let pillRect = CGRect(
                x: annotation.origin.x,
                y: topY - pillHeight,
                width: metrics.width + padX * 2,
                height: pillHeight
            )
            let radius = min(pillHeight / 2, max(6, annotation.fontSize * 0.24))
            let path = CGPath(
                roundedRect: pillRect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
            context.setFillColor(annotation.color.cgColor)
            context.addPath(path)
            context.fillPath()
            context.textMatrix = .identity
            context.textPosition = CGPoint(
                x: pillRect.minX + padX,
                y: pillRect.minY + padY + metrics.descent
            )
            CTLineDraw(metrics.line, context)
        } else {
            context.textMatrix = .identity
            context.textPosition = CGPoint(
                x: annotation.origin.x,
                y: topY - metrics.ascent
            )
            CTLineDraw(metrics.line, context)
        }
    }

    private func drawSequence(
        _ annotation: ScreenshotSequenceAnnotation,
        in context: CGContext,
        imageHeight: Int
    ) {
        let diameter = max(1, annotation.badgeDiameter)
        let topY = Double(imageHeight) - annotation.origin.y
        let badgeRect = CGRect(
            x: annotation.origin.x,
            y: topY - diameter,
            width: diameter,
            height: diameter
        )
        context.setFillColor(annotation.color.cgColor)
        context.fillEllipse(in: badgeRect)

        let numberColor = annotation.color.contrastingTextColor
        let number = textLine(
            String(annotation.number),
            fontSize: annotation.badgeFontSize,
            color: numberColor,
            weight: .bold
        )
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: badgeRect.midX - number.width / 2,
            y: badgeRect.minY
                + (diameter - number.ascent - number.descent) / 2
                + number.descent
        )
        CTLineDraw(number.line, context)

        let text = annotation.text.trimmingCharacters(in: .newlines)
        guard !text.isEmpty else { return }
        let description = textLine(
            text,
            fontSize: annotation.fontSize,
            color: annotation.color,
            weight: .medium
        )
        context.textPosition = CGPoint(
            x: badgeRect.maxX + annotation.textGap,
            y: badgeRect.minY
                + (diameter - description.ascent - description.descent) / 2
                + description.descent
        )
        CTLineDraw(description.line, context)
    }

    private func textLine(
        _ text: String,
        fontSize: Double,
        color: ScreenshotRGBAColor,
        weight: NSFont.Weight
    ) -> (line: CTLine, width: Double, ascent: Double, descent: Double) {
        let font = NSFont.systemFont(
            ofSize: CGFloat(min(max(fontSize, 8), 512)),
            weight: weight
        )
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color.nsColor,
            ]
        )
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(
            line,
            &ascent,
            &descent,
            nil
        )
        return (line, width, ascent, descent)
    }

    private func canvasPoint(_ point: ScreenshotEditPoint, imageHeight: Int) -> CGPoint {
        CGPoint(x: point.x, y: Double(imageHeight) - point.y)
    }

    private func rect(
        from start: ScreenshotEditPoint,
        to end: ScreenshotEditPoint,
        imageHeight: Int
    ) -> CGRect {
        let first = canvasPoint(start, imageHeight: imageHeight)
        let second = canvasPoint(end, imageHeight: imageHeight)
        return CGRect(
            x: min(first.x, second.x),
            y: min(first.y, second.y),
            width: abs(second.x - first.x),
            height: abs(second.y - first.y)
        )
    }
}

private extension ScreenshotRGBAColor {
    var cgColor: CGColor {
        CGColor(
            red: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: CGFloat(alpha)
        )
    }

    var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: CGFloat(alpha)
        )
    }

    var contrastingTextColor: ScreenshotRGBAColor {
        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        return luminance > 0.58 ? .black : .white
    }
}

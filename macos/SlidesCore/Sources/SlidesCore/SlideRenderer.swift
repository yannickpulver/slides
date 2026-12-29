import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Draws the frames of one slide at a fixed scale.
///
/// `images` maps a media file name (`Media.imageKey` in slots) to its decoded, upright pixels.
/// The video export swaps in a new frame per video before each `draw`.
public final class SlideRenderer {
    public let layout: SlideLayout
    public let scale: Double
    public var images: [String: CGImage]
    private let background: CGImage?
    private var blurredBackgrounds: [Int: CGImage] = [:]

    public init(layout: SlideLayout, scale: Double, images: [String: CGImage], background: CGImage?) {
        self.layout = layout
        self.scale = scale
        self.images = images
        self.background = background
    }

    public var pixelWidth: Int { Int((layout.format.width * scale).rounded()) }
    public var pixelHeight: Int { Int((layout.format.height * scale).rounded()) }

    /// One exported frame as an image.
    public func render(part: Int) -> CGImage? {
        guard let context = Self.makeContext(width: pixelWidth, height: pixelHeight) else { return nil }
        draw(part: part, in: context)
        return context.makeImage()
    }

    /// Draws frame `part` into a context of `pixelWidth` × `pixelHeight`.
    public func draw(part: Int, in context: CGContext) {
        let slide = layout.slide
        let partRect = layout.part(part)
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .high
        // Flip to y-down, 1x units, origin at the part's left edge.
        context.translateBy(x: 0, y: Double(pixelHeight))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -partRect.minX, y: 0)

        context.setFillColor(slide.style.color.cgColor)
        context.fill(partRect)

        if let backgroundImage = blurredBackground(part: part) {
            Self.draw(backgroundImage, in: partRect, context: context)
        }

        for (index, media) in slide.slots.enumerated() {
            guard let media, index < layout.slots.count, let image = images[media.imageKey] else { continue }
            let mediaSize = CGSize(width: image.width, height: image.height)
            let visible = layout.visibleArea(slot: index)
            guard visible.intersects(partRect) else { continue }
            context.saveGState()
            context.clip(to: visible)
            if slide.style.showCrop {
                drawCropPreview(image, preview: layout.cropPreview(slot: index, mediaSize: mediaSize, crop: media.crop), angle: media.crop.angle, in: context)
            } else {
                Self.draw(image, in: layout.mediaRect(slot: index, mediaSize: mediaSize, crop: media.crop), angle: media.crop.angle, context: context)
            }
            context.restoreGState()
        }

        if let edge = slide.style.filmEdge, let tint = slide.style.filmEdgeTint {
            var sizes: [Int: CGSize] = [:]
            for (index, media) in slide.slots.enumerated() {
                if let media, let image = images[media.imageKey] { sizes[index] = CGSize(width: image.width, height: image.height) }
            }
            let rect = layout.filmEdgeRect(mediaSizes: sizes)
            if edge.isFrame {
                FilmFrame.draw(edge, tint: tint, insets: layout.filmEdgeInsets, frameNumber: layout.frameNumber, in: rect, canvas: layout.canvas, context: context)
            } else if !rect.isEmpty, let mask = FilmEdgeCache.shared.image(edge) {
                let maskSize = CGSize(width: mask.width, height: mask.height)
                // Draw the mask in a layer, then paint the tint over it keeping only the mask's alpha.
                context.saveGState()
                context.clip(to: rect)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                for piece in FilmEdge.pieces(maskSize: maskSize, in: rect, frameHeight: layout.format.longSide, thickness: (slide.style.filmEdgeThickness ?? edge.width) / edge.width) {
                    if let part = mask.cropping(to: piece.source) { Self.draw(part, in: piece.target, context: context) }
                }
                context.setBlendMode(.sourceIn)
                context.setFillColor(tint.cgColor)
                context.fill(rect)
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }

        for item in slide.freeItems {
            switch item {
            case .text(let box): TextRenderer.draw(box, in: context)
            case .photo(let photo): photo.draw(images[photo.file], in: context)
            case .gradient(let gradient): gradient.draw(in: context)
            }
        }
    }

    /// Show Crop: the whole photo dimmed, the crop bright on top, with an outline and thirds.
    private func drawCropPreview(_ image: CGImage, preview: CropPreview, angle: Double, in context: CGContext) {
        Self.draw(image, in: preview.photo, angle: angle, dim: CropPreview.dim, context: context)
        context.saveGState()
        context.clip(to: preview.box)
        Self.draw(image, in: preview.photo, angle: angle, context: context)
        context.restoreGState()

        context.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
        context.setLineWidth(CropPreview.lineWidth)
        for (start, end) in preview.thirds {
            context.strokeLineSegments(between: [start, end])
        }
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.stroke(preview.box.insetBy(dx: CropPreview.lineWidth / 2, dy: CropPreview.lineWidth / 2))
    }

    /// Background image for one part: covered over the whole slide, blurred, cut to the part.
    private func blurredBackground(part: Int) -> CGImage? {
        guard let background else { return nil }
        if let cached = blurredBackgrounds[part] { return cached }
        let blur = clamp(layout.slide.style.blur, 0, SlideStyle.maxBlur)
        // Render a margin around the part so the blur pulls in the neighbouring pixels.
        let margin = blur * 3
        let partRect = layout.part(part)
        let region = partRect.insetBy(dx: -margin, dy: -margin).intersection(layout.canvas)
        let width = Int((region.width * scale).rounded(.up))
        let height = Int((region.height * scale).rounded(.up))
        guard let context = Self.makeContext(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -region.minX, y: -region.minY)
        let size = CGSize(width: background.width, height: background.height)
        Self.draw(background, in: layout.backgroundRect(imageSize: size), context: context)
        guard var image = context.makeImage() else { return nil }

        if blur * scale >= 0.5 {
            let input = CIImage(cgImage: image)
            let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: blur * scale).cropped(to: input.extent)
            guard let output = Self.ciContext.createCGImage(blurred, from: input.extent) else { return nil }
            image = output
        }
        // Crop the region down to the part, in pixel coordinates (y-down for CGImage cropping).
        let crop = CGRect(
            x: (partRect.minX - region.minX) * scale,
            y: (partRect.minY - region.minY) * scale,
            width: partRect.width * scale,
            height: partRect.height * scale
        ).integral
        let result = image.cropping(to: crop)
        blurredBackgrounds[part] = result
        return result
    }

    // MARK: - Drawing helpers

    static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: max(width, 1),
            height: max(height, 1),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// Draws upright in a y-down context, turned clockwise by `angle` degrees around the rect's center.
    /// `dim` lays black of that opacity over the image.
    static func draw(_ image: CGImage, in rect: CGRect, angle: Double = 0, dim: Double = 0, context: CGContext) {
        context.saveGState()
        if angle != 0 {
            let radians = min(max(angle, -Crop.maxAngle), Crop.maxAngle) * .pi / 180
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: radians)
            context.translateBy(x: -rect.midX, y: -rect.midY)
        }
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        if dim > 0 {
            context.setFillColor(CGColor(gray: 0, alpha: dim))
            context.fill(CGRect(origin: .zero, size: rect.size))
        }
        context.restoreGState()
    }
}

extension RGB {
    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

/// Full-size film-edge masks, decoded once.
final class FilmEdgeCache: @unchecked Sendable {
    static let shared = FilmEdgeCache()
    private let lock = NSLock()
    private var images: [String: CGImage] = [:]

    func image(_ edge: FilmEdge) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let image = images[edge.rawValue] { return image }
        guard let url = edge.url, let image = MediaLoader.image(at: url) else { return nil }
        images[edge.rawValue] = image
        return image
    }
}

extension SlideRenderer {
    /// The frames of `slide`, `height` pixels high, from small decodes of the media.
    /// For the project cover and the start screen. Videos show their poster.
    @concurrent
    public static func thumbnails(of slide: Slide, format: Format, frameNumber: Int = 1, height: Double, mediaURL: @Sendable (String) -> URL) async -> [CGImage] {
        let maxPixelSize = Int(height * 2.5)
        var images: [String: CGImage] = [:]
        for media in slide.slots.compactMap(\.self) where images[media.imageKey] == nil {
            images[media.imageKey] = await MediaLoader.preview(at: mediaURL(media.file), time: media.startTime, maxPixelSize: maxPixelSize)
        }
        for file in Set(slide.freePhotos.map(\.file)) where images[file] == nil {
            images[file] = MediaLoader.image(at: mediaURL(file), maxPixelSize: maxPixelSize)
        }
        let background = slide.style.backgroundImage.flatMap { MediaLoader.image(at: mediaURL($0), maxPixelSize: maxPixelSize) }
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: format, frameNumber: frameNumber),
            scale: height / format.height,
            images: images,
            background: background
        )
        return (0..<slide.span).compactMap { renderer.render(part: $0) }
    }
}

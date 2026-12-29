import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes every frame of a project into a folder: PNG for photo slides, MP4 for slides with video.
///
/// Files are named `slide01-<id>@2x.png` and dated one second apart (slide 1 oldest),
/// so apps that sort by date keep the carousel order.
public struct Exporter: Sendable {
    public let project: Project
    public let mediaURL: @Sendable (String) -> URL
    /// Export scale. With `minScale` it's the largest one a slide gets.
    public let scale: Int
    /// When set, each slide exports at the largest scale up to `scale` that doesn't enlarge its photos and videos,
    /// but at least at this one.
    public let minScale: Int?
    public let sharpening: Sharpening

    public init(project: Project, scale: Int, minScale: Int? = nil, sharpening: Sharpening = .standard, mediaURL: @escaping @Sendable (String) -> URL) {
        self.project = project
        self.scale = scale
        self.minScale = minScale
        self.sharpening = sharpening
        self.mediaURL = mediaURL
    }

    /// File names in export order, one per frame. Sizes that follow the media get no `@2x` suffix.
    public func fileNames() -> [String] {
        let digits = String(project.frameCount).count
        let suffix = scale > 1 && minScale == nil ? "@\(scale)x" : ""
        var names: [String] = []
        for slide in project.slides {
            let id = slide.id.uuidString.prefix(8).lowercased()
            let ext = slide.hasVideo ? "mp4" : "png"
            for part in 0..<slide.span {
                let number = String(names.count + 1).leftPadded(to: digits)
                let partSuffix = slide.isPanorama ? "-\(part + 1)" : ""
                names.append("slide\(number)-\(id)\(partSuffix)\(suffix).\(ext)")
            }
        }
        return names
    }

    @concurrent
    public func export(to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [URL] {
        let names = fileNames()
        let total = Double(max(names.count, 1))
        let now = Date()
        var written: [URL] = []

        for slide in project.slides {
            try Task.checkCancellation()
            let layout = SlideLayout(slide: slide, format: project.format, frameNumber: project.slides.frameNumber(of: slide.id))
            let slideScale = await scale(for: layout)
            let images = await loadImages(for: layout, scale: slideScale)
            let background = loadBackground(for: layout, scale: slideScale)

            for part in 0..<slide.span {
                let url = folder.appending(path: names[written.count])
                let done = Double(written.count)
                let renderer = SlideRenderer(layout: layout, scale: slideScale, images: images, background: background)
                if slide.hasVideo {
                    try await VideoExporter(renderer: renderer, part: part, mediaURL: mediaURL).export(to: url) { fraction in
                        progress((done + fraction) / total)
                    }
                } else {
                    guard let image = renderer.render(part: part) else { throw CocoaError(.fileWriteUnknown) }
                    try Self.writePNG(image, to: url)
                }
                ExportOrigin.mark(url, project: project.id)
                // Slide 1 oldest, each next one second newer.
                let date = now.addingTimeInterval(Double(written.count) - Double(names.count - 1))
                try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
                written.append(url)
                progress(Double(written.count) / total)
            }
        }
        return written
    }

    /// The frames of one slide as images, one per panorama part. Videos show their first frame.
    @concurrent
    public func render(slideAt index: Int) async -> [CGImage] {
        let slide = project.slides[index]
        let layout = SlideLayout(slide: slide, format: project.format, frameNumber: project.slides.frameNumber(of: slide.id))
        let slideScale = await scale(for: layout)
        let images = await loadImages(for: layout, scale: slideScale)
        let background = loadBackground(for: layout, scale: slideScale)
        let renderer = SlideRenderer(
            layout: layout,
            scale: slideScale,
            images: images,
            background: background
        )
        return (0..<layout.slide.span).compactMap { renderer.render(part: $0) }
    }

    /// `scale`, or with `minScale` the largest scale up to `scale` at which no photo or video is drawn larger than its file.
    func scale(for layout: SlideLayout) async -> Double {
        guard let minScale else { return Double(scale) }
        var fitting = Double(scale)
        for (index, media) in layout.slide.slots.enumerated() {
            guard let media, index < layout.slots.count, let size = await MediaLoader.pixelSize(at: mediaURL(media.file)) else { continue }
            fitting = min(fitting, Self.fullScale(of: layout.mediaRect(slot: index, mediaSize: size, crop: media.crop), mediaSize: size))
        }
        for photo in layout.slide.freePhotos {
            guard let size = MediaLoader.imageSize(at: mediaURL(photo.file)) else { continue }
            fitting = min(fitting, Self.fullScale(of: CGRect(x: 0, y: 0, width: photo.width, height: photo.height), mediaSize: size))
        }
        // Steps of 1/64 keep the pixel size whole: every format side (576, 768, 1024) is a multiple of 64.
        return max(Double(minScale), (fitting * 64).rounded(.down) / 64)
    }

    /// Scale at which `rect` shows the file pixel for pixel.
    private static func fullScale(of rect: CGRect, mediaSize: CGSize) -> Double {
        let drawn = max(rect.width, rect.height)
        return drawn > 0 ? max(mediaSize.width, mediaSize.height) / drawn : .infinity
    }

    /// Photos decoded as large as they're drawn and sharpened if shrunk, plus video posters so a video slide has pixels before its first frame.
    private func loadImages(for layout: SlideLayout, scale: Double) async -> [String: CGImage] {
        // Long side each file is drawn at, .max = full size. A file in two slots takes the larger.
        var sizes: [String: Int] = [:]
        var videos: [String: Media] = [:]
        for (index, media) in layout.slide.slots.enumerated() {
            guard let media, index < layout.slots.count else { continue }
            if media.kind == .video {
                videos[media.imageKey] = media
                continue
            }
            let size = MediaLoader.imageSize(at: mediaURL(media.file)).flatMap { mediaSize in
                drawnLongSide(layout.mediaRect(slot: index, mediaSize: mediaSize, crop: media.crop), mediaSize: mediaSize, scale: scale)
            }
            sizes[media.file] = max(sizes[media.file] ?? 0, size ?? .max)
        }
        for photo in layout.slide.freePhotos {
            let size = MediaLoader.imageSize(at: mediaURL(photo.file)).flatMap { mediaSize in
                drawnLongSide(CGRect(x: 0, y: 0, width: photo.width, height: photo.height), mediaSize: mediaSize, scale: scale)
            }
            sizes[photo.file] = max(sizes[photo.file] ?? 0, size ?? .max)
        }
        var images: [String: CGImage] = [:]
        for (key, media) in videos {
            images[key] = await MediaLoader.videoPoster(at: mediaURL(media.file), time: media.startTime)
        }
        for (file, size) in sizes {
            let url = mediaURL(file)
            guard let image = MediaLoader.image(at: url, maxPixelSize: size == .max ? nil : size) else { continue }
            // Shrunk photos get output sharpening; video posters stay as they are, like the video itself.
            if size != .max, let full = MediaLoader.imageSize(at: url) {
                images[file] = sharpening.apply(to: image, fullLongSide: max(full.width, full.height))
            } else {
                images[file] = image
            }
        }
        return images
    }

    private func loadBackground(for layout: SlideLayout, scale: Double) -> CGImage? {
        guard let file = layout.slide.style.backgroundImage else { return nil }
        let url = mediaURL(file)
        let size = MediaLoader.imageSize(at: url).flatMap { drawnLongSide(layout.backgroundRect(imageSize: $0), mediaSize: $0, scale: scale) }
        return MediaLoader.image(at: url, maxPixelSize: size)
    }

    /// Pixels on the long side of `rect` at the export scale, or nil when that's the full photo anyway.
    private func drawnLongSide(_ rect: CGRect, mediaSize: CGSize, scale: Double) -> Int? {
        let drawn = Int((max(rect.width, rect.height) * scale).rounded(.up))
        return drawn < Int(max(mediaSize.width, mediaSize.height)) ? drawn : nil
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    public static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

extension String {
    func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(length - count, 0)) + self
    }
}

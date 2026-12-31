import CoreGraphics
import Foundation
import Observation
import SlidesCore

/// Decoded photos and video posters for the editor, in three sizes so a long project stays light:
/// a thumbnail of everything for the filmstrip, a preview for the selected slide and its neighbours,
/// and a sharper decode for photos of the selected slide zoomed in past their preview.
@MainActor
@Observable
final class MediaCache {
    static let shared = MediaCache()
    static let thumbnailPixelSize = 512
    static let maxPixelSize = 2048
    /// Long side of the sharpest decode: 8192 px is about 180 MB for a 3:2 photo.
    static let maxSharpPixelSize = 8192
    static let sharpLimit = 6

    private var thumbnails: [URL: CGImage] = [:]
    private var images: [URL: CGImage] = [:]
    /// First frames of trimmed videos.
    private var trimmedPosters: [Poster: CGImage] = [:]
    /// Sharper decodes with the long side they were asked for.
    private var sharp: [URL: (image: CGImage, size: Int)] = [:]
    /// Media of the selected slide, and of it and its neighbours. Only these keep more than a thumbnail.
    @ObservationIgnored private var current: Set<URL> = []
    @ObservationIgnored private var nearby: Set<URL> = []
    @ObservationIgnored private var loadingThumbnails: Set<URL> = []
    @ObservationIgnored private var loading: Set<URL> = []
    @ObservationIgnored private var loadingSharp: [URL: Int] = [:]
    @ObservationIgnored private var cameras: [URL: CameraInfo] = [:]
    @ObservationIgnored private var loadingPosters: Set<Poster> = []

    private struct Poster: Hashable {
        let url: URL
        let time: Double
    }

    /// Small version for the filmstrip; `nil` until it's decoded.
    func thumbnail(for url: URL) -> CGImage? {
        if let image = thumbnails[url] { return image }
        if loadingThumbnails.insert(url).inserted {
            Task {
                await preload(url)
                loadingThumbnails.remove(url)
            }
        }
        return nil
    }

    /// Returns the preview if decoded; otherwise starts decoding and returns the thumbnail until it lands.
    func image(for url: URL) -> CGImage? {
        if let image = images[url] { return image }
        load(url)
        return thumbnail(for: url)
    }

    /// The thumbnail for `small` drawings, otherwise the preview.
    func image(for url: URL, small: Bool) -> CGImage? {
        small ? thumbnail(for: url) : image(for: url)
    }

    /// The preview of a slot's photo or video. A trimmed video shows the frame it starts at,
    /// and its very first one until that lands.
    func image(for media: Media, at url: URL, small: Bool) -> CGImage? {
        guard media.startTime > 0 else { return image(for: url, small: small) }
        let poster = Poster(url: url, time: media.startTime)
        if let image = trimmedPosters[poster] { return image }
        if loadingPosters.insert(poster).inserted {
            Task {
                await preloadPoster(url, time: poster.time)
                loadingPosters.remove(poster)
            }
        }
        return image(for: url, small: small)
    }

    /// Decodes the frame a trimmed video starts at, so the slot can switch to it without a flash.
    func preloadPoster(_ url: URL, time: Double) async {
        let poster = Poster(url: url, time: time)
        guard time > 0, trimmedPosters[poster] == nil else { return }
        let image = await Self.decode(url, time: time, maxPixelSize: Self.maxPixelSize)
        if let image { trimmedPosters[poster] = image }
    }

    /// Like `image(for:)`, but sharp enough for `pixels` on the long side: decodes a bigger
    /// version when the preview falls short and shows the preview until it lands.
    func image(for url: URL, pixels: Double) -> CGImage? {
        guard let preview = image(for: url) else { return nil }
        // A preview smaller than the limit is already the whole photo, or still the thumbnail.
        guard max(preview.width, preview.height) >= Self.maxPixelSize, pixels > Double(Self.maxPixelSize) * 1.1 else {
            return sharp[url]?.image ?? preview
        }
        // Powers of two, so a pinch decodes a few times instead of on every step.
        var size = Self.maxPixelSize * 2
        while Double(size) < pixels, size < Self.maxSharpPixelSize { size *= 2 }
        if let entry = sharp[url] {
            // Asked for at least this much, or the decode came back smaller: the whole photo.
            let whole = max(entry.image.width, entry.image.height) < entry.size
            if entry.size >= size || whole { return entry.image }
        }
        loadSharp(url, size: size)
        return sharp[url]?.image ?? preview
    }

    /// Sets which slides are on screen or one step away. Frees the previews of all others and
    /// decodes the neighbours ahead of time, so switching slides shows them right away.
    func show(current: Set<URL>, neighbours: Set<URL>) {
        let nearby = current.union(neighbours)
        guard current != self.current || nearby != self.nearby else { return }
        self.current = current
        self.nearby = nearby
        if sharp.keys.contains(where: { !current.contains($0) }) { sharp = sharp.filter { current.contains($0.key) } }
        if images.keys.contains(where: { !nearby.contains($0) }) { images = images.filter { nearby.contains($0.key) } }
        current.forEach(load)
        neighbours.forEach(load)
    }

    /// Frees everything when a project closes.
    func clear() {
        show(current: [], neighbours: [])
        thumbnails = [:]
        trimmedPosters = [:]
        cameras = [:]
    }

    /// Camera, lens and date from the photo's EXIF, read once per file.
    func camera(for url: URL) -> CameraInfo {
        if let info = cameras[url] { return info }
        let info = CameraInfo(url: url)
        cameras[url] = info
        return info
    }

    /// Decodes the thumbnail ahead of time, so a dropped file shows up without a loading flash.
    func preload(_ url: URL) async {
        guard thumbnails[url] == nil else { return }
        if let image = await Self.decode(url, maxPixelSize: Self.thumbnailPixelSize) { thumbnails[url] = image }
    }

    private func load(_ url: URL) {
        guard images[url] == nil, loading.insert(url).inserted else { return }
        Task {
            let image = await Self.decode(url, maxPixelSize: Self.maxPixelSize)
            loading.remove(url)
            // The user may have moved on to another slide meanwhile.
            if let image, nearby.contains(url) { images[url] = image }
        }
    }

    private func loadSharp(_ url: URL, size: Int) {
        // Past the limit a photo keeps its preview. Swapping out another one on screen would make
        // that one decode again, and so on without end.
        guard sharp[url] != nil || sharp.count < Self.sharpLimit else { return }
        guard (loadingSharp[url] ?? 0) < size else { return }
        loadingSharp[url] = size
        Task {
            let image = await Self.decode(url, maxPixelSize: size)
            guard loadingSharp[url] == size else { return }
            loadingSharp[url] = nil
            guard let image, current.contains(url), sharp[url] != nil || sharp.count < Self.sharpLimit else { return }
            sharp[url] = (image, size)
        }
    }

    @concurrent
    private static func decode(_ url: URL, time: Double = 0, maxPixelSize: Int) async -> CGImage? {
        await MediaLoader.preview(at: url, time: time, maxPixelSize: maxPixelSize)
    }
}

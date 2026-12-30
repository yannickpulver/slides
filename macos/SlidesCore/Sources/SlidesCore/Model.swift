import Foundation

/// A carousel: an ordered list of slides in one format.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public var version = 1
    public var id = UUID()
    public var name: String
    public var format: Format = .portrait4x3
    public var slides: [Slide] = [Slide()]
    /// Text for the post. Optional, so projects from before it still open.
    public var caption: String?
    /// Every slide has its own caption (`Slide.caption`) instead of one for the post. Switching keeps both texts.
    /// Optional, so projects from before it still open.
    public var captionPerSlide: Bool?

    /// Instagram's caption limit, in characters.
    public static let maxCaption = 2200

    public init(name: String) {
        self.name = name
    }

    /// Exported frames over all slides: a panorama of 3 counts as 3.
    public var frameCount: Int { slides.reduce(0) { $0 + $1.span } }
}

extension [Slide] {
    /// Position of a slide's first frame in the carousel, from 1. A panorama of 3 counts as 3.
    public func frameNumber(of id: Slide.ID) -> Int {
        prefix { $0.id != id }.reduce(1) { $0 + $1.span }
    }
}

/// Size of one frame at 1x. Exports run at 2x to 4x: 4x of 3:4 is 3072 × 4096,
/// the largest photo Instagram keeps (4096 px long side).
public enum Format: String, Codable, CaseIterable, Sendable {
    case portrait4x3
    case portrait16x9
    case landscape4x3

    public var width: Double {
        switch self {
        case .portrait4x3: 768
        case .portrait16x9: 576
        case .landscape4x3: 1024
        }
    }

    public var height: Double {
        switch self {
        case .landscape4x3: 768
        default: 1024
        }
    }

    /// The longer side; film edges scale with it so portrait and landscape frames get the same edge.
    public var longSide: Double { max(width, height) }

    public var label: String {
        switch self {
        case .portrait4x3: "3:4"
        case .portrait16x9: "9:16"
        case .landscape4x3: "4:3"
        }
    }
}

/// How many rows of photos a slide stacks vertically.
public enum Layout: Int, Codable, CaseIterable, Sendable {
    case single = 1
    case two = 2
    case three = 3
    case four = 4
    case five = 5
    case six = 6

    public var slotCount: Int { rawValue }
}

public struct Slide: Codable, Equatable, Sendable, Identifiable {
    public static let maxSpan = 6
    public static let maxColumns = 5

    public var id = UUID()
    /// Rows of photos.
    public var layout: Layout = .single
    /// Photos side by side in each row. Only 1 in a panorama.
    public var columns = 1
    /// Frames this slide covers. 2...6 makes a panorama; only with `.single`.
    public var span = 1
    /// One entry per slot, row by row (`slotCount`); `nil` is an empty slot.
    public var slots: [Media?] = [nil]
    public var style = SlideStyle()
    /// Set once the layout is picked by hand. Until then, drops grow the layout.
    public var layoutChosen = false
    /// Free text, free photos and gradients over the slot photos, back to front.
    public var freeItems: [FreeItem] = []
    /// Text for the post about this slide, used when the project has a caption per slide. Not drawn on the slide.
    public var caption: String?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case id, layout, columns, span, slots, style, layoutChosen, freeItems, caption
        /// Before free photos, only text sat on top.
        case texts
    }

    /// Projects from before text have no `texts`, from before columns no `columns`,
    /// from before free photos `texts` instead of `freeItems`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        layout = try c.decode(Layout.self, forKey: .layout)
        columns = try c.decodeIfPresent(Int.self, forKey: .columns) ?? 1
        span = try c.decode(Int.self, forKey: .span)
        slots = try c.decode([Media?].self, forKey: .slots)
        style = try c.decode(SlideStyle.self, forKey: .style)
        layoutChosen = try c.decodeIfPresent(Bool.self, forKey: .layoutChosen) ?? false
        caption = try c.decodeIfPresent(String.self, forKey: .caption)
        if let items = try c.decodeIfPresent([FreeItem].self, forKey: .freeItems) {
            freeItems = items
        } else {
            freeItems = (try c.decodeIfPresent([TextBox].self, forKey: .texts) ?? []).map(FreeItem.text)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(layout, forKey: .layout)
        try c.encode(columns, forKey: .columns)
        try c.encode(span, forKey: .span)
        try c.encode(slots, forKey: .slots)
        try c.encode(style, forKey: .style)
        try c.encode(layoutChosen, forKey: .layoutChosen)
        try c.encode(freeItems, forKey: .freeItems)
        try c.encodeIfPresent(caption, forKey: .caption)
    }

    /// The free text boxes, back to front.
    public var texts: [TextBox] {
        freeItems.compactMap { if case .text(let box) = $0 { box } else { nil } }
    }

    public var isPanorama: Bool { span > 1 }
    public var slotCount: Int { layout.slotCount * columns }
    public var mediaCount: Int { slots.compactMap(\.self).count }
    public var hasVideo: Bool { slots.contains { $0?.kind == .video } }
}

public struct Media: Codable, Equatable, Sendable {
    /// File name inside the project's `media/` folder.
    public var file: String
    public var kind: Kind
    public var crop = Crop()
    /// Path of the file it was imported from. Optional, so projects from before it still open.
    public var origin: String?
    /// The part of a video that plays and exports; nil = all of it.
    public var trim: Trim?

    public init(file: String, kind: Kind, crop: Crop = Crop(), origin: String? = nil, trim: Trim? = nil) {
        self.file = file
        self.kind = kind
        self.crop = crop
        self.origin = origin
        self.trim = trim
    }

    /// Where a video starts, in seconds. Its poster is this frame.
    public var startTime: Double { trim?.start ?? 0 }

    /// Tells the pixels of one video trimmed two ways apart; otherwise the file name.
    var imageKey: String { trim.map { "\(file)#\($0.start)-\($0.end)" } ?? file }

    public enum Kind: String, Codable, Sendable {
        case image
        case video
    }
}

/// Start and end of a trimmed video, in seconds of the file.
public struct Trim: Codable, Equatable, Hashable, Sendable {
    /// Shortest part that can be left.
    public static let minLength = 0.5

    public var start: Double
    public var end: Double

    /// Keeps the part inside the video and at least `minLength` long. Nil when it's the whole video.
    public init?(start: Double, end: Double, duration: Double) {
        let start = min(max(start, 0), max(duration - Self.minLength, 0))
        let end = min(max(end, start + Self.minLength), duration)
        // Less than half a frame off either side is no trim.
        guard start > 0.015 || end < duration - 0.015 else { return nil }
        self.start = start
        self.end = end
    }

    public var length: Double { end - start }
}

/// Pan, zoom and rotation of a photo. Pan and zoom apply in fill mode, rotation in both.
public struct Crop: Codable, Equatable, Sendable {
    public static let maxZoom = 5.0
    public static let maxAngle = 45.0

    /// Shift of the photo center, as a share of the visible slot area (-0.5...0.5 typical).
    public var x = 0.0
    public var y = 0.0
    /// 1 = photo just covers the slot.
    public var zoom = 1.0
    /// Rotation in degrees, clockwise, within ±`maxAngle`.
    public var angle = 0.0

    public init(x: Double = 0, y: Double = 0, zoom: Double = 1, angle: Double = 0) {
        self.x = x
        self.y = y
        self.zoom = zoom
        self.angle = angle
    }

    enum CodingKeys: String, CodingKey {
        case x, y, zoom, angle
    }

    /// Projects from before rotation have no `angle`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        zoom = try c.decode(Double.self, forKey: .zoom)
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
    }
}

public enum Fit: String, Codable, Sendable {
    /// Photo covers the slot and can be panned and zoomed.
    case fill
    /// Whole photo visible.
    case full
}

public struct SlideStyle: Codable, Equatable, Sendable {
    public static let maxBorder = 170.0
    public static let maxGap = 85.0
    public static let maxBlur = 70.0

    public var fit: Fit = .fill
    /// Inset around each photo, in 1x pixels.
    public var border = 0.0
    /// Space between photos, in 1x pixels.
    public var gap = 0.0
    public var color: RGB = .white
    /// File name inside `media/`.
    public var backgroundImage: String?
    /// Blur radius of the background image, in 1x pixels.
    public var blur = 0.0
    public var filmEdge: FilmEdge?
    /// Tint of the film edge; nil takes the edge's own color.
    public var filmEdgeColor: RGB?
    /// Thickness of the film edge, in 1x pixels; nil takes the edge's own.
    public var filmEdgeWidth: Double?
    /// Height of the instant film's wide foot, in 1x pixels; nil takes the edge's own.
    public var filmEdgeFoot: Double?
    /// Each slot shows its whole photo, dimmed, with the crop as a bright box and a thirds grid.
    public var showCrop = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case fit, border, gap, color, backgroundImage, blur, filmEdge, filmEdgeColor, filmEdgeWidth, filmEdgeFoot, showCrop
    }

    /// Missing or unknown values fall back to the defaults, so an older project still opens.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fit = (try? c.decodeIfPresent(Fit.self, forKey: .fit)) ?? .fill
        border = (try? c.decodeIfPresent(Double.self, forKey: .border)) ?? 0
        gap = (try? c.decodeIfPresent(Double.self, forKey: .gap)) ?? 0
        color = (try? c.decodeIfPresent(RGB.self, forKey: .color)) ?? .white
        backgroundImage = try? c.decodeIfPresent(String.self, forKey: .backgroundImage)
        blur = (try? c.decodeIfPresent(Double.self, forKey: .blur)) ?? 0
        filmEdge = try? c.decodeIfPresent(FilmEdge.self, forKey: .filmEdge)
        filmEdgeColor = try? c.decodeIfPresent(RGB.self, forKey: .filmEdgeColor)
        filmEdgeWidth = try? c.decodeIfPresent(Double.self, forKey: .filmEdgeWidth)
        filmEdgeFoot = try? c.decodeIfPresent(Double.self, forKey: .filmEdgeFoot)
        showCrop = (try? c.decodeIfPresent(Bool.self, forKey: .showCrop)) ?? false
    }

    /// The color the film edge is drawn in, or nil without a film edge.
    public var filmEdgeTint: RGB? { filmEdge.map { filmEdgeColor ?? $0.color } }

    /// Picks an edge with its own color and sizes.
    public mutating func choose(_ edge: FilmEdge?) {
        filmEdge = edge
        filmEdgeColor = nil
        filmEdgeWidth = nil
        filmEdgeFoot = nil
    }

    /// The film edge's thickness within its range, or nil without a film edge.
    public var filmEdgeThickness: Double? {
        filmEdge.map { clamp(filmEdgeWidth ?? $0.width, $0.widthRange.lowerBound, $0.widthRange.upperBound) }
    }

    /// The foot's height within its range, or nil on edges without one.
    public var filmEdgeFootHeight: Double? {
        guard let foot = filmEdge?.foot else { return nil }
        return clamp(filmEdgeFoot ?? foot, FilmEdge.footRange.lowerBound, FilmEdge.footRange.upperBound)
    }

    /// Space the film edge takes around the photos. The thin gate edges lie on the photo and take none.
    var filmEdgeInsets: FrameInsets {
        guard let filmEdge, filmEdge.isFrame, let width = filmEdgeThickness else { return .zero }
        // Roll film needs a wider strip for the edge print.
        return FrameInsets(top: width, left: filmEdge == .roll ? width * 1.5 : width, bottom: filmEdgeFootHeight ?? width, right: width)
    }
}

public struct RGB: Codable, Equatable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let white = RGB(r: 1, g: 1, b: 1)
    public static let black = RGB(r: 0, g: 0, b: 0)
}

/// Film edge around the visible photos.
///
/// White and black are thin film-gate masks lying on the photo (from the "Film mask/thin" set in Figma).
/// Roll and instant are frames next to the photo, drawn by `FilmFrame`.
///
/// Only a mask's alpha counts: the edge is drawn in `SlideStyle.filmEdgeTint`.
///
/// The mask is drawn in nine pieces: corners and edge thickness keep the size they have
/// on one frame, only the edges grow. So a panorama gets the same edge as a single frame.
public enum FilmEdge: String, Codable, CaseIterable, Sendable {
    case gateWhite = "gate_white"
    case gateBlack = "gate_black"
    case roll
    case instant

    public var name: String {
        switch self {
        case .gateWhite: "White"
        case .gateBlack: "Black"
        case .roll: "Roll"
        case .instant: "Instant"
        }
    }

    /// A frame the photos sit in, instead of a mask lying on them.
    public var isFrame: Bool { self == .roll || self == .instant }

    /// Default thickness, in 1x pixels.
    public var width: Double {
        switch self {
        case .gateWhite, .gateBlack: 7
        case .roll: 30
        case .instant: 34
        }
    }

    public var widthRange: ClosedRange<Double> { isFrame ? 12...80 : 3...30 }

    /// Default height of the wide bottom margin.
    public var foot: Double? { self == .instant ? 124 : nil }

    public static let footRange = 12.0...240.0

    /// Default tint: white and black as the background swatches, film base and photo paper for the frames.
    public var color: RGB {
        switch self {
        case .gateWhite: .white
        case .gateBlack: .black
        case .roll: RGB(r: 0.075, g: 0.063, b: 0.055)
        case .instant: RGB(r: 0.965, g: 0.953, b: 0.918)
        }
    }

    /// Bundled 3072 × 4096 portrait mask for one 3:4 frame; nil for frames.
    public var url: URL? {
        isFrame ? nil : Bundle.module.url(forResource: "\(rawValue)_portrait", withExtension: "png", subdirectory: "FilmEdges")
    }

    /// Share of the mask height that holds a corner. The edge itself is about 1 %.
    static let cap = 0.05

    /// Pieces to draw the mask over `rect`: `source` in mask pixels (y down), `target` in `rect`'s units.
    ///
    /// `frameHeight` is one frame's long side in `rect`'s units; it sets how thick corners and edges are,
    /// and `thickness` scales them from there.
    public static func pieces(maskSize: CGSize, in rect: CGRect, frameHeight: Double, thickness: Double = 1) -> [(source: CGRect, target: CGRect)] {
        let c = (maskSize.height * cap).rounded()
        guard rect.width > 0, rect.height > 0, maskSize.width > 2 * c, maskSize.height > 2 * c else { return [] }
        // Corners as on one frame, but never more than half the rect.
        let t = min(c * frameHeight * thickness / maskSize.height, rect.width / 2, rect.height / 2)
        let mw = maskSize.width, mh = maskSize.height
        let sx = [0, c, mw - c, mw]
        let sy = [0, c, mh - c, mh]
        let tx = [rect.minX, rect.minX + t, rect.maxX - t, rect.maxX]
        let ty = [rect.minY, rect.minY + t, rect.maxY - t, rect.maxY]
        var result: [(CGRect, CGRect)] = []
        for row in 0..<3 {
            for column in 0..<3 where !(row == 1 && column == 1) {
                let source = CGRect(x: sx[column], y: sy[row], width: sx[column + 1] - sx[column], height: sy[row + 1] - sy[row])
                let target = CGRect(x: tx[column], y: ty[row], width: tx[column + 1] - tx[column], height: ty[row + 1] - ty[row])
                if target.width > 0, target.height > 0 { result.append((source, target)) }
            }
        }
        return result
    }
}

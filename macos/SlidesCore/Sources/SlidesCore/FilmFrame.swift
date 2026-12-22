import CoreGraphics
import CoreText
import Foundation

/// Space a film frame takes around the photos, in 1x pixels.
public struct FrameInsets: Equatable, Sendable {
    public var top = 0.0
    public var left = 0.0
    public var bottom = 0.0
    public var right = 0.0

    public static let zero = FrameInsets()

    func scaled(_ factor: Double) -> FrameInsets {
        FrameInsets(top: top * factor, left: left * factor, bottom: bottom * factor, right: right * factor)
    }
}

/// Draws the frames that sit around the photos (roll film, instant film) as shapes.
///
/// Everything is in 1x pixels in a y-down context, so the editor and the export share it,
/// and any width or panorama gets the same grain and the same rough edge, never a stretched one.
public enum FilmFrame {
    /// How far the frame reaches over the photo and past the slide, so no background shines through
    /// where an edge falls between two pixels.
    public static let overlap = 1.0

    /// `rect` is the outer edge of the frame, from `SlideLayout.filmEdgeRect`; `canvas` is the whole slide.
    public static func draw(_ edge: FilmEdge, tint: RGB, insets: FrameInsets, frameNumber: Int, in rect: CGRect, canvas: CGRect, context: CGContext) {
        let window = CGRect(
            x: rect.minX + insets.left,
            y: rect.minY + insets.top,
            width: rect.width - insets.left - insets.right,
            height: rect.height - insets.top - insets.bottom
        ).insetBy(dx: overlap, dy: overlap)
        guard edge.isFrame, !rect.isEmpty, window.width > 1, window.height > 1 else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let rect = bleeding(rect, past: canvas)
        let opening = edge == .instant ? CGPath(roundedRect: window, cornerWidth: 6, cornerHeight: 6, transform: nil) : gateOpening(window)
        context.addRect(rect)
        context.addPath(opening)
        context.clip(using: .evenOdd)
        context.setFillColor(tint.cgColor)
        context.fill(rect)
        drawGrain(in: rect, context: context)

        if edge == .instant {
            drawPaperRelief(opening: opening, window: window, insets: insets, in: rect, context: context)
        } else {
            drawEdgePrint(strip: insets.left, number: frameNumber, in: rect, context: context)
        }
    }

    /// `rect`, pushed out by the overlap on the sides that lie on the slide's edge.
    private static func bleeding(_ rect: CGRect, past canvas: CGRect) -> CGRect {
        let left = rect.minX - canvas.minX < 0.01 ? overlap : 0, right = canvas.maxX - rect.maxX < 0.01 ? overlap : 0
        let top = rect.minY - canvas.minY < 0.01 ? overlap : 0, bottom = canvas.maxY - rect.maxY < 0.01 ? overlap : 0
        return CGRect(x: rect.minX - left, y: rect.minY - top, width: rect.width + left + right, height: rect.height + top + bottom)
    }

    // MARK: - Roll film

    /// The camera's film gate: straight but a touch crooked, slightly rough, with a few burrs.
    /// It only ever reaches into the photo, so no gap opens next to it.
    private static func gateOpening(_ window: CGRect) -> CGPath {
        let radius = min(5, window.width / 4, window.height / 4)
        let corners = [
            CGPoint(x: window.minX, y: window.minY), CGPoint(x: window.maxX, y: window.minY),
            CGPoint(x: window.maxX, y: window.maxY), CGPoint(x: window.minX, y: window.maxY),
        ]
        let path = CGMutablePath()
        for side in 0..<4 {
            let start = corners[side], end = corners[(side + 1) % 4]
            let length = hypot(end.x - start.x, end.y - start.y)
            let along = CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length)
            let inward = CGPoint(x: -along.y, y: along.x)
            func point(_ s: Double) -> CGPoint {
                let depth = roughness(s, length: length, side: side)
                return CGPoint(x: start.x + along.x * s + inward.x * depth, y: start.y + along.y * s + inward.y * depth)
            }
            if side == 0 { path.move(to: point(radius)) } else { path.addQuadCurve(to: point(radius), control: start) }
            for s in stride(from: radius + 0.5, to: length - radius, by: 0.5) { path.addLine(to: point(s)) }
            path.addLine(to: point(length - radius))
        }
        path.addQuadCurve(to: CGPoint(x: window.minX + radius, y: window.minY + roughness(radius, length: window.width, side: 0)), control: corners[0])
        path.closeSubpath()
        return path
    }

    /// How far the gate reaches into the photo at `s` along a side.
    private static func roughness(_ s: Double, length: Double, side: Int) -> Double {
        let seed = UInt64(side) * 101 + 7
        let tilt = 1.4 * (side.isMultiple(of: 2) ? s / length : 1 - s / length)
        let waves = 0.9 * noise(s / 34, seed: seed) + 0.5 * noise(s / 6, seed: seed + 1) + 0.25 * noise(s / 2, seed: seed + 2)
        // About one burr every 300 px, somewhere in its stretch.
        let stretch = (s / 300).rounded(.down)
        let center = (stretch + 0.2 + 0.6 * random(Int(stretch), seed: seed + 3)) * 300
        let burr = 1.8 * exp(-pow((s - center) / 2.4, 2))
        return tilt + waves + burr
    }

    /// Frame numbers and film name along the left strip, reading upwards.
    private static func drawEdgePrint(strip: Double, number: Int, in rect: CGRect, context: CGContext) {
        let size = min(strip * 0.5, rect.height * 0.04)
        let color = CGColor(srgbRed: 0.9, green: 0.65, blue: 0.32, alpha: 0.88)
        let marks: [(position: Double, text: String, size: Double, arrow: Bool)] = [
            (0.12, "\(number)", size, true), (0.40, "SAFETY  FILM", size * 0.75, false), (0.65, "\(number)A", size, true), (0.87, "400", size * 0.75, false),
        ]
        for mark in marks {
            let font = CTFontCreateWithName("DINCondensed-Bold" as CFString, mark.size, nil)
            let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
            guard let string = CFAttributedStringCreate(nil, mark.text as CFString, attributes) else { continue }
            let line = CTLineCreateWithAttributedString(string)
            let cap = CTFontGetCapHeight(font)
            context.saveGState()
            context.translateBy(x: rect.minX + strip / 2, y: rect.maxY - rect.height * mark.position)
            context.rotate(by: -.pi / 2)
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: 0, y: cap / 2)
            CTLineDraw(line, context)
            if mark.arrow {
                let x = CTLineGetTypographicBounds(line, nil, nil, nil) + size * 0.3
                context.addLines(between: [CGPoint(x: x, y: -cap * 0.4), CGPoint(x: x + cap * 0.75, y: 0), CGPoint(x: x, y: cap * 0.4)])
                context.setFillColor(color)
                context.fillPath()
            }
            context.restoreGState()
        }
    }

    // MARK: - Instant film

    /// The pressed rim around the picture and the crease above the wide foot.
    private static func drawPaperRelief(opening: CGPath, window: CGRect, insets: FrameInsets, in rect: CGRect, context: CGContext) {
        for (width, alpha) in [(9.0, 0.025), (5.0, 0.04), (2.0, 0.10)] {
            context.addPath(opening)
            context.setStrokeColor(CGColor(gray: 0, alpha: alpha))
            context.setLineWidth(width)
            context.strokePath()
        }
        if insets.bottom > insets.top + 20 {
            let y = window.maxY + 12
            context.setFillColor(CGColor(gray: 0, alpha: 0.035))
            context.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: 2))
            context.setFillColor(CGColor(gray: 1, alpha: 0.25))
            context.fill(CGRect(x: rect.minX, y: y + 2, width: rect.width, height: 1))
        }
    }

    // MARK: - Texture

    private static func drawGrain(in rect: CGRect, context: CGContext) {
        guard let grain else { return }
        context.saveGState()
        context.interpolationQuality = .medium
        context.clip(to: rect)
        let size = Double(grain.width) / 2
        for y in stride(from: rect.minY, to: rect.maxY, by: size) {
            for x in stride(from: rect.minX, to: rect.maxX, by: size) {
                context.draw(grain, in: CGRect(x: x, y: y, width: size, height: size))
            }
        }
        context.restoreGState()
    }

    /// Faint black and white specks with soft clouds, seamless at the tile's edges.
    private static let grain: CGImage? = {
        let n = 1024
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        func cloud(_ x: Int, _ y: Int, cell: Int, seed: UInt64) -> Double {
            let cells = n / cell
            let (cx, cy) = (x / cell, y / cell)
            func corner(_ dx: Int, _ dy: Int) -> Double { random((cx + dx) % cells + (cy + dy) % cells * cells, seed: seed) }
            let u = smooth(Double(x % cell) / Double(cell)), v = smooth(Double(y % cell) / Double(cell))
            return (corner(0, 0) * (1 - u) + corner(1, 0) * u) * (1 - v) + (corner(0, 1) * (1 - u) + corner(1, 1) * u) * v - 0.5
        }
        for y in 0..<n {
            for x in 0..<n {
                let value = 0.055 * (random(y * n + x, seed: 11) - 0.5) + 0.03 * cloud(x, y, cell: 8, seed: 12) + 0.03 * cloud(x, y, cell: 128, seed: 13)
                let alpha = UInt8(min(abs(value) * 255, 255).rounded())
                let i = (y * n + x) * 4
                // Premultiplied: white specks carry their alpha, black ones stay 0.
                let level = value > 0 ? alpha : 0
                (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]) = (level, level, level, alpha)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }()

    /// The same 0..<1 for the same input on every run, so the editor and the export match.
    private static func random(_ index: Int, seed: UInt64) -> Double {
        var z = UInt64(bitPattern: Int64(index)) &+ seed &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    private static func noise(_ x: Double, seed: UInt64) -> Double {
        let cell = x.rounded(.down)
        let t = smooth(x - cell)
        return random(Int(cell), seed: seed) * (1 - t) + random(Int(cell) + 1, seed: seed) * t
    }
}

import CoreGraphics
import Foundation

/// A soft blend between two colors over the whole canvas, usually from a color to nothing, so text on a photo stays readable.
/// Its two ends set where it starts, how long it is and which way it runs. They can sit next to the canvas, see `reach`.
public struct FreeGradient: Codable, Equatable, Sendable, Identifiable {
    public enum Shape: String, Codable, CaseIterable, Sendable {
        /// Runs straight from start to end.
        case linear
        /// Runs from the start outward in a circle through the end.
        case radial
    }

    /// One end of the gradient. The canvas beyond it keeps its color.
    public struct Stop: Codable, Equatable, Sendable {
        /// In 1x pixels on the slide's canvas (a panorama's whole width).
        public var x: Double
        public var y: Double
        public var color: RGB
        /// In %, 0...100.
        public var opacity: Double

        public init(x: Double, y: Double, color: RGB = .black, opacity: Double) {
            self.x = x
            self.y = y
            self.color = color
            self.opacity = opacity
        }

        public var point: CGPoint { CGPoint(x: x, y: y) }
    }

    public var id = UUID()
    public var shape = Shape.linear
    public var start: Stop
    public var end: Stop

    public init(shape: Shape = .linear, start: Stop, end: Stop) {
        self.shape = shape
        self.start = start
        self.end = end
    }

    /// Black at the bottom of `canvas`, gone a bit above its middle.
    public init(in canvas: CGRect) {
        start = Stop(x: canvas.midX, y: canvas.maxY, opacity: 70)
        end = Stop(x: canvas.midX, y: (canvas.maxY - canvas.height * 0.55).rounded(), opacity: 0)
    }

    /// Swaps the colors of the two ends.
    public mutating func flip() {
        swap(&start.color, &end.color)
        swap(&start.opacity, &end.opacity)
    }

    /// How far the ends can go: one canvas further on each side.
    public static func reach(of canvas: CGRect) -> CGRect {
        canvas.insetBy(dx: -canvas.width, dy: -canvas.height)
    }

    /// Moves both ends by the same amount, as far as both stay within reach of `canvas`.
    public mutating func move(dx: Double, dy: Double, in canvas: CGRect) {
        let reach = Self.reach(of: canvas)
        let dx = clamp(dx, reach.minX - min(start.x, end.x), reach.maxX - max(start.x, end.x))
        let dy = clamp(dy, reach.minY - min(start.y, end.y), reach.maxY - max(start.y, end.y))
        start.x += dx
        end.x += dx
        start.y += dy
        end.y += dy
    }

    /// Keeps both ends within reach of `canvas`. An end that was on the canvas while it was still `previous`
    /// stays on it, so a gradient at the bottom is still there in a lower format.
    mutating func keep(in canvas: CGRect, previous: CGRect) {
        for stop in [\FreeGradient.start, \.end] {
            let point = self[keyPath: stop].point
            // Not `contains`: that leaves out the right and bottom edge.
            let wasOn = point.x >= previous.minX && point.x <= previous.maxX && point.y >= previous.minY && point.y <= previous.maxY
            let limit = wasOn ? canvas : Self.reach(of: canvas)
            self[keyPath: stop].x = clamp(point.x, limit.minX, limit.maxX)
            self[keyPath: stop].y = clamp(point.y, limit.minY, limit.maxY)
        }
    }

    /// Fills the context's clip area, in 1x canvas units.
    public func draw(in context: CGContext) {
        guard let gradient = cgGradient else { return }
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        // Two ends on the same spot have no direction: 1 px apart they make a hard edge.
        let length = hypot(end.x - start.x, end.y - start.y)
        let last = length < 1 ? CGPoint(x: start.x, y: start.y + 1) : end.point
        switch shape {
        case .linear:
            context.drawLinearGradient(gradient, start: start.point, end: last, options: options)
        case .radial:
            context.drawRadialGradient(gradient, startCenter: start.point, startRadius: 0, endCenter: start.point, endRadius: max(length, 1), options: options)
        }
    }

    /// Eased at both ends, so no line shows where the gradient starts and stops.
    private var cgGradient: CGGradient? {
        let steps = 32
        let colors = (0...steps).map { step -> CGColor in
            let t = Double(step) / Double(steps)
            return color(at: t * t * (3 - 2 * t))
        }
        let locations = (0...steps).map { CGFloat($0) / CGFloat(steps) }
        return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: locations)
    }

    /// The blend `share` (0...1) of the way to the end. Each color counts by its opacity,
    /// so fading out to a transparent white doesn't turn gray halfway.
    private func color(at share: Double) -> CGColor {
        let a = start.opacity / 100 * (1 - share), b = end.opacity / 100 * share
        let alpha = a + b
        let endShare = alpha > 0 ? b / alpha : (end.opacity > start.opacity ? 1 : 0)
        func mix(_ channel: KeyPath<RGB, Double>) -> Double {
            start.color[keyPath: channel] * (1 - endShare) + end.color[keyPath: channel] * endShare
        }
        return CGColor(srgbRed: mix(\.r), green: mix(\.g), blue: mix(\.b), alpha: alpha)
    }
}

extension Slide {
    public var gradients: [FreeGradient] {
        freeItems.compactMap { if case .gradient(let gradient) = $0 { gradient } else { nil } }
    }

    /// Adds a gradient right behind the text, over the photos, and returns its id.
    @discardableResult
    public mutating func addGradient(_ gradient: FreeGradient) -> FreeGradient.ID {
        let firstText = freeItems.firstIndex { if case .text = $0 { true } else { false } }
        freeItems.insert(.gradient(gradient), at: firstText ?? freeItems.count)
        return gradient.id
    }

    public mutating func updateGradient(_ id: FreeGradient.ID, _ change: (inout FreeGradient) -> Void) {
        guard let index = freeItems.firstIndex(where: { $0.id == id }), case .gradient(var gradient) = freeItems[index] else { return }
        change(&gradient)
        gradient.start.opacity = clamp(gradient.start.opacity, 0, 100)
        gradient.end.opacity = clamp(gradient.end.opacity, 0, 100)
        freeItems[index] = .gradient(gradient)
    }
}

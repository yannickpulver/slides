import SlidesCore
import SwiftUI

/// The two ends of the selected gradient with a line between them, like in Figma. Dragging an end
/// sets where the gradient starts or stops; dragging the line moves both. An end snaps straight
/// above, below or beside the other one, and to the slide's edges.
///
/// The ends can sit next to the slide. One further out than the area shows stays at the area's edge,
/// so it can always be grabbed.
///
/// A gradient covers the whole slide, so it takes no clicks itself: the photos below stay reachable.
struct GradientHandles: View {
    let editor: EditorModel
    let slide: Slide
    let gradient: FreeGradient
    let canvas: CGRect
    let scale: Double
    /// The slide's top-left corner in the area around it, and that area's size, in points.
    let origin: CGPoint
    let area: CGSize

    /// The gradient as it was when a drag started.
    @State private var dragStart: FreeGradient?

    private static let space = "gradient"

    var body: some View {
        let start = position(of: gradient.start), end = position(of: gradient.end)
        let line = Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        ZStack(alignment: .topLeading) {
            line.stroke(.white, lineWidth: 1.5)
                .shadow(color: .black.opacity(0.6), radius: 1.5)
                .contentShape(line.strokedPath(StrokeStyle(lineWidth: 14)))
                .gesture(drag { before, translation in
                    editor.updateGradient(gradient.id, in: slide.id, "move") {
                        $0 = before
                        $0.move(dx: translation.width.rounded(), dy: translation.height.rounded(), in: canvas)
                    }
                })
                .pointerStyle(.grabIdle)
            handle(\.end, opposite: \.start)
            handle(\.start, opposite: \.end)
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .contextMenu {
            Button("Flip Gradient") { editor.updateGradient(gradient.id, in: slide.id) { $0.flip() } }
            Divider()
            ArrangeMenu(editor: editor, slide: slide, id: gradient.id)
        }
    }

    /// Where an end shows in the area.
    private func position(of stop: FreeGradient.Stop) -> CGPoint {
        let margin = 12.0
        return CGPoint(
            x: max(margin, min(origin.x + stop.x * scale, area.width - margin)),
            y: max(margin, min(origin.y + stop.y * scale, area.height - margin))
        )
    }

    private func handle(_ stop: WritableKeyPath<FreeGradient, FreeGradient.Stop>, opposite: KeyPath<FreeGradient, FreeGradient.Stop>) -> some View {
        let value = gradient[keyPath: stop], position = position(of: value)
        return ZStack {
            // Gray behind a see-through color, so a transparent end looks different from a solid one.
            Circle().fill(Color(white: 0.6))
            Circle().fill(Color(value.color).opacity(value.opacity / 100))
            Circle().strokeBorder(.white, lineWidth: 2)
        }
        .frame(width: 16, height: 16)
        .shadow(color: .black.opacity(0.6), radius: 1.5)
        .padding(4)
        .contentShape(Circle())
        .gesture(drag { before, translation in
            let from = before[keyPath: stop], other = before[keyPath: opposite]
            let x = snap((from.x + translation.width).rounded(), to: [other.x, canvas.minX, canvas.maxX])
            let y = snap((from.y + translation.height).rounded(), to: [other.y, canvas.minY, canvas.maxY])
            editor.updateGradient(gradient.id, in: slide.id, "end") {
                $0[keyPath: stop].x = x
                $0[keyPath: stop].y = y
            }
        })
        .pointerStyle(.grabIdle)
        .offset(x: position.x - 12, y: position.y - 12)
    }

    private func snap(_ value: Double, to targets: [Double]) -> Double {
        targets.first { abs(value - $0) < 6 / scale } ?? value
    }

    /// Hands over the gradient from before the drag and how far it went, in 1x pixels.
    private func drag(_ change: @escaping (FreeGradient, CGSize) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let before = dragStart ?? gradient
                dragStart = before
                guard value.translation != .zero else { return }
                editor.drag { change(before, CGSize(width: value.translation.width / scale, height: value.translation.height / scale)) }
            }
            .onEnded { _ in dragStart = nil }
    }
}

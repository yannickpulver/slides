import SlidesCore
import SwiftUI

/// The two ends of the selected gradient with a line between them, like in Figma. Dragging an end
/// sets where the gradient starts or stops; dragging the line moves both. An end snaps straight
/// above, below or beside the other one.
///
/// A gradient covers the whole slide, so it takes no clicks itself: the photos below stay reachable.
struct GradientHandles: View {
    let editor: EditorModel
    let slide: Slide
    let gradient: FreeGradient
    let canvas: CGRect
    let scale: Double

    /// The gradient as it was when a drag started.
    @State private var dragStart: FreeGradient?

    private static let space = "gradient"

    var body: some View {
        let start = gradient.start.point.scaled(scale), end = gradient.end.point.scaled(scale)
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
        .frame(width: canvas.width * scale, height: canvas.height * scale, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .contextMenu {
            Button("Flip Gradient") { editor.updateGradient(gradient.id, in: slide.id) { $0.flip() } }
            Divider()
            ArrangeMenu(editor: editor, slide: slide, id: gradient.id)
        }
    }

    private func handle(_ stop: WritableKeyPath<FreeGradient, FreeGradient.Stop>, opposite: KeyPath<FreeGradient, FreeGradient.Stop>) -> some View {
        let value = gradient[keyPath: stop]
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
            let x = snap((from.x + translation.width).rounded(), to: other.x)
            let y = snap((from.y + translation.height).rounded(), to: other.y)
            editor.updateGradient(gradient.id, in: slide.id, "end") {
                $0[keyPath: stop].x = x
                $0[keyPath: stop].y = y
            }
        })
        .pointerStyle(.grabIdle)
        .offset(x: value.x * scale - 12, y: value.y * scale - 12)
    }

    private func snap(_ value: Double, to target: Double) -> Double {
        abs(value - target) < 6 / scale ? target : value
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

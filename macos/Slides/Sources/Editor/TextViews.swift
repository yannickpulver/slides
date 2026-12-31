import AppKit
import SlidesCore
import SwiftUI

/// Draws a slide's free text, free photos and gradients back to front with the export's code, so the screen matches the files.
struct FreeItemsDrawing: View {
    let items: [FreeItem]
    let scale: Double
    /// The box being edited, drawn by its text field instead.
    var hiddenText: TextBox.ID?
    /// Draws photos from their thumbnails.
    let small: Bool
    let mediaURL: (String) -> URL

    var body: some View {
        // Read the photos here, not in the canvas, so the view redraws when a decode lands.
        let images = Dictionary(items.compactMap { item -> (String, CGImage)? in
            guard case .photo(let photo) = item, let image = MediaCache.shared.image(for: mediaURL(photo.file), small: small) else { return nil }
            return (photo.file, image)
        }, uniquingKeysWith: { first, _ in first })
        Canvas { context, _ in
            context.withCGContext { cg in
                cg.interpolationQuality = .high
                cg.scaleBy(x: scale, y: scale)
                for item in items {
                    switch item {
                    case .text(let box): if box.id != hiddenText { TextRenderer.draw(box, in: cg) }
                    case .photo(let photo): photo.draw(images[photo.file], in: cg)
                    case .gradient(let gradient): gradient.draw(in: cg)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Select, move, resize and edit free text and free photos, and place new text with the text tool. Works like Figma:
/// click selects, drag moves (snapping to the centers), handles resize, a double-click edits text.
/// Hit areas follow the back-to-front order, so the front item takes the click.
struct FreeItemsOverlay: View {
    let editor: EditorModel
    let slide: Slide
    let layout: SlideLayout
    let scale: Double

    @State var guides: [Guide] = []
    @State private var newBox: CGRect?
    /// The text box a drag moves: the clicked one, or its copy on ⌥-drag.
    @State private var dragID: TextBox.ID?
    /// The text box as it was when a drag, resize, scale or turn started.
    @State private var textStart: TextBox?
    /// The photo as it was when a drag, resize or turn started.
    @State var photoStart: FreePhoto?

    static let space = "freeItems"

    var body: some View {
        ZStack(alignment: .topLeading) {
            if editor.placingText {
                placement
            }
            ForEach(slide.freeItems) { item in
                switch item {
                case .text(let box):
                    if box.id == editor.editingTextID {
                        editing(box)
                    } else {
                        frame(box)
                    }
                case .photo(let photo):
                    photoFrame(photo)
                case .gradient:
                    // Covers the whole slide; the inspector selects it, `GradientHandles` moves it.
                    EmptyView()
                }
            }
            ForEach(guides, id: \.self) { guide in
                guideLine(guide)
            }
            if let newBox {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: 1)
                    .placed(at: newBox)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layout.canvas.width * scale, height: layout.canvas.height * scale, alignment: .topLeading)
        .background(scrollToMove)
        .coordinateSpace(.named(Self.space))
    }

    // MARK: - Text tool

    /// Click places an auto-width box, drag draws a fixed-width one.
    private var placement: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard abs(value.translation.width) > 4 else { return newBox = nil }
                        newBox = CGRect(
                            x: min(value.startLocation.x, value.location.x),
                            y: value.startLocation.y,
                            width: abs(value.translation.width),
                            height: TextRenderer.size(of: TextBox(text: "", x: 0, y: 0)).height * scale
                        )
                    }
                    .onEnded { value in
                        let start = value.startLocation
                        if let rect = newBox {
                            editor.addText(at: CGPoint(x: (rect.minX / scale).rounded(), y: (start.y / scale).rounded()), width: (rect.width / scale).rounded())
                        } else {
                            editor.addText(at: CGPoint(x: (start.x / scale).rounded(), y: (start.y / scale).rounded()))
                        }
                        newBox = nil
                    }
            )
            .pointerStyle(.horizontalText)
    }

    // MARK: - Frame

    @ViewBuilder
    private func frame(_ box: TextBox) -> some View {
        let rect = TextRenderer.rect(of: box).scaled(scale)
        let selected = editor.selectedFreeItemID == box.id
        HoverFrame(selected: selected)
            .placed(at: rect, angle: box.angle)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let start = begin(box)
                        guard hypot(value.translation.width, value.translation.height) > 2 else { return }
                        // ⌥-drag leaves the box in place and drags a copy, like in Figma.
                        let id = dragID ?? (NSEvent.modifierFlags.contains(.option) ? editor.insertCopy(of: box, key: "move") : box.id)
                        dragID = id
                        let moved = snapped(TextRenderer.size(of: start), to: CGPoint(
                            x: (start.x + value.translation.width / scale).rounded(),
                            y: (start.y + value.translation.height / scale).rounded()
                        ))
                        editor.drag { editor.updateText(id, "move") { $0.x = moved.x; $0.y = moved.y } }
                    }
                    .onEnded { _ in endText() }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { editor.editText(box.id) })
            .modifier(RotateGestures(enabled: true, onChange: { degrees in
                let start = begin(box)
                let angle = Self.normalized(start.angle + degrees)
                editor.drag { editor.updateText(box.id, "angle") { $0.angle = angle } }
            }, onEnd: endText))
            .contextMenu { ArrangeMenu(editor: editor, slide: slide, id: box.id) }
        if selected {
            let corners = box.corners
            ForEach(0..<4, id: \.self) { index in
                RotateZone(point: corners[index].scaled(scale), direction: Self.corners[index], angle: box.angle, corner: index) { value in
                    rotate(box, from: value.startLocation, to: value.location)
                } onEnd: {
                    endText()
                }
            }
            ForEach([-0.5, 0.5], id: \.self) { side in
                WidthHandle(point: box.point(at: CGPoint(x: side, y: 0)).scaled(scale), edge: side < 0 ? .leading : .trailing) { translation in
                    resize(box, side: side, by: translation)
                } onEnd: {
                    endText()
                }
            }
            ForEach(0..<4, id: \.self) { index in
                CornerHandle(point: corners[index].scaled(scale), index: index) { value in
                    scale(box, corner: index, by: value.translation)
                } onEnd: {
                    endText()
                }
            }
        }
    }

    /// Corners in parts of the box size from its middle: top left, top right, bottom right, bottom left.
    private static let corners = [CGPoint(x: -0.5, y: -0.5), CGPoint(x: 0.5, y: -0.5), CGPoint(x: 0.5, y: 0.5), CGPoint(x: -0.5, y: 0.5)]

    /// Selects the box and remembers how it was when the gesture started.
    private func begin(_ box: TextBox) -> TextBox {
        if let textStart { return textStart }
        editor.selectFreeItem(box.id)
        textStart = box
        return box
    }

    private func endText() {
        textStart = nil
        dragID = nil
        guides = []
    }

    /// Dragging a side handle fixes the width, so the text wraps. The other side stays put.
    private func resize(_ box: TextBox, side: Double, by translation: CGSize) {
        let start = begin(box)
        let radians = start.angle * .pi / 180
        // The drag along the box's own x axis, for turned text.
        let along = (translation.width * cos(radians) + translation.height * sin(radians)) / scale
        var resized = start
        resized.width = max((start.width ?? TextRenderer.size(of: start).width) + along * (side < 0 ? -1 : 1), 8).rounded()
        resized.keep(CGPoint(x: -side, y: -0.5), of: start)
        editor.drag { editor.updateText(box.id, "width") { $0.width = resized.width; $0.x = resized.x; $0.y = resized.y } }
    }

    /// Dragging a corner scales the text like Figma's scale tool: font size and width grow together, the opposite corner stays put.
    private func scale(_ box: TextBox, corner index: Int, by translation: CGSize) {
        let start = begin(box)
        let opposite = Self.corners[(index + 2) % 4]
        let anchor = start.point(at: opposite)
        let corner = start.point(at: Self.corners[index])
        let pointer = CGPoint(x: corner.x + translation.width / scale, y: corner.y + translation.height / scale)
        // How far the pointer got along the diagonal.
        let diagonal = CGPoint(x: corner.x - anchor.x, y: corner.y - anchor.y)
        let length = diagonal.x * diagonal.x + diagonal.y * diagonal.y
        guard length > 1 else { return }
        let factor = max(((pointer.x - anchor.x) * diagonal.x + (pointer.y - anchor.y) * diagonal.y) / length, 0.01)
        var scaled = start
        scaled.scale(by: factor, keeping: opposite)
        editor.drag { editor.updateText(box.id, "scale") { $0.size = scaled.size; $0.width = scaled.width; $0.x = scaled.x; $0.y = scaled.y } }
    }

    /// Turns the box by the angle the pointer swept around its middle. ⇧ snaps to 15°.
    private func rotate(_ box: TextBox, from startLocation: CGPoint, to location: CGPoint) {
        let start = begin(box)
        let rect = TextRenderer.rect(of: start).scaled(scale)
        let swept = atan2(location.y - rect.midY, location.x - rect.midX) - atan2(startLocation.y - rect.midY, startLocation.x - rect.midX)
        var angle = Self.normalized(start.angle + swept * 180 / .pi)
        if NSEvent.modifierFlags.contains(.shift) { angle = Self.normalized((angle / 15).rounded() * 15) }
        editor.drag { editor.updateText(box.id, "angle") { $0.angle = angle } }
    }

    // MARK: - Editing

    @ViewBuilder
    private func editing(_ box: TextBox) -> some View {
        let rect = TextRenderer.rect(of: box).scaled(scale)
        InlineTextEditor(box: box, scale: scale) { text in
            editor.drag { editor.updateText(box.id, "text") { $0.setText(text) } }
        } onEnd: {
            editor.endTextEditing()
        }
        .placed(at: rect, angle: box.angle)
        Rectangle()
            .strokeBorder(Color.accentColor, lineWidth: 1)
            .placed(at: rect, angle: box.angle)
            .allowsHitTesting(false)
    }

    // MARK: - Snapping

    struct Guide: Hashable {
        let vertical: Bool
        /// In 1x canvas pixels.
        let position: Double
    }

    /// Snaps the center of a box of `size` with its top-left at `point` to the frame centers
    /// (each panorama part and the whole canvas), and shows a guide where it snapped.
    func snapped(_ size: CGSize, to point: CGPoint) -> CGPoint {
        let threshold = 6 / scale
        var result = point
        var found: [Guide] = []
        let xs = (0..<slide.span).map { layout.part($0).midX } + (slide.span > 1 ? [layout.canvas.midX] : [])
        if let x = xs.min(by: { abs($0 - (point.x + size.width / 2)) < abs($1 - (point.x + size.width / 2)) }),
           abs(x - (point.x + size.width / 2)) < threshold {
            result.x = x - size.width / 2
            found.append(Guide(vertical: true, position: x))
        }
        let y = layout.canvas.midY
        if abs(y - (point.y + size.height / 2)) < threshold {
            result.y = y - size.height / 2
            found.append(Guide(vertical: false, position: y))
        }
        if found != guides { guides = found }
        return result
    }

    private func guideLine(_ guide: Guide) -> some View {
        Path { path in
            if guide.vertical {
                path.move(to: CGPoint(x: guide.position * scale, y: 0))
                path.addLine(to: CGPoint(x: guide.position * scale, y: layout.canvas.height * scale))
            } else {
                path.move(to: CGPoint(x: 0, y: guide.position * scale))
                path.addLine(to: CGPoint(x: layout.canvas.width * scale, y: guide.position * scale))
            }
        }
        .stroke(Color(red: 0.95, green: 0.28, blue: 0.13), lineWidth: 1)
        .allowsHitTesting(false)
    }
}

/// Invisible hit area of free text or a free photo: outlined on hover and when selected.
struct HoverFrame: View {
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(.clear)
            .strokeBorder(Color.accentColor.opacity(selected || hovering ? 1 : 0), lineWidth: selected ? 1.5 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// White square on the middle of a side; dragging it sets the box width.
private struct WidthHandle: View {
    let point: CGPoint
    let edge: HorizontalEdge
    /// Receives the drag since it started, in the overlay's points.
    let onDrag: (CGSize) -> Void
    let onEnd: () -> Void

    var body: some View {
        Rectangle()
            .fill(.white)
            .strokeBorder(Color.accentColor, lineWidth: 1.5)
            .frame(width: 8, height: 8)
            .padding(6)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(FreeItemsOverlay.space))
                    .onChanged { onDrag($0.translation) }
                    .onEnded { _ in onEnd() }
            )
            .pointerStyle(.frameResize(position: edge == .leading ? .leading : .trailing))
            .offset(x: point.x - 10, y: point.y - 10)
    }
}

/// Invisible spot just outside a corner of the selected text; dragging it turns the text, like in Figma.
private struct RotateZone: View {
    let point: CGPoint
    /// The corner in parts of the box size from its middle, pointing outward.
    let direction: CGPoint
    let angle: Double
    /// 0 top left, 1 top right, 2 bottom right, 3 bottom left: picks the cursor's arrows.
    let corner: Int
    let onDrag: (DragGesture.Value) -> Void
    let onEnd: () -> Void

    var body: some View {
        let radians = angle * .pi / 180
        let dx = direction.x * cos(radians) - direction.y * sin(radians)
        let dy = direction.x * sin(radians) + direction.y * cos(radians)
        let length = max(hypot(dx, dy), 0.001)
        Color.clear
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(FreeItemsOverlay.space))
                    .onChanged(onDrag)
                    .onEnded { _ in onEnd() }
            )
            .pointerStyle(.image(Image(nsImage: RotateCursor.image(Double(corner - 1) * 90 + angle)), hotSpot: .center))
            .offset(x: point.x + dx / length * 12 - 10, y: point.y + dy / length * 12 - 10)
    }
}

/// Text field over a text box while editing. It lines up with the drawn text: same font,
/// line height and spacing, glyphs centered in each line.
struct InlineTextEditor: NSViewRepresentable {
    let box: TextBox
    let scale: Double
    let onChange: (String) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.focusRingType = .none
        view.delegate = context.coordinator
        view.string = box.text
        context.coordinator.apply(box, scale: scale, to: view)
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
            view.selectAll(nil)
        }
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        if view.string != box.text { view.string = box.text }
        context.coordinator.apply(box, scale: scale, to: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineTextEditor

        init(parent: InlineTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            // Size the field for the new text right away, so it doesn't wrap before the model catches up.
            var box = parent.box
            box.text = view.string
            apply(box, scale: parent.scale, to: view)
            parent.onChange(view.string)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Esc arrives as `complete:` in a text view.
            if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.complete(_:)) {
                parent.onEnd()
                return true
            }
            return false
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onEnd()
        }

        func apply(_ box: TextBox, scale: Double, to view: NSTextView) {
            let size = TextRenderer.size(of: box)
            let metrics = TextRenderer.metrics(box)
            let font = NSFont(name: box.font, size: box.size * scale) ?? .systemFont(ofSize: box.size * scale)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = switch box.alignment {
            case .left: .left
            case .center: .center
            case .right: .right
            }
            paragraph.minimumLineHeight = metrics.lineHeight * scale
            paragraph.maximumLineHeight = metrics.lineHeight * scale
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(Color(box.color)).withAlphaComponent(box.opacity / 100),
                .kern: box.letterSpacing / 100 * box.size * scale,
                .paragraphStyle: paragraph,
                // TextKit puts the extra line height above the glyphs; center them like the renderer.
                .baselineOffset: (metrics.lineHeight - metrics.ascent - metrics.descent) / 2 * scale,
            ]
            view.typingAttributes = attributes
            view.insertionPointColor = NSColor(Color(box.color))
            if let storage = view.textStorage, storage.length > 0 {
                storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
            // Auto width: the widest line plus a hair, so rounding never wraps it.
            let width = (box.width ?? size.width + 2) * scale
            view.textContainer?.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
    }
}

/// Curved double arrow around a corner, like Figma's rotate cursor. It turns with the corner and the text.
@MainActor
enum RotateCursor {
    private static var cache: [Int: NSImage] = [:]

    /// The cursor for the top-right corner turned clockwise by `degrees`, in 5° steps.
    static func image(_ degrees: Double) -> NSImage {
        let step = (Int((degrees / 5).rounded()) * 5 % 360 + 360) % 360
        if let image = cache[step] { return image }
        let image = draw(Double(step))
        cache[step] = image
        return image
    }

    private static func draw(_ degrees: Double) -> NSImage {
        NSImage(size: NSSize(width: 28, height: 28), flipped: true) { _ in
            let transform = NSAffineTransform()
            transform.translateX(by: 14, yBy: 14)
            transform.rotate(byDegrees: degrees)
            transform.translateX(by: -14, yBy: -14)
            transform.concat()
            let center = CGPoint(x: 10, y: 18), radius = 9.0
            let start = -105.0, end = 15.0
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
            func head(at degrees: Double, forward: Bool) -> NSBezierPath {
                let angle = degrees * .pi / 180
                let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                let sign = forward ? 1.0 : -1.0
                let tangent = CGPoint(x: -sin(angle) * sign, y: cos(angle) * sign)
                let normal = CGPoint(x: cos(angle), y: sin(angle))
                let path = NSBezierPath()
                path.move(to: CGPoint(x: point.x + tangent.x * 4.5, y: point.y + tangent.y * 4.5))
                path.line(to: CGPoint(x: point.x - tangent.x * 0.5 + normal.x * 4, y: point.y - tangent.y * 0.5 + normal.y * 4))
                path.line(to: CGPoint(x: point.x - tangent.x * 0.5 - normal.x * 4, y: point.y - tangent.y * 0.5 - normal.y * 4))
                path.close()
                return path
            }
            let heads = [head(at: start, forward: false), head(at: end, forward: true)]
            NSColor.white.set()
            arc.lineWidth = 4.5
            arc.stroke()
            for path in heads {
                path.lineWidth = 3
                path.lineJoinStyle = .round
                path.stroke()
                path.fill()
            }
            NSColor.black.set()
            arc.lineWidth = 1.5
            arc.stroke()
            heads.forEach { $0.fill() }
            return true
        }
    }
}

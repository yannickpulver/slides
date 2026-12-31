import SlidesCore
import SwiftUI

/// One slot: the photo or video clipped to its visible area, or an empty drop target.
struct SlotView: View {
    let slide: Slide
    let index: Int
    let layout: SlideLayout
    let scale: Double
    let editor: EditorModel?
    let mediaURL: (String) -> URL
    @Binding var move: SlotMove?
    /// Files are dragged over this slot, see `CanvasDrop`.
    var dropTargeted = false

    @State private var hovering = false
    @State private var gestureStart: Crop?
    @State private var rotating = false
    @State private var panning = false
    @State private var playing = false
    @Environment(\.displayScale) private var displayScale

    private var media: Media? { slide.slots[index] }
    private var slotRect: CGRect { layout.slots[index].scaled(scale) }
    private var visible: CGRect { layout.visibleArea(slot: index) }
    private var interactive: Bool { editor != nil }
    private var moving: Bool { move?.from == index }

    /// While another photo is moved, how far this one steps aside to the slot it would end up in.
    private var shift: CGSize {
        guard let move, !moving else { return .zero }
        let to = layout.slots[move.position(of: index)].scaled(scale)
        return CGSize(width: to.minX - slotRect.minX, height: to.minY - slotRect.minY)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let media {
                filled(media)
            } else if interactive {
                empty
            }
            if dropTargeted {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: slotRect.width, height: slotRect.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .shadow(color: .black.opacity(moving ? 0.45 : 0), radius: 12, y: 4)
        .offset(moving ? move?.offset ?? .zero : shift)
        .offset(x: slotRect.minX, y: slotRect.minY)
    }

    // MARK: - Filled

    /// Long side of the photo on screen in pixels, from the preview's aspect.
    private func shownPixels(_ media: Media, url: URL) -> Double {
        guard media.kind == .image, let preview = MediaCache.shared.image(for: url) else { return 0 }
        let rect = layout.mediaRect(slot: index, mediaSize: CGSize(width: preview.width, height: preview.height), crop: media.crop)
        return max(rect.width, rect.height) * scale * displayScale
    }

    @ViewBuilder
    private func filled(_ media: Media) -> some View {
        let url = mediaURL(media.file)
        // While a trim handle is dragged, the frame under it.
        let scrubbed = editor?.scrubbedFrame(slot: index, in: slide.id)
        let image = scrubbed ?? (media.kind == .video
            ? MediaCache.shared.image(for: media, at: url, small: !interactive)
            : interactive ? MediaCache.shared.image(for: url, pixels: shownPixels(media, url: url)) : MediaCache.shared.thumbnail(for: url))
        let size = image.map { CGSize(width: $0.width, height: $0.height) }
        // Visible area in slot-local points.
        let visibleRect = visible.scaled(scale).offsetBy(dx: -slotRect.minX, dy: -slotRect.minY)
        let origin = visible.scaled(scale).origin
        // Photo relative to the visible area.
        let mediaRect = size.map {
            layout.mediaRect(slot: index, mediaSize: $0, crop: media.crop).scaled(scale)
                .offsetBy(dx: -origin.x, dy: -origin.y)
        }
        // Show Crop, relative to the visible area.
        let preview = slide.style.showCrop ? size.map { layout.cropPreview(slot: index, mediaSize: $0, crop: media.crop) } : nil
        let photo = preview?.photo.scaled(scale).offsetBy(dx: -origin.x, dy: -origin.y)
        let box = preview?.box.scaled(scale).offsetBy(dx: -origin.x, dy: -origin.y)
        let croppable = interactive && slide.style.fit == .fill && size != nil
        // With Show Crop the box follows the pointer, so the photo moves the other way.
        let panScale = preview.map { -1 / $0.factor } ?? 1

        ZStack(alignment: .topLeading) {
            if let image, let photo, let box {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .overlay(Color.black.opacity(CropPreview.dim))
                    .placed(at: photo, angle: media.crop.angle)
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .placed(at: photo, angle: media.crop.angle)
                }
                .frame(width: visibleRect.width, height: visibleRect.height, alignment: .topLeading)
                .mask(alignment: .topLeading) { Rectangle().placed(at: box) }
                CropBoxLines(lineWidth: CropPreview.lineWidth * scale)
                    .placed(at: box)
                    .allowsHitTesting(false)
            } else if let image, let mediaRect {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .placed(at: mediaRect, angle: media.crop.angle)
                if media.kind == .video, interactive {
                    VideoLayer(url: url, trim: media.trim, playing: playing && scrubbed == nil)
                        .placed(at: mediaRect, angle: media.crop.angle)
                        .opacity(scrubbed == nil ? 1 : 0)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: visibleRect.width, height: visibleRect.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .modifier(CropGestures(
            enabled: croppable,
            panScale: panScale,
            panning: $panning,
            onChange: { update in
                guard let size else { return }
                let start = gestureStart ?? media.crop
                if gestureStart == nil { gestureStart = start }
                var crop = SlideLayout.clampedCrop(update(start, visibleRect.size), in: visible, mediaSize: size)
                if panning { crop = centered(crop, in: visibleRect.size, factor: preview?.factor ?? 1) }
                editor?.drag { editor?.setCrop(crop, slot: index, in: slide.id) }
            },
            onEnd: { gestureStart = nil }
        ))
        .background {
            if croppable {
                ScrollPan(
                    accepts: { point in
                        // A selected free photo under the pointer takes the scroll, and so does another gesture already going on.
                        let canvasPoint = CGPoint(x: (point.x + origin.x) / scale, y: (point.y + origin.y) / scale)
                        return gestureStart == nil && editor?.selectedPhoto?.contains(canvasPoint) != true
                    },
                    onPan: { delta, _ in
                        guard let size else { return }
                        var crop = gestureStart ?? media.crop
                        crop.x += delta.width * panScale / max(visibleRect.width, 1)
                        crop.y += delta.height * panScale / max(visibleRect.height, 1)
                        crop = SlideLayout.clampedCrop(crop, in: visible, mediaSize: size)
                        // Goes on from the clamped crop, so turning back at the photo's edge moves it right away.
                        gestureStart = crop
                        panning = true
                        let snapped = centered(crop, in: visibleRect.size, factor: preview?.factor ?? 1)
                        editor?.drag { editor?.setCrop(snapped, slot: index, in: slide.id) }
                    },
                    onEnd: {
                        panning = false
                        gestureStart = nil
                    }
                )
            }
        }
        .modifier(RotateGestures(
            enabled: interactive && size != nil,
            onChange: { degrees in
                guard let size else { return }
                rotate(media, size: size) { $0 + degrees }
            },
            onEnd: endRotation
        ))
        .onTapGesture {
            guard media.kind == .video else { return }
            playing.toggle()
            if interactive { editor?.trimSlot = index }
        }
        .offset(x: visibleRect.minX, y: visibleRect.minY)

        // The crop box in slot-local points.
        let slotBox = box?.offsetBy(dx: visibleRect.minX, dy: visibleRect.minY)

        if panning {
            CenterLines(centeredX: media.crop.x == 0, centeredY: media.crop.y == 0)
                .placed(at: slotBox ?? visibleRect)
                .allowsHitTesting(false)
        }

        if rotating {
            StraightenGrid()
                .placed(at: slotBox ?? visibleRect)
                .clipped()
                .allowsHitTesting(false)
        }

        if interactive, hovering || gestureStart != nil || moving {
            if slide.style.fit == .fill, let size {
                CornerHandles(rect: slotBox ?? visibleRect) { factor in
                    let start = gestureStart ?? media.crop
                    if gestureStart == nil { gestureStart = start }
                    var crop = start
                    // On the crop box, dragging outward makes the box bigger: zooms out.
                    crop.zoom = slotBox == nil ? start.zoom * factor : start.zoom / factor
                    editor?.drag { editor?.setCrop(SlideLayout.clampedCrop(crop, in: visible, mediaSize: size), slot: index, in: slide.id) }
                } onEnd: {
                    gestureStart = nil
                }
            }
            if let size {
                RotateHandle(angle: media.crop.angle) { points in
                    // 0.1° per point: fine enough to straighten a horizon.
                    rotate(media, size: size) { $0 + points / 10 }
                } onEnd: {
                    endRotation()
                } onReset: {
                    rotate(media, size: size) { _ in 0 }
                    endRotation()
                }
                .frame(width: visibleRect.width, height: visibleRect.height, alignment: .bottom)
                .offset(x: visibleRect.minX, y: visibleRect.minY)
            }
            SlotButtons(
                canMove: slide.slots.count > 1,
                onMove: moveChanged,
                onMoveEnd: moveEnded,
                isVideo: media.kind == .video,
                playing: playing,
                onPlay: { playing.toggle() },
                onReplace: pickFiles,
                onRemove: { editor?.removeMedia(slot: index, in: slide.id) }
            )
            .frame(width: slotRect.width, height: slotRect.height, alignment: .topTrailing)
        }
    }

    /// Snaps the photo center onto the slot's center lines within a few points.
    private func centered(_ crop: Crop, in size: CGSize, factor: Double) -> Crop {
        var crop = crop
        if abs(crop.x * size.width * factor) < 5 { crop.x = 0 }
        if abs(crop.y * size.height * factor) < 5 { crop.y = 0 }
        return crop
    }

    /// Sets the angle from the one at gesture start. In fill the pan is clamped again, so the photo keeps covering the slot.
    private func rotate(_ media: Media, size: CGSize, _ angle: (Double) -> Double) {
        let start = gestureStart ?? media.crop
        if gestureStart == nil { gestureStart = start }
        rotating = true
        var crop = start
        crop.angle = min(max((angle(start.angle) * 10).rounded() / 10, -Crop.maxAngle), Crop.maxAngle)
        if slide.style.fit == .fill { crop = SlideLayout.clampedCrop(crop, in: visible, mediaSize: size) }
        editor?.drag { editor?.setCrop(crop, slot: index, in: slide.id) }
    }

    /// Follows the move handle; `value` is in the slide's coordinate space.
    private func moveChanged(_ value: DragGesture.Value) {
        let target = layout.slots.indices.first { layout.slots[$0].scaled(scale).contains(value.location) }
        let next = SlotMove(from: index, offset: value.translation, target: target)
        // The others step aside with an animation; the moved photo follows the pointer.
        if target != move?.target {
            withAnimation(.snappy(duration: 0.25)) { move = next }
        } else {
            move = next
        }
    }

    private func moveEnded() {
        if let target = move?.target, target != index {
            editor?.moveMedia(from: index, to: target, in: slide.id)
        }
        move = nil
    }

    private func endRotation() {
        gestureStart = nil
        rotating = false
    }

    // MARK: - Empty

    private var empty: some View {
        ZStack {
            // Clear over a background image, or when free photos make up the slide.
            Rectangle().fill(slide.style.backgroundImage == nil && slide.freePhotos.isEmpty ? Color(white: 0.96) : .clear)
            TablerIcon("photo-plus", size: max(min(slotRect.height * 0.1, 36), 14))
                .foregroundStyle(.gray.opacity(0.7))
        }
        .frame(width: slotRect.width, height: slotRect.height)
        .contentShape(Rectangle())
        .onTapGesture(perform: pickFiles)
        .pointerStyle(.link)
    }

    private func pickFiles() {
        guard let editor else { return }
        let urls = FilePanel.pickMedia()
        if !urls.isEmpty { editor.drop(urls, slot: index, in: slide.id) }
    }
}

/// Pan with a drag, zoom with a trackpad pinch.
private struct CropGestures: ViewModifier {
    let enabled: Bool
    /// Pointer movement to photo movement.
    let panScale: Double
    @Binding var panning: Bool
    /// Receives a function from the crop at gesture start and the visible size in points to the new crop.
    let onChange: ((Crop, CGSize) -> Crop) -> Void
    let onEnd: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            panning = true
                            onChange { start, size in
                                var crop = start
                                crop.x = start.x + value.translation.width * panScale / max(size.width, 1)
                                crop.y = start.y + value.translation.height * panScale / max(size.height, 1)
                                return crop
                            }
                        }
                        .onEnded { _ in
                            panning = false
                            onEnd()
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            onChange { start, _ in
                                var crop = start
                                crop.zoom = start.zoom * value.magnification
                                return crop
                            }
                        }
                        .onEnded { _ in onEnd() }
                )
        } else {
            content
        }
    }
}

/// Two-finger rotation on the trackpad, in fill and full.
struct RotateGestures: ViewModifier {
    let enabled: Bool
    /// Receives the degrees turned since the gesture started.
    let onChange: (Double) -> Void
    let onEnd: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.simultaneousGesture(
                RotateGesture()
                    .onChanged { value in onChange(value.rotation.degrees) }
                    .onEnded { _ in onEnd() }
            )
        } else {
            content
        }
    }
}

/// Pill at the bottom of a photo: drag sideways to rotate, double-click to straighten.
private struct RotateHandle: View {
    let angle: Double
    /// Receives the horizontal drag distance in points since the drag started.
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            TablerIcon("rotate-clockwise", size: 13)
            Text(String(format: "%.1f°", angle))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(.black.opacity(0.55), in: Capsule())
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in onDrag(value.translation.width) }
                .onEnded { _ in onEnd() }
        )
        .onTapGesture(count: 2, perform: onReset)
        .pointerStyle(.columnResize)
        .help("Drag sideways to rotate, double-click to straighten")
        .padding(8)
    }
}

/// Show Crop: outline and thirds of the crop box, as the export draws them.
private struct CropBoxLines: View {
    let lineWidth: Double

    var body: some View {
        Canvas { context, size in
            var thirds = Path()
            for i in 1...2 {
                let x = size.width * Double(i) / 3, y = size.height * Double(i) / 3
                thirds.move(to: CGPoint(x: x, y: 0)); thirds.addLine(to: CGPoint(x: x, y: size.height))
                thirds.move(to: CGPoint(x: 0, y: y)); thirds.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(thirds, with: .color(.white.opacity(0.85)), lineWidth: lineWidth)
            let outline = CGRect(origin: .zero, size: size).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            context.stroke(Path(outline), with: .color(.white), lineWidth: lineWidth)
        }
    }
}

/// Center lines of the slot while the photo is panned; a line turns orange where the photo is centered on it.
private struct CenterLines: View {
    let centeredX: Bool
    let centeredY: Bool

    var body: some View {
        Canvas { context, size in
            func line(_ from: CGPoint, _ to: CGPoint, centered: Bool) {
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                if centered {
                    context.stroke(path, with: .color(Color(red: 0.95, green: 0.28, blue: 0.13)), lineWidth: 1)
                } else {
                    context.stroke(path, with: .color(.black.opacity(0.3)), lineWidth: 2)
                    context.stroke(path, with: .color(.white.opacity(0.8)), lineWidth: 1)
                }
            }
            line(CGPoint(x: size.width / 2, y: 0), CGPoint(x: size.width / 2, y: size.height), centered: centeredX)
            line(CGPoint(x: 0, y: size.height / 2), CGPoint(x: size.width, y: size.height / 2), centered: centeredY)
        }
    }
}

/// Grid over the photo while it turns: thirds, and finer lines to line up a horizon.
private struct StraightenGrid: View {
    var body: some View {
        Canvas { context, size in
            let step = 24.0
            var fine = Path()
            var x = step
            while x < size.width { fine.move(to: CGPoint(x: x, y: 0)); fine.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y = step
            while y < size.height { fine.move(to: CGPoint(x: 0, y: y)); fine.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            context.stroke(fine, with: .color(.white.opacity(0.25)), lineWidth: 0.5)

            var thirds = Path()
            for i in 1...2 {
                let tx = size.width * Double(i) / 3, ty = size.height * Double(i) / 3
                thirds.move(to: CGPoint(x: tx, y: 0)); thirds.addLine(to: CGPoint(x: tx, y: size.height))
                thirds.move(to: CGPoint(x: 0, y: ty)); thirds.addLine(to: CGPoint(x: size.width, y: ty))
            }
            context.stroke(thirds, with: .color(.black.opacity(0.3)), lineWidth: 2)
            context.stroke(thirds, with: .color(.white.opacity(0.8)), lineWidth: 1)
        }
    }
}

/// White L-brackets on the corners. Dragging outward zooms in.
private struct CornerHandles: View {
    let rect: CGRect
    let onZoom: (Double) -> Void
    let onEnd: () -> Void

    var body: some View {
        ForEach(Corner.allCases, id: \.self) { corner in
            Bracket(corner: corner)
                .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .shadow(color: .black.opacity(0.35), radius: 1, x: 1, y: 1)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let outward = (value.translation.width * corner.signX + value.translation.height * corner.signY) / 2
                            onZoom(max(1 + outward / 200, 0.1))
                        }
                        .onEnded { _ in onEnd() }
                )
                .pointerStyle(.frameResize(position: corner.position))
                .offset(
                    x: corner.signX < 0 ? rect.minX + 6 : rect.maxX - 34,
                    y: corner.signY < 0 ? rect.minY + 6 : rect.maxY - 34
                )
        }
    }

    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var signX: Double { self == .topLeft || self == .bottomLeft ? -1 : 1 }
        var signY: Double { self == .topLeft || self == .topRight ? -1 : 1 }
        var position: FrameResizePosition {
            switch self {
            case .topLeft: .topLeading
            case .topRight: .topTrailing
            case .bottomLeft: .bottomLeading
            case .bottomRight: .bottomTrailing
            }
        }
    }

    struct Bracket: Shape {
        let corner: Corner

        func path(in rect: CGRect) -> Path {
            let arm = 18.0
            let x = corner.signX < 0 ? rect.minX + 2 : rect.maxX - 2
            let y = corner.signY < 0 ? rect.minY + 2 : rect.maxY - 2
            var path = Path()
            path.move(to: CGPoint(x: x - corner.signX * arm, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y - corner.signY * arm))
            return path
        }
    }
}

private struct SlotButtons: View {
    let canMove: Bool
    /// Gets the move handle's drag in the slide's coordinate space.
    let onMove: (DragGesture.Value) -> Void
    let onMoveEnd: () -> Void
    let isVideo: Bool
    let playing: Bool
    let onPlay: () -> Void
    let onReplace: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if canMove {
                TablerIcon("arrows-move", size: 13)
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(.black.opacity(0.55), in: Circle())
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(SlotMove.space))
                            .onChanged(onMove)
                            .onEnded { _ in onMoveEnd() }
                    )
                    .help("Drag onto another slot to swap")
                    .pointerStyle(.grabIdle)
            }
            if isVideo {
                RoundButton(icon: playing ? "player-pause" : "player-play", help: playing ? "Pause" : "Play", action: onPlay)
            }
            RoundButton(icon: "refresh", help: "Replace", action: onReplace)
            RoundButton(icon: "x", help: "Remove", action: onRemove)
        }
        .padding(8)
    }
}

struct RoundButton: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TablerIcon(icon, size: 13)
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .pointerStyle(.link)
    }
}

/// Film edge drawn in nine pieces around the visible photos, decoded as sharp as the screen shows it.
struct FilmEdgeImage: View {
    @Environment(\.displayScale) private var displayScale
    let edge: FilmEdge
    let tint: RGB
    let rect: CGRect
    /// One frame's height in points.
    let frameHeight: Double
    /// 1 is the mask's own thickness.
    let thickness: Double
    let small: Bool

    var body: some View {
        if let url = edge.url,
           let image = small ? MediaCache.shared.thumbnail(for: url) : MediaCache.shared.image(for: url, pixels: frameHeight * max(thickness, 1) * displayScale) {
            let pieces = FilmEdge.pieces(maskSize: CGSize(width: image.width, height: image.height), in: rect, frameHeight: frameHeight, thickness: thickness)
            ZStack(alignment: .topLeading) {
                ForEach(pieces.indices, id: \.self) { index in
                    if let part = image.cropping(to: pieces[index].source) {
                        Image(decorative: part, scale: 1)
                            .resizable()
                            .renderingMode(.template)
                            .foregroundStyle(Color(tint))
                            .placed(at: pieces[index].target)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

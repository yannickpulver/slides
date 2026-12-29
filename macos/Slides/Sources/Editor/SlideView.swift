import SlidesCore
import SwiftUI

/// Draws one slide with the same geometry as the export.
///
/// `editor` makes it interactive: drops, file pickers, pan and zoom, video playback.
/// Without it (filmstrip, start screen, neighbours) it only draws.
struct SlideView: View {
    let slide: Slide
    let format: Format
    /// Position of the slide's first frame in the carousel.
    let frameNumber: Int
    var editor: EditorModel?
    /// The slot files are dragged over.
    var dropSlot: Int?
    let mediaURL: (String) -> URL

    @State private var move: SlotMove?

    var body: some View {
        GeometryReader { geometry in
            let layout = SlideLayout(slide: slide, format: format, frameNumber: frameNumber)
            let scale = geometry.size.width / layout.canvas.width
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(slide.style.color))
                if let file = slide.style.backgroundImage {
                    BackgroundImage(url: mediaURL(file), layout: layout, scale: scale)
                }
                ForEach(slide.slots.indices, id: \.self) { index in
                    SlotView(
                        slide: slide,
                        index: index,
                        layout: layout,
                        scale: scale,
                        editor: editor,
                        mediaURL: mediaURL,
                        move: $move,
                        dropTargeted: dropSlot == index
                    )
                    // The photo being moved goes over the others.
                    .zIndex(move?.from == index ? 1 : 0)
                    // Drawn only (filmstrip, start screen): clicks go to the view around it.
                    .allowsHitTesting(editor != nil)
                }
                if let edge = slide.style.filmEdge, let tint = slide.style.filmEdgeTint {
                    let rect = layout.filmEdgeRect(mediaSizes: mediaSizes)
                    if edge.isFrame {
                        Canvas { context, _ in
                            context.withCGContext { cg in
                                cg.translateBy(x: FilmFrame.overlap, y: FilmFrame.overlap)
                                cg.scaleBy(x: scale, y: scale)
                                FilmFrame.draw(edge, tint: tint, insets: layout.filmEdgeInsets, frameNumber: frameNumber, in: rect, canvas: layout.canvas, context: cg)
                            }
                        }
                        // A point more on each side; the slide clips it.
                        .padding(-FilmFrame.overlap)
                        .allowsHitTesting(false)
                    } else {
                        FilmEdgeImage(
                            edge: edge,
                            tint: tint,
                            rect: rect.scaled(scale),
                            frameHeight: layout.format.longSide * scale,
                            thickness: (slide.style.filmEdgeThickness ?? edge.width) / edge.width
                        )
                    }
                }
                FreeItemsDrawing(items: slide.freeItems, scale: scale, hiddenText: editor?.editingTextID, mediaURL: mediaURL)
                if editor != nil, slide.isPanorama {
                    PanoramaCuts(layout: layout, scale: scale)
                }
                if let editor {
                    FreeItemsOverlay(editor: editor, slide: slide, layout: layout, scale: scale)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .coordinateSpace(.named(SlotMove.space))
            .clipped()
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                // A click next to the text or photos ends editing and drops the selection, like in Figma.
                guard let editor, editor.selectedFreeItemID != nil else { return }
                let point = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                let hit = slide.freeItems.contains { item in
                    switch item {
                    case .text(let box): box.contains(point, margin: 6 / scale)
                    case .photo(let photo): photo.contains(point)
                    case .gradient: false
                    }
                }
                if !hit { editor.selectFreeItem(nil) }
            }, isEnabled: editor != nil)
            // Outside the clipping, so an end on the slide's edge shows whole.
            .overlay(alignment: .topLeading) {
                if let editor, let gradient = editor.selectedGradient {
                    GradientHandles(editor: editor, slide: slide, gradient: gradient, canvas: layout.canvas, scale: scale)
                }
            }
        }
    }

    /// Pixel sizes of the loaded photos by slot, for the film edge.
    private var mediaSizes: [Int: CGSize] {
        var sizes: [Int: CGSize] = [:]
        for (index, media) in slide.slots.enumerated() {
            if let media, let image = MediaCache.shared.image(for: media, at: mediaURL(media.file)) {
                sizes[index] = CGSize(width: image.width, height: image.height)
            }
        }
        return sizes
    }
}

/// A photo dragged by its move handle to another slot of the slide; the ones in between move up by one.
struct SlotMove: Equatable {
    static let space = "slide"
    let from: Int
    /// How far the photo has moved, in points.
    var offset: CGSize
    /// The slot under the pointer, where the photo lands.
    var target: Int?

    /// The slot `slot` ends up in when the photo lands: the ones in between move up by one.
    func position(of slot: Int) -> Int {
        guard let target, slot != from else { return slot }
        if from < target, slot > from, slot <= target { return slot - 1 }
        if target < from, slot >= target, slot < from { return slot + 1 }
        return slot
    }
}

extension View {
    /// Places a view at `rect` inside a top-leading `ZStack`.
    /// Sized to `rect`, turned clockwise by `angle` degrees around its center.
    func placed(at rect: CGRect, angle: Double = 0) -> some View {
        frame(width: max(rect.width, 0), height: max(rect.height, 0))
            .rotationEffect(.degrees(angle))
            .offset(x: rect.minX, y: rect.minY)
    }
}

extension CGRect {
    func scaled(_ factor: Double) -> CGRect {
        CGRect(x: minX * factor, y: minY * factor, width: width * factor, height: height * factor)
    }
}

extension CGPoint {
    func scaled(_ factor: Double) -> CGPoint {
        CGPoint(x: x * factor, y: y * factor)
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

private struct BackgroundImage: View {
    let url: URL
    let layout: SlideLayout
    let scale: Double

    var body: some View {
        if let image = MediaCache.shared.image(for: url) {
            let rect = layout.backgroundRect(imageSize: CGSize(width: image.width, height: image.height)).scaled(scale)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .placed(at: rect)
            }
            .frame(width: layout.canvas.width * scale, height: layout.canvas.height * scale, alignment: .topLeading)
            .blur(radius: layout.slide.style.blur * scale, opaque: true)
            .clipped()
            .allowsHitTesting(false)
        }
    }
}

/// Dashed lines where a panorama gets cut into frames.
private struct PanoramaCuts: View {
    let layout: SlideLayout
    let scale: Double

    var body: some View {
        Path { path in
            for part in 1..<layout.slide.span {
                let x = layout.part(part).minX * scale
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: layout.canvas.height * scale))
            }
        }
        .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        .shadow(color: .black.opacity(0.4), radius: 1)
        .allowsHitTesting(false)
    }
}

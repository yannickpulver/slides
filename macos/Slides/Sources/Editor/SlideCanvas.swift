import SlidesCore
import SwiftUI

/// The selected slide, as large as the window allows. A panorama shows all its parts.
struct SlideCanvas: View {
    let editor: EditorModel

    /// What files dragged over the canvas would land on.
    @State private var dropTarget: DropTarget?
    /// The dragged files include photos, so they can also be placed freely.
    @State private var draggingPhotos = false

    var body: some View {
        GeometryReader { proxy in
            let slide = editor.currentSlide
            let format = editor.project.format
            let padding = 40.0
            // Room for the trim bar below the slide.
            let trimGap = 14.0
            let trimSpace = slide.hasVideo ? TrimBar.height + trimGap : 0
            let scale = max(0.05, min(
                (proxy.size.width - padding * 2) / (format.width * Double(slide.span)),
                (proxy.size.height - padding * 2 - trimSpace) / format.height
            ))
            let size = CGSize(width: format.width * Double(slide.span) * scale, height: format.height * scale)
            let centerY = (proxy.size.height - trimSpace) / 2
            let frame = CGRect(x: (proxy.size.width - size.width) / 2, y: centerY - size.height / 2, width: size.width, height: size.height)
            let zone = FreePhotoDropZone.rect(in: frame)
            ZStack {
                SlideView(slide: slide, format: format, frameNumber: editor.project.slides.frameNumber(of: slide.id), editor: editor, dropSlot: dropTarget?.slot, mediaURL: editor.mediaURL)
                    .frame(width: size.width, height: size.height)
                    .contextMenu {
                        Button("Copy") { editor.copySlide(slide.id) }
                        Button("Duplicate Slide") { editor.duplicateSlide(slide.id) }
                    }
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                    .id(slide.id)
                    .position(x: proxy.size.width / 2, y: centerY)
                if slide.hasVideo {
                    TrimBar(editor: editor, slide: slide)
                        .frame(width: size.width)
                        .position(x: proxy.size.width / 2, y: centerY + size.height / 2 + trimGap + TrimBar.height / 2)
                }
                // Over the whole area, so the ends can go next to the slide.
                if let gradient = editor.selectedGradient {
                    GradientHandles(
                        editor: editor,
                        slide: slide,
                        gradient: gradient,
                        canvas: CGRect(x: 0, y: 0, width: format.width * Double(slide.span), height: format.height),
                        scale: scale,
                        origin: frame.origin,
                        area: proxy.size
                    )
                    .id(gradient.id)
                }
                if dropTarget != nil, draggingPhotos {
                    FreePhotoDropZone(targeted: dropTarget == .freePhoto)
                        .frame(width: zone.width, height: zone.height)
                        .position(x: zone.midX, y: zone.midY)
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: dropTarget)
            .onDrop(of: [.fileURL], delegate: CanvasDrop(
                editor: editor,
                slots: SlideLayout(slide: slide, format: format).slots.map { $0.scaled(scale).offsetBy(dx: frame.minX, dy: frame.minY) },
                freePhotoZone: zone,
                target: $dropTarget,
                draggingPhotos: $draggingPhotos
            ))
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture { editor.selectFreeItem(nil) }
    }
}

/// Where files dragged from Finder land on the canvas.
enum DropTarget: Equatable {
    case slot(Int)
    case freePhoto
    /// Next to the slide or between its photos: the first empty slot.
    case anywhere

    var slot: Int? { if case .slot(let index) = self { index } else { nil } }
}

/// Takes files from Finder for the whole canvas. One delegate for all targets, so the free photo zone
/// stays put while the pointer moves between them.
private struct CanvasDrop: DropDelegate {
    let editor: EditorModel
    /// In the canvas view's points, like the zone.
    let slots: [CGRect]
    let freePhotoZone: CGRect
    @Binding var target: DropTarget?
    @Binding var draggingPhotos: Bool

    private var files: [URL] {
        NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    private func target(at point: CGPoint) -> DropTarget {
        if draggingPhotos, freePhotoZone.contains(point) { return .freePhoto }
        return slots.firstIndex { $0.contains(point) }.map(DropTarget.slot) ?? .anywhere
    }

    func dropEntered(info: DropInfo) {
        draggingPhotos = files.contains { MediaLoader.kind(of: $0) == .image }
        target = target(at: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // Another update can follow the drop; by then `target` is cleared and has to stay so.
        if let target {
            let next = self.target(at: info.location)
            if next != target { self.target = next }
        }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { target = nil }

    func performDrop(info: DropInfo) -> Bool {
        let files = files, slide = editor.selectedSlideID
        let landed = target(at: info.location)
        target = nil
        guard !files.isEmpty else { return false }
        if landed == .freePhoto {
            let photos = files.filter { MediaLoader.kind(of: $0) == .image }
            Task { await editor.addFreePhotos(photos, in: slide) }
        } else {
            editor.drop(files, slot: landed.slot, in: slide)
        }
        return true
    }
}

/// Shows up at the bottom of the slide while photos are dragged over the canvas; a photo dropped here
/// becomes a free photo instead of filling a slot.
private struct FreePhotoDropZone: View {
    let targeted: Bool

    /// Its place on a slide at `frame`.
    static func rect(in frame: CGRect) -> CGRect {
        let width = min(frame.width - 24, 300), height = 64.0
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - 16 - height, width: width, height: height)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        HStack(spacing: 8) {
            TablerIcon("photo-plus", size: 18)
            Text("Add as layer").fontWeight(.medium).lineLimit(1)
        }
        .foregroundStyle(targeted ? Color.white : .primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial), in: shape)
        .overlay(shape.strokeBorder(targeted ? Color.white.opacity(0.8) : .secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .allowsHitTesting(false)
    }
}

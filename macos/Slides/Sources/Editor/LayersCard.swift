import SlidesCore
import SwiftUI

/// Everything on top of the slide's photos, front to back: free text, free photos and gradients.
/// Click a row to select the layer, drag it up or down to change what covers what.
struct LayersCard: View {
    let editor: EditorModel
    let slide: Slide

    /// The row being dragged and how far, in points.
    @State private var drag: (id: UUID, offset: Double)?

    private static let rowHeight = 34.0
    private static let space = "layers"

    var body: some View {
        // The front item is last in the slide but on top in the list.
        let layers = Array(slide.freeItems.reversed())
        Card(title: "Layers", icon: "stack-2") {
            HStack(spacing: 12) {
                Button(action: editor.toggleTextTool) {
                    TablerIcon("typography", size: 15)
                        .foregroundStyle(editor.placingText ? Color.accentColor : .secondary)
                }
                .accessibilityLabel("Add text")
                .help("Add text (T): click on the slide, or drag for a fixed width")
                Button(action: editor.pickFreePhotos) { TablerIcon("photo-plus", size: 15).foregroundStyle(Color.secondary) }
                    .accessibilityLabel("Add photo layer")
                    .help("Add photo layer")
                Button { editor.addGradient() } label: { TablerIcon("gradient", size: 15).foregroundStyle(Color.secondary) }
                    .accessibilityLabel("Add gradient")
                    .help("Add gradient")
            }
            .buttonStyle(.borderless)
        } content: {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    ForEach(Array(layers.enumerated()), id: \.element.id) { index, item in
                        row(item, index: index, layers: layers)
                    }
                }
                .frame(height: Double(layers.count) * Self.rowHeight, alignment: .top)
                .coordinateSpace(.named(Self.space))
                // The bottom of the stack, which stays where it is.
                LayerRow(title: "Slide photos", selected: false) {
                    TablerIcon("photo", size: 15)
                }
                .foregroundStyle(.secondary)
                .frame(height: Self.rowHeight)
                .help("The photos in the slide's grid are always at the back")
            }
        }
    }

    private func row(_ item: FreeItem, index: Int, layers: [FreeItem]) -> some View {
        let dragging = drag?.id == item.id
        let y = dragging ? Double(index) * Self.rowHeight + (drag?.offset ?? 0) : Double(position(of: index, in: layers)) * Self.rowHeight
        return LayerRow(title: title(item), selected: editor.selectedFreeItemID == item.id) {
            icon(item)
        }
        .frame(height: Self.rowHeight)
        .background {
            if dragging {
                RoundedRectangle(cornerRadius: 6).fill(.background).shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editor.selectFreeItem(item.id) }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    if drag == nil { editor.selectFreeItem(item.id) }
                    // Not past the ends of the list.
                    let top = -Double(index) * Self.rowHeight
                    let bottom = Double(layers.count - 1 - index) * Self.rowHeight
                    drag = (item.id, min(max(value.translation.height, top), bottom))
                }
                .onEnded { _ in
                    let target = target(in: layers) ?? index
                    drag = nil
                    // Down the list is toward the back.
                    if target != index { editor.arrange(item.id, by: index - target, in: slide.id) }
                }
        )
        .contextMenu { ArrangeMenu(editor: editor, slide: slide, id: item.id) }
        .offset(y: y)
        .animation(dragging ? nil : .snappy(duration: 0.18), value: y)
        .zIndex(dragging ? 1 : 0)
    }

    /// The row the dragged one lands on.
    private func target(in layers: [FreeItem]) -> Int? {
        guard let drag, let from = layers.firstIndex(where: { $0.id == drag.id }) else { return nil }
        return min(max(from + Int((drag.offset / Self.rowHeight).rounded()), 0), layers.count - 1)
    }

    /// Where the row at `index` shows during a drag: the ones in between make room.
    private func position(of index: Int, in layers: [FreeItem]) -> Int {
        guard let drag, let from = layers.firstIndex(where: { $0.id == drag.id }), let target = target(in: layers) else { return index }
        if from < target, index > from, index <= target { return index - 1 }
        if target < from, index >= target, index < from { return index + 1 }
        return index
    }

    private func title(_ item: FreeItem) -> String {
        switch item {
        case .text(let box):
            let line = box.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return line.isEmpty ? "Text" : line
        case .photo: return "Photo"
        case .gradient(let gradient): return "\(gradient.shape.name) gradient"
        }
    }

    @ViewBuilder
    private func icon(_ item: FreeItem) -> some View {
        switch item {
        case .text:
            TablerIcon("typography", size: 15).foregroundStyle(.secondary)
        case .photo(let photo):
            if let image = MediaCache.shared.thumbnail(for: editor.mediaURL(photo.file)) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        case .gradient(let gradient):
            GradientSwatch(gradient: gradient)
        }
    }
}

/// One line of the layer list: icon or small picture, then the name.
private struct LayerRow<Icon: View>: View {
    let title: String
    let selected: Bool
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 28, height: 20)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
        .background(selected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Small picture of a gradient, drawn like on the slide.
private struct GradientSwatch: View {
    let gradient: FreeGradient

    var body: some View {
        Canvas { context, size in
            var sample = gradient
            // Keep the direction, sized to the picture.
            let dx = gradient.end.x - gradient.start.x, dy = gradient.end.y - gradient.start.y
            let length = max(hypot(dx, dy), 1)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let reach = gradient.shape == .radial ? 0 : size.height / 2
            sample.start.x = center.x - dx / length * reach
            sample.start.y = center.y - dy / length * reach
            sample.end.x = center.x + dx / length * size.height / 2
            sample.end.y = center.y + dy / length * size.height / 2
            context.withCGContext { sample.draw(in: $0) }
        }
        .background(Color(white: 0.6))
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

extension FreeGradient.Shape {
    var name: String {
        switch self {
        case .linear: "Linear"
        case .radial: "Radial"
        }
    }
}

import SwiftUI

/// Tabler icon from the asset catalog, tinted like text.
struct TablerIcon: View {
    let name: String
    var size: CGFloat = 16

    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("ti-\(name)")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// Title, icon and optional second line of a menu item.
struct MenuLabel: View {
    let title: String
    let icon: String
    var subtitle: String?

    init(_ title: String, icon: String, subtitle: String? = nil) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
    }

    var body: some View {
        // Menus ignore frames and draw an image at its own size, so the image itself is sized.
        if let image = Self.image(icon) { Image(nsImage: image) }
        Text(title)
        if let subtitle { Text(subtitle) }
    }

    static func image(_ icon: String) -> NSImage? {
        guard let image = NSImage(named: "ti-\(icon)")?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        return image
    }
}

/// A titled group: icon and title above a rounded panel.
struct Card<Content: View, Accessory: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                TablerIcon(icon).foregroundStyle(.secondary)
                Text(title).font(.headline)
                Spacer()
                accessory
            }
            .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

extension Card where Accessory == EmptyView {
    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, icon: icon, accessory: { EmptyView() }, content: content)
    }
}

/// Label in a fixed column on the left, control on the right.
struct Row<Control: View>: View {
    let label: String
    var labelWidth: CGFloat? = 70
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: labelWidth, alignment: .leading)
                .fixedSize(horizontal: labelWidth == nil, vertical: false)
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: 22)
    }
}

/// Slider with its value in pixels.
struct PixelSlider: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void

    var body: some View {
        Row(label: label) {
            LiveSlider(value: value, range: range, onChange: onChange) { shown in
                NumberField(value: shown, placeholder: "0", suffix: "px", help: "\(label) in pixels, \(Int(range.lowerBound))–\(Int(range.upperBound))") { value in
                    onChange(min(max((value ?? range.lowerBound).rounded(), range.lowerBound), range.upperBound))
                }
            }
        }
    }
}

/// Slider with the field for its number. While it moves, both show the slider's own value: the slide follows
/// right away, the rest of the inspector once the slider pauses, see `EditorModel.settled`.
struct LiveSlider<Field: View>: View {
    let value: Double
    let range: ClosedRange<Double>
    /// 1 moves in whole numbers, 10 in tenths.
    var stepsPerUnit = 1.0
    let onChange: (Double) -> Void
    /// Gets the value to show.
    @ViewBuilder let field: (Double) -> Field

    @Environment(EditorModel.self) private var editor
    @State private var live: Double?

    var body: some View {
        let shown = live ?? value
        Slider(value: Binding(get: { shown }, set: { raw in
            let new = (raw * stepsPerUnit).rounded() / stepsPerUnit
            live = new
            editor.drag { onChange(new) }
        }), in: range)
            .controlSize(.small)
            .onChange(of: value) { live = nil }
        field(shown).frame(width: 64)
    }
}

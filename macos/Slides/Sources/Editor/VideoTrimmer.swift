@preconcurrency import AVFoundation
import SlidesCore
import SwiftUI

/// Trims the slide's videos, right below the slide. With several videos the numbers pick one, or a click on it.
struct TrimBar: View {
    static let height = 66.0

    let editor: EditorModel
    let slide: Slide

    var body: some View {
        let slots = slide.slots.indices.filter { slide.slots[$0]?.kind == .video }
        if let slot = editor.trimSlot.flatMap({ slots.contains($0) ? $0 : nil }) ?? slots.first, let media = slide.slots[slot] {
            VideoTrimmer(editor: editor, slideID: slide.id, slot: slot, slots: slots, media: media, url: editor.mediaURL(media.file))
                .id("\(slide.id)-\(slot)-\(media.file)")
                .frame(height: Self.height)
        }
    }
}

/// Frames of the whole video with a handle at each end, and start and end in seconds below.
private struct VideoTrimmer: View {
    let editor: EditorModel
    let slideID: Slide.ID
    let slot: Int
    /// All slots with a video.
    let slots: [Int]
    let media: Media
    let url: URL

    @State private var duration: Double?
    @State private var frames: [Int: CGImage] = [:]
    /// The part while a handle is dragged; the project only changes on release.
    @State private var dragged: Span?
    @State private var scrubber: VideoScrubber?

    private struct Span: Equatable {
        var start: Double
        var end: Double
    }

    private static let frameCount = 7
    private static let height = 36.0
    /// Width of a handle. They sit outside the kept part, so they never overlap.
    private static let bar = 10.0

    private var span: Span {
        dragged ?? Span(start: media.startTime, end: media.trim?.end ?? duration ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            strip
                .frame(height: Self.height)
            HStack(spacing: 6) {
                NumberField(value: rounded(span.start), placeholder: "0", suffix: "s", help: "Start in seconds") { value in
                    commit(Span(start: value ?? 0, end: span.end))
                }
                .frame(width: 64)
                Spacer(minLength: 0)
                if slots.count > 1 {
                    Segmented(segments: slots.map { .init(value: $0, title: "\($0 + 1)") }, selection: slot) { editor.trimSlot = $0 }
                        .fixedSize()
                        .help("Video to trim, by slot")
                }
                Text("\(span.end - span.start, format: .number.precision(.fractionLength(1))) s")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .help(slots.count > 1 ? "Length. The slide ends with its shortest video." : "Length")
                Spacer(minLength: 0)
                NumberField(value: rounded(span.end), placeholder: "End", suffix: "s", help: "End in seconds") { value in
                    commit(Span(start: span.start, end: value ?? duration ?? span.end))
                }
                .frame(width: 64)
            }
        }
        .disabled(duration == nil)
        .contextMenu {
            Button("Reset Trim") { commit(Span(start: 0, end: duration ?? 0)) }.disabled(media.trim == nil)
        }
        .task {
            duration = await MediaLoader.duration(at: url)
            await loadFrames()
        }
        .onDisappear {
            scrubber?.stop()
            if dragged != nil { editor.endScrubbing() }
        }
    }

    private var strip: some View {
        GeometryReader { proxy in
            let bar = Self.bar
            let width = max(proxy.size.width - 2 * bar, 1)
            let length = max(duration ?? 0, 0.001)
            let left = bar + span.start / length * width
            let right = bar + (duration == nil ? width : span.end / length * width)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<Self.frameCount, id: \.self) { index in
                        Color(white: 0.5).opacity(0.2)
                            .overlay {
                                if let frame = frames[index] {
                                    Image(decorative: frame, scale: 1).resizable().scaledToFill()
                                }
                            }
                            .clipped()
                    }
                }
                .padding(.horizontal, bar)
                Color.black.opacity(0.6)
                    .frame(width: max(left - bar, 0))
                    .offset(x: bar)
                Color.black.opacity(0.6)
                    .frame(width: max(bar + width - right, 0))
                    .offset(x: right)
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .frame(width: max(right - left, 0) + 2 * bar)
                    .offset(x: left - bar)
                    .allowsHitTesting(false)
                handle(x: left - bar, alignment: .leading, width: width, length: length) { $0.start = min(max($1, 0), max($0.end - Trim.minLength, 0)) } time: { $0.start }
                handle(x: right, alignment: .trailing, width: width, length: length) { $0.end = max(min($1, length), min($0.start + Trim.minLength, length)) } time: { $0.end }
            }
            .coordinateSpace(.named("trim"))
        }
    }

    /// A bar next to the kept part, before its start or after its end.
    private func handle(
        x: Double, alignment: HorizontalAlignment, width: Double, length: Double,
        move: @escaping (inout Span, Double) -> Void, time: @escaping (Span) -> Double
    ) -> some View {
        let left = alignment == .leading
        return UnevenRoundedRectangle(
            topLeadingRadius: left ? 5 : 0, bottomLeadingRadius: left ? 5 : 0,
            bottomTrailingRadius: left ? 0 : 5, topTrailingRadius: left ? 0 : 5
        )
            .fill(Color.accentColor)
            .overlay(Capsule().fill(.white).frame(width: 2, height: 14))
            .frame(width: Self.bar, height: Self.height)
            .contentShape(Rectangle())
            .offset(x: x)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("trim"))
                    .onChanged { value in
                        var next = dragged ?? span
                        // From where the part was, so grabbing a handle off its edge doesn't jump.
                        let from = time(Span(start: media.startTime, end: media.trim?.end ?? length))
                        move(&next, from + value.translation.width / width * length)
                        guard next != dragged else { return }
                        dragged = next
                        scrub(to: time(next))
                    }
                    .onEnded { _ in
                        if let dragged { commit(dragged) }
                    }
            )
            .pointerStyle(.columnResize)
            .help(left ? "Drag to set the start" : "Drag to set the end")
    }

    private func scrub(to time: Double) {
        let scrubber = scrubber ?? VideoScrubber(url: url)
        self.scrubber = scrubber
        scrubber.show(time) { editor.showScrubbed($0, slot: slot, in: slideID) }
    }

    private func commit(_ span: Span) {
        guard let duration else { return }
        scrubber?.stop()
        let start = Trim(start: span.start, end: span.end, duration: duration)?.start ?? 0
        editor.setTrim(start: span.start, end: span.end, duration: duration, slot: slot, in: slideID)
        dragged = nil
        Task {
            // Keeps the frame of the drag until the slot has the new first one.
            await MediaCache.shared.preloadPoster(url, time: start)
            if dragged == nil { editor.endScrubbing() }
        }
    }

    private func rounded(_ seconds: Double) -> Double { (seconds * 10).rounded() / 10 }

    private func loadFrames() async {
        guard let duration else { return }
        let step = duration / Double(Self.frameCount)
        for index in 0..<Self.frameCount where frames[index] == nil {
            guard !Task.isCancelled else { return }
            frames[index] = await MediaLoader.videoPoster(at: url, time: (Double(index) + 0.5) * step, maxPixelSize: 200)
        }
    }
}

/// Decodes the frame under a dragged handle. While one decodes only the latest position waits.
@MainActor
private final class VideoScrubber {
    private let url: URL
    private var wanted: Double?
    private var task: Task<Void, Never>?

    init(url: URL) { self.url = url }

    func show(_ time: Double, onFrame: @escaping (CGImage) -> Void) {
        wanted = time
        guard task == nil else { return }
        task = Task {
            while let time = wanted, !Task.isCancelled {
                wanted = nil
                let frame = await MediaLoader.videoFrame(at: url, time: time, maxPixelSize: 1280)
                if let frame, !Task.isCancelled { onFrame(frame) }
            }
            if !Task.isCancelled { task = nil }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        wanted = nil
    }
}

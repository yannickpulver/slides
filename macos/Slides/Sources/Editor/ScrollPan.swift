import AppKit
import SwiftUI

/// Two-finger scrolling on the trackpad over this view, which SwiftUI has no gesture for.
/// Goes behind a view and never takes clicks. A mouse wheel is left alone, and so is the glide
/// after lifting the fingers: a photo stays where they let go of it.
struct ScrollPan: NSViewRepresentable {
    /// Whether a scroll starting at this point (from the view's top left) counts.
    let accepts: (CGPoint) -> Bool
    /// Points moved since the last call, and since the fingers went down.
    let onPan: (_ delta: CGSize, _ total: CGSize) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> ScrollView { ScrollView(pan: self) }

    func updateNSView(_ view: ScrollView, context: Context) { view.pan = self }

    final class ScrollView: NSView {
        var pan: ScrollPan
        /// From the start of an accepted scroll until the next one, so its glide is caught too.
        private var active = false
        private var total = CGSize.zero
        private var monitor: Any?

        init(pan: ScrollPan) {
            self.pan = pan
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        /// Returns whether the event was for this view.
        private func handle(_ event: NSEvent) -> Bool {
            if event.phase == .began {
                let point = convert(event.locationInWindow, from: nil)
                active = event.window === window && bounds.contains(point) && pan.accepts(point)
                total = .zero
            }
            guard active, event.phase != [] || event.momentumPhase != [] else { return false }
            if event.phase == .began || event.phase == .changed {
                let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
                total.width += delta.width
                total.height += delta.height
                if delta != .zero { pan.onPan(delta, total) }
            } else if event.phase == .ended || event.phase == .cancelled {
                pan.onEnd()
            }
            return true
        }
    }
}

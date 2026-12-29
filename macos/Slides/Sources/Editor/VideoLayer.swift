import AVFoundation
import SlidesCore
import SwiftUI

/// Muted, looping video; a trimmed one loops its part. The player layer applies the video's rotation itself.
struct VideoLayer: NSViewRepresentable {
    let url: URL
    let trim: Trim?
    let playing: Bool

    func makeNSView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.load(url, trim: trim)
        return view
    }

    func updateNSView(_ view: PlayerView, context: Context) {
        if view.url != url || view.trim != trim { view.load(url, trim: trim) }
        if playing { view.player.play() } else { view.player.pause() }
    }

    static func dismantleNSView(_ view: PlayerView, coordinator: ()) {
        view.player.pause()
        view.player.removeAllItems()
    }

    final class PlayerView: NSView {
        let player = AVQueuePlayer()
        private(set) var url: URL?
        private(set) var trim: Trim?
        private var looper: AVPlayerLooper?
        private let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            player.isMuted = true
            playerLayer.player = player
            // The SwiftUI frame already has the video's aspect ratio.
            playerLayer.videoGravity = .resize
            layer = playerLayer
        }

        required init?(coder: NSCoder) { fatalError() }

        func load(_ url: URL, trim: Trim?) {
            self.url = url
            self.trim = trim
            player.removeAllItems()
            let range = trim.map {
                CMTimeRange(start: CMTime(seconds: $0.start, preferredTimescale: 600), end: CMTime(seconds: $0.end, preferredTimescale: 600))
            }
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url), timeRange: range ?? .invalid)
        }
    }
}

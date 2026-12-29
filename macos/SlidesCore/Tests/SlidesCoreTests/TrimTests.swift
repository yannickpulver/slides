@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

/// Part of the export suite, so all video tests run one at a time.
extension ExportTests {
    @Test func staysInsideTheVideo() {
        #expect(Trim(start: 0, end: 10, duration: 10) == nil)
        #expect(Trim(start: -3, end: 99, duration: 10) == nil)
        let part = Trim(start: 2, end: 5, duration: 10)
        #expect(part?.start == 2 && part?.end == 5)
        // Never shorter than the minimum, also at the very end.
        #expect(Trim(start: 4, end: 1, duration: 10)?.length == Trim.minLength)
        #expect(Trim(start: 20, end: 20, duration: 10)?.start == 10 - Trim.minLength)
        // A video shorter than the minimum can't be trimmed.
        #expect(Trim(start: 0.1, end: 0.2, duration: 0.3) == nil)
    }

    @Test func olderMediaHasNoTrim() throws {
        let json = #"{"file":"a.mov","kind":"video","crop":{"x":0,"y":0,"zoom":1}}"#
        #expect(try JSONDecoder().decode(Media.self, from: Data(json.utf8)).trim == nil)
    }

    @Test(.timeLimit(.minutes(1))) func exportsOnlyTheTrimmedPart() async throws {
        let folder = Fixtures.tempFolder()
        // Red and silent for a second, then green with a tone.
        let clip = try await Fixtures.video(seconds: 3, audio: true, greenFrom: 1, in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: clip.lastPathComponent, kind: .video, trim: Trim(start: 1.2, end: 2.2, duration: 3))], at: nil)
        let exporter = Exporter(project: project, scale: 1) { folder.appending(path: $0) }

        let poster = try #require(await exporter.render(slideAt: 0).first)
        #expect(isGreen(poster))

        let url = try await exporter.export(to: Fixtures.tempFolder()) { _ in }[0]
        #expect(abs(try await AVURLAsset(url: url).load(.duration).seconds - 1) < 0.1)
        for time in [0, 0.5, 0.9] {
            #expect(isGreen(try #require(await MediaLoader.videoPoster(at: url, time: time))))
        }
        // The tone is there from the start and lasts to the end.
        #expect(try await loudness(of: url, from: 0.1, to: 0.3) > 1000)
        #expect(try await loudness(of: url, from: 0.7, to: 0.9) > 1000)
    }

    @Test(.timeLimit(.minutes(1))) func frameAtTheVeryEnd() async throws {
        let clip = try await Fixtures.video(seconds: 2, greenFrom: 1, in: Fixtures.tempFolder())
        #expect(isGreen(try #require(await MediaLoader.videoFrame(at: clip, time: 2))))
        #expect(await MediaLoader.duration(at: clip) == 2)
    }

    @Test(.timeLimit(.minutes(1))) func sameVideoTrimmedTwoWays() async throws {
        let folder = Fixtures.tempFolder()
        let file = try await Fixtures.video(seconds: 2, greenFrom: 1, in: folder).lastPathComponent
        var project = Project(name: "Test")
        project.slides[0].place([
            Media(file: file, kind: .video, trim: Trim(start: 0, end: 0.8, duration: 2)),
            Media(file: file, kind: .video, trim: Trim(start: 1.1, end: 2, duration: 2)),
        ], at: nil)
        let url = try await Exporter(project: project, scale: 1) { folder.appending(path: $0) }.export(to: Fixtures.tempFolder()) { _ in }[0]
        // As long as the shorter part.
        #expect(abs(try await AVURLAsset(url: url).load(.duration).seconds - 0.8) < 0.1)
        let frame = try #require(await MediaLoader.videoPoster(at: url, time: 0.5))
        let top = frame.pixel(x: 384, y: 250), bottom = frame.pixel(x: 384, y: 770)
        #expect(top.r > 150 && top.g < 90, "\(top)")
        #expect(isGreen(bottom), "\(bottom)")
    }

    private func isGreen(_ image: CGImage) -> Bool {
        isGreen(image.pixel(x: image.width / 2, y: image.height / 2))
    }

    /// The video color conversion differs a bit between Macs: pure green comes back with a red of about 60.
    private func isGreen(_ pixel: (r: Int, g: Int, b: Int)) -> Bool {
        pixel.g > 150 && pixel.r < 90
    }

    /// Peak sample between two times.
    private func loudness(of url: URL, from: Double, to: Double) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var peak = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let data = try sample.dataBuffer?.dataBytes() else { continue }
            data.withUnsafeBytes { bytes in
                for value in bytes.bindMemory(to: Int16.self) { peak = max(peak, abs(Int(value))) }
            }
        }
        return peak
    }
}

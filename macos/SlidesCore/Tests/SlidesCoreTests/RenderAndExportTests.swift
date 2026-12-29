@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

struct RenderTests {
    @Test func showCropDimsTheRestOfThePhoto() {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image, crop: Crop(zoom: 2))], at: nil)
        slide.style.showCrop = true
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["red": Fixtures.image(width: 300, height: 400, color: RGB(r: 1, g: 0, b: 0))],
            background: nil
        )
        let image = renderer.render(part: 0)!
        // Outside the box (192...576 × 256...768): dimmed. Inside, off the lines: as is.
        #expect((148...158).contains(image.pixel(x: 50, y: 50).r))
        #expect(image.pixel(x: 250, y: 300) == (255, 0, 0))
        // The outline is white.
        #expect(image.pixel(x: 300, y: 257) == (255, 255, 255))
    }

    @Test func borderShowsSlideColor() {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image)], at: nil)
        slide.style.border = 100
        slide.style.color = .black
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["red": Fixtures.image(width: 300, height: 400, color: RGB(r: 1, g: 0, b: 0))],
            background: nil
        )
        let image = renderer.render(part: 0)!
        #expect(image.width == 768 && image.height == 1024)
        #expect(image.pixel(x: 50, y: 50) == (0, 0, 0))
        #expect(image.pixel(x: 384, y: 512) == (255, 0, 0))
    }

    @Test func landscapeRendersWide() {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image)], at: nil)
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .landscape4x3),
            scale: 2,
            images: ["red": Fixtures.image(width: 400, height: 300, color: RGB(r: 1, g: 0, b: 0))],
            background: nil
        )
        let image = renderer.render(part: 0)!
        #expect(image.width == 2048 && image.height == 1536)
        #expect(image.pixel(x: 10, y: 10) == (255, 0, 0))
    }

    @Test func rotationTurnsClockwise() {
        var slide = Slide()
        slide.place([Media(file: "halves", kind: .image, crop: Crop(angle: 30))], at: nil)
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["halves": Fixtures.halves(width: 400, height: 400)],
            background: nil
        )
        let image = renderer.render(part: 0)!
        // The red/blue seam tilts clockwise: red above the center, blue below.
        #expect(image.pixel(x: 384, y: 312) == (255, 0, 0))
        #expect(image.pixel(x: 384, y: 712) == (0, 0, 255))
    }

    @Test func rotatedPhotoStillCoversTheSlotWhenPannedToTheEdge() {
        for angle in [-45.0, -7.5, 0.3, 12, 45] {
            var slide = Slide()
            slide.place([Media(file: "red", kind: .image, crop: Crop(x: 1, y: -1, zoom: 1.2, angle: angle))], at: nil)
            slide.style.color = .black
            let renderer = SlideRenderer(
                layout: SlideLayout(slide: slide, format: .portrait4x3),
                scale: 1,
                images: ["red": Fixtures.image(width: 600, height: 400, color: RGB(r: 1, g: 0, b: 0))],
                background: nil
            )
            let image = renderer.render(part: 0)!
            for (x, y) in [(2, 2), (765, 2), (2, 1021), (765, 1021)] {
                #expect(image.pixel(x: x, y: y) == (255, 0, 0), "angle \(angle) at \(x),\(y)")
            }
        }
    }

    @Test func scaleMultipliesPixels() {
        let renderer = SlideRenderer(layout: SlideLayout(slide: Slide(), format: .portrait16x9), scale: 2, images: [:], background: nil)
        let image = renderer.render(part: 0)!
        #expect(image.width == 1152 && image.height == 2048)
        #expect(image.pixel(x: 10, y: 10) == (255, 255, 255))
    }

    @Test func panoramaPartsSplitOnePhoto() {
        var slide = Slide()
        slide.choose(.single, span: 2)
        slide.place([Media(file: "halves", kind: .image)], at: nil)
        // Two 3:4 frames make a 1536 × 1024 (3:2) canvas; the 3:2 photo fits exactly.
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["halves": Fixtures.halves(width: 600, height: 400)],
            background: nil
        )
        let left = renderer.render(part: 0)!
        let right = renderer.render(part: 1)!
        #expect(left.pixel(x: 384, y: 512) == (255, 0, 0))
        #expect(right.pixel(x: 384, y: 512) == (0, 0, 255))
    }

    @Test func backgroundImageBlursWithoutLosingSize() {
        var slide = Slide()
        slide.style.backgroundImage = "bg"
        slide.style.blur = 40
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: [:],
            background: Fixtures.halves(width: 400, height: 400)
        )
        let image = renderer.render(part: 0)!
        // Far from the seam stays pure, the seam blends.
        #expect(image.pixel(x: 10, y: 512).r > 240)
        let seam = image.pixel(x: 384, y: 512)
        #expect(seam.r > 60 && seam.b > 60)
    }

    @Test func filmEdgeDraws() {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image)], at: nil)
        slide.style.filmEdge = .gateBlack
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["red": Fixtures.image(width: 300, height: 400, color: RGB(r: 1, g: 0, b: 0))],
            background: nil
        )
        let image = renderer.render(part: 0)!
        // The black gate edge covers the corner of the red photo, the center stays red.
        #expect(image.pixel(x: 2, y: 2).r < 60)
        #expect(image.pixel(x: 384, y: 512) == (255, 0, 0))
        #expect(FilmEdge.allCases.allSatisfy { $0.isFrame || $0.url != nil })
    }

    @Test func filmEdgeMatchesTheBackgroundAndTakesATint() {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image)], at: nil)
        slide.style.filmEdge = .gateWhite
        func corner() -> (r: Int, g: Int, b: Int) {
            let renderer = SlideRenderer(
                layout: SlideLayout(slide: slide, format: .portrait4x3),
                scale: 1,
                images: ["red": Fixtures.image(width: 300, height: 400, color: RGB(r: 1, g: 0, b: 0))],
                background: nil
            )
            return renderer.render(part: 0)!.pixel(x: 2, y: 2)
        }
        // The white edge is the same pure white as the default background.
        #expect(corner() == (255, 255, 255))
        slide.style.filmEdge = .gateBlack
        #expect(corner() == (0, 0, 0))
        slide.style.filmEdgeColor = RGB(r: 0, g: 0, b: 1)
        #expect(corner() == (0, 0, 255))
    }

    @Test(arguments: [FilmEdge.roll, .instant]) func framesLeaveNoGapNextToThePhoto(edge: FilmEdge) {
        var slide = Slide()
        slide.place([Media(file: "red", kind: .image)], at: nil)
        slide.style.color = RGB(r: 0, g: 1, b: 0)
        slide.style.choose(edge)
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: 1,
            images: ["red": Fixtures.image(width: 300, height: 400, color: RGB(r: 1, g: 0, b: 0))],
            background: nil
        )
        let image = renderer.render(part: 0)!
        #expect(image.pixel(x: 384, y: 512) == (255, 0, 0))
        // The frame has its own color, give or take the grain.
        let frame = image.pixel(x: 384, y: 6)
        #expect(abs(frame.r - Int(edge.color.r * 255)) < 14)
        // The green background never shows between frame and photo.
        for y in stride(from: 1, to: 1023, by: 37) {
            for x in 0..<768 {
                let pixel = image.pixel(x: x, y: y)
                #expect(pixel.g <= pixel.r + 14)
            }
        }
    }
}

struct FilmFrameSeamTests {
    /// At odd scales edges fall between pixels; the white background must not shine through there.
    @Test(arguments: [0.51, 0.77, 1.13, 2.11]) func noBackgroundShinesThrough(scale: Double) {
        var slide = Slide()
        slide.place([Media(file: "black", kind: .image)], at: nil)
        slide.style.choose(.roll)
        slide.style.filmEdgeWidth = 29
        let renderer = SlideRenderer(
            layout: SlideLayout(slide: slide, format: .portrait4x3),
            scale: scale,
            images: ["black": Fixtures.image(width: 300, height: 400, color: .black)],
            background: nil
        )
        let image = renderer.render(part: 0)!
        // Right of the edge print there is only film base and black photo.
        var brightest = 0
        for y in stride(from: 0, to: image.height, by: 7) {
            for x in Int(45 * scale)..<image.width { brightest = max(brightest, image.pixel(x: x, y: y).b) }
        }
        for x in stride(from: Int(45 * scale), to: image.width, by: 7) {
            for y in 0..<image.height { brightest = max(brightest, image.pixel(x: x, y: y).b) }
        }
        #expect(brightest < 50)
    }
}

/// One at a time, with the trim tests: several video encoders at once can hang a virtual Mac on CI.
@Suite(.serialized) struct ExportTests {
    @Test func namesFollowFrameOrder() {
        var project = Project(name: "Test")
        project.slides[0].choose(.single, span: 2)
        let id = project.insertSlide(after: nil)
        project.updateSlide(id) { $0.place([Media(file: "v.mov", kind: .video)], at: nil) }
        let names = Exporter(project: project, scale: 2) { URL(filePath: "/\($0)") }.fileNames()
        let first = project.slides[0].id.uuidString.prefix(8).lowercased()
        let second = id.uuidString.prefix(8).lowercased()
        #expect(names == ["slide1-\(first)-1@2x.png", "slide2-\(first)-2@2x.png", "slide3-\(second)@2x.mp4"])
    }

    @Test func renderGivesOneImagePerPanoramaPart() async throws {
        let folder = Fixtures.tempFolder()
        let photo = Fixtures.writePNG(Fixtures.image(width: 100, height: 100, color: .black), named: "p.png", in: folder)
        var project = Project(name: "Test")
        project.slides[0].choose(.single, span: 3)
        project.slides[0].place([Media(file: "p.png", kind: .image)], at: nil)

        let images = await Exporter(project: project, scale: 1) { _ in photo }.render(slideAt: 0)
        #expect(images.count == 3)
        #expect(images[1].width == 768 && images[1].pixel(x: 384, y: 512) == (0, 0, 0))
        let png = try #require(Exporter.pngData(images[0]))
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func thumbnailsGiveSmallFramesPerPanoramaPart() async {
        let folder = Fixtures.tempFolder()
        let photo = Fixtures.writePNG(Fixtures.image(width: 100, height: 100, color: .black), named: "p.png", in: folder)
        var slide = Slide()
        slide.choose(.single, span: 2)
        slide.place([Media(file: "p.png", kind: .image)], at: nil)

        let frames = await SlideRenderer.thumbnails(of: slide, format: .portrait4x3, height: 256) { _ in photo }
        #expect(frames.count == 2)
        #expect(frames[1].width == 192 && frames[1].height == 256)
        #expect(frames[1].pixel(x: 96, y: 128) == (0, 0, 0))
    }

    @Test func exportWritesDatedPNGs() async throws {
        let folder = Fixtures.tempFolder()
        let photo = Fixtures.writePNG(Fixtures.image(width: 100, height: 100, color: .black), named: "p.png", in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: "p.png", kind: .image)], at: nil)
        project.insertSlide(after: nil)
        project.insertSlide(after: nil)
        let out = folder.appending(path: "out", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let urls = try await Exporter(project: project, scale: 1) { _ in photo }.export(to: out) { _ in }
        // Renamed for posting, a file still says which project it is from.
        let renamed = out.appending(path: "01.png")
        try FileManager.default.copyItem(at: urls[0], to: renamed)
        #expect(ExportOrigin.project(of: renamed) == project.id)
        try FileManager.default.removeItem(at: renamed)
        #expect(urls.count == 3)
        let dates = urls.map { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        #expect(dates[0] < dates[1] && dates[1] < dates[2])
        let exported = try #require(MediaLoader.image(at: urls[0]))
        #expect(exported.pixel(x: 384, y: 512) == (0, 0, 0))
    }

    @Test(.timeLimit(.minutes(1))) func exportWritesVideoOfShortestClip() async throws {
        let folder = Fixtures.tempFolder()
        let long = try await Fixtures.video(seconds: 2, audio: true, in: folder)
        let short = try await Fixtures.video(seconds: 1, width: 240, height: 320, in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([
            Media(file: long.lastPathComponent, kind: .video),
            Media(file: short.lastPathComponent, kind: .video),
        ], at: nil)
        let out = Fixtures.tempFolder()

        // Scale 2 with audio: the writer interleaves both tracks.
        let urls = try await Exporter(project: project, scale: 2) { folder.appending(path: $0) }.export(to: out) { _ in }
        let asset = AVURLAsset(url: urls[0])
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 1) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1536, height: 2048))
        let frame = try #require(await MediaLoader.videoPoster(at: urls[0]))
        let top = frame.pixel(x: 768, y: 500)
        #expect(top.g > 150 && top.r < 60)
    }

    @Test(arguments: [
        (4000, 5333, 3072, 4096),  // larger than 4x: capped
        (2400, 3200, 2400, 3200),  // between: pixel for pixel
        (600, 800, 1536, 2048),    // smaller than 2x: 2x
    ])
    func sizeFollowsPhoto(photo: (Int, Int, Int, Int)) async throws {
        let folder = Fixtures.tempFolder()
        let file = Fixtures.writePNG(Fixtures.image(width: photo.0, height: photo.1, color: .black), named: "p.png", in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: file.lastPathComponent, kind: .image)], at: nil)

        let exporter = Exporter(project: project, scale: 4, minScale: 2) { folder.appending(path: $0) }
        let urls = try await exporter.export(to: Fixtures.tempFolder()) { _ in }
        let image = try #require(MediaLoader.image(at: urls[0]))
        #expect(image.width == photo.2 && image.height == photo.3)
        #expect(!urls[0].lastPathComponent.contains("@"))
    }

    @Test func zoomedPhotoNeedsMorePixels() async throws {
        let folder = Fixtures.tempFolder()
        let file = Fixtures.writePNG(Fixtures.image(width: 3072, height: 4096, color: .black), named: "p.png", in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: file.lastPathComponent, kind: .image, crop: Crop(zoom: 2))], at: nil)

        // Zoomed 2×, the 3072 px photo covers the frame at 2× pixel for pixel.
        let images = await Exporter(project: project, scale: 4, minScale: 1) { folder.appending(path: $0) }.render(slideAt: 0)
        #expect(images.first?.width == 1536)
    }

    @Test(.timeLimit(.minutes(1))) func videoSizeFollowsClip() async throws {
        let folder = Fixtures.tempFolder()
        let clip = try await Fixtures.video(seconds: 1, width: 1200, height: 1600, in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: clip.lastPathComponent, kind: .video)], at: nil)

        let urls = try await Exporter(project: project, scale: 4, minScale: 1) { folder.appending(path: $0) }.export(to: Fixtures.tempFolder()) { _ in }
        let track = try #require(try await AVURLAsset(url: urls[0]).loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1200, height: 1600))
    }

    @Test(.timeLimit(.minutes(1))) func exportWritesVideoAtInstagramSize() async throws {
        let folder = Fixtures.tempFolder()
        let clip = try await Fixtures.video(seconds: 1, in: folder)
        var project = Project(name: "Test")
        project.slides[0].place([Media(file: clip.lastPathComponent, kind: .video)], at: nil)

        // Scale 4 of 3:4 is 3072 × 4096, Instagram's largest photo size.
        let urls = try await Exporter(project: project, scale: 4) { folder.appending(path: $0) }.export(to: Fixtures.tempFolder()) { _ in }
        let track = try #require(try await AVURLAsset(url: urls[0]).loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 3072, height: 4096))
    }
}

struct LibraryTests {
    @Test func createSaveListTrash() throws {
        let library = ProjectLibrary(root: Fixtures.tempFolder())
        var (project, url) = try library.create(name: "Trip")
        project.name = "Trip 2"
        try library.save(project, at: url, cover: Fixtures.image(width: 10, height: 10, color: .white))
        let listed = library.list()
        #expect(listed.map(\.name) == ["Trip 2"])
        #expect(FileManager.default.fileExists(atPath: listed[0].coverURL.path))
        #expect(try library.load(url) == project)
        try library.trash(url)
        #expect(library.list().isEmpty)
    }

    @Test func importReusesSameFile() throws {
        let folder = Fixtures.tempFolder()
        let library = ProjectLibrary(root: folder.appending(path: "lib"))
        let (_, url) = try library.create(name: "P")
        let photo = Fixtures.writePNG(Fixtures.image(width: 10, height: 10, color: .black), named: "a.png", in: folder)
        #expect(try library.importMedia(photo, into: url) == "a.png")
        #expect(try library.importMedia(photo, into: url) == "a.png")
        // Same name, other content → new name.
        let other = Fixtures.tempFolder()
        let different = Fixtures.writePNG(Fixtures.image(width: 50, height: 50, color: .white), named: "a.png", in: other)
        #expect(try library.importMedia(different, into: url) == "a-1.png")
    }

    @Test func originIsThePathOutsideTheProject() throws {
        let folder = Fixtures.tempFolder()
        let library = ProjectLibrary(root: folder.appending(path: "lib"))
        let (_, url) = try library.create(name: "P")
        let photo = Fixtures.writePNG(Fixtures.image(width: 10, height: 10, color: .black), named: "a.png", in: folder)
        #expect(library.origin(of: photo, in: url) == photo.standardizedFileURL.path)
        let file = try library.importMedia(photo, into: url)
        #expect(library.origin(of: library.mediaURL(file, in: url), in: url) == nil)
    }

    @Test func originSurvivesSavingAndOlderProjectsOpenWithoutIt() throws {
        let library = ProjectLibrary(root: Fixtures.tempFolder())
        var (project, url) = try library.create(name: "P")
        project.slides[0].place([Media(file: "a.jpg", kind: .image, origin: "/Photos/Trip/a.jpg")], at: nil)
        project.slides[0].addFreePhoto(FreePhoto(file: "b.jpg", x: 0, y: 0, width: 100, aspect: 1, origin: "/Photos/Trip/b.jpg"))
        try library.save(project, at: url)
        #expect(try library.load(url) == project)

        // A project from before the origin has no such key.
        let file = url.appending(path: ProjectLibrary.projectFile)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        let old = lines.filter { !$0.contains("\"origin\"") }.joined(separator: "\n")
        #expect(old.split(separator: "\n").count == lines.count - 2)
        try old.write(to: file, atomically: true, encoding: .utf8)
        let slide = try library.load(url).slides[0]
        #expect(slide.slots[0]?.file == "a.jpg")
        #expect(slide.slots[0]?.origin == nil)
        #expect(slide.freePhotos[0].file == "b.jpg")
        #expect(slide.freePhotos[0].origin == nil)
    }
}

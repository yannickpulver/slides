import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

struct FreeGradientTests {
    private func render(_ slide: Slide, images: [String: CGImage] = [:], part: Int = 0) -> CGImage {
        SlideRenderer(layout: SlideLayout(slide: slide, format: .portrait4x3), scale: 1, images: images, background: nil).render(part: part)!
    }

    private func gradient(_ shape: FreeGradient.Shape = .linear, from: Double = 100, to: Double = 0) -> FreeGradient {
        FreeGradient(shape: shape, start: .init(x: 384, y: 900, opacity: from), end: .init(x: 384, y: 500, opacity: to))
    }

    @Test func linearFadesFromStartToEnd() {
        var slide = Slide()
        slide.addGradient(gradient())
        let image = render(slide)
        // Before the start full black, past the end the white background, half way in between.
        #expect(image.pixel(x: 10, y: 1000) == (0, 0, 0))
        #expect(image.pixel(x: 10, y: 400) == (255, 255, 255))
        #expect((120...135).contains(image.pixel(x: 700, y: 700).r))
    }

    @Test func radialFadesOutwardInACircle() {
        var slide = Slide()
        slide.addGradient(FreeGradient(shape: .radial, start: .init(x: 384, y: 512, opacity: 100), end: .init(x: 384, y: 312, opacity: 0)))
        let image = render(slide)
        #expect(image.pixel(x: 384, y: 512).r < 5)
        #expect((115...140).contains(image.pixel(x: 484, y: 512).r))
        #expect(image.pixel(x: 384, y: 720) == (255, 255, 255))
    }

    @Test func transparentEndColorDoesNotTintTheFade() {
        var slide = Slide()
        slide.style.color = RGB(r: 1, g: 0, b: 0)
        var red = gradient()
        red.start.color = RGB(r: 1, g: 0, b: 0)
        red.end.color = .white
        slide.addGradient(red)
        let pixel = render(slide).pixel(x: 384, y: 700)
        #expect(pixel.r >= 254 && pixel.g <= 1 && pixel.b <= 1)
    }

    @Test func panoramaFramesContinueTheGradient() {
        var slide = Slide()
        slide.choose(.single, span: 2)
        slide.addGradient(FreeGradient(start: .init(x: 0, y: 0, opacity: 100), end: .init(x: 1536, y: 0, opacity: 0)))
        let left = render(slide, part: 0).pixel(x: 767, y: 500).r
        let right = render(slide, part: 1).pixel(x: 0, y: 500).r
        #expect(abs(left - right) <= 2 && (115...140).contains(left))
    }

    @Test func goesBetweenPhotosAndText() {
        var slide = Slide()
        let photo = slide.addFreePhoto(FreePhoto(file: "a", x: 0, y: 0, width: 100, aspect: 1))
        let text = slide.addText(TextBox(text: "Hi", x: 0, y: 0))
        let gradient = slide.addGradient(gradient())
        #expect(slide.freeItems.map(\.id) == [photo, gradient, text])
    }

    @Test func survivesSavingAndDuplicating() throws {
        var project = Project(name: "Test")
        let id = project.slides[0].addGradient(gradient(.radial))
        let opened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(opened.slides == project.slides)
        let copy = project.duplicateSlide(project.slides[0].id)!
        #expect(project.slides[project.index(of: copy)!].gradients[0].id != id)
    }

    @Test func endsOnTheCanvasStayOnItInALowerFormat() {
        var project = Project(name: "Test")
        project.slides[0].addGradient(FreeGradient(in: CGRect(x: 0, y: 0, width: 768, height: 1024)))
        let before = project
        project.format = .landscape4x3
        project.keepFreeItemsOnCanvas(after: before)
        #expect(project.slides[0].gradients[0].start.y == project.format.height)
    }

    @Test func endsCanLieNextToTheCanvas() {
        var project = Project(name: "Test")
        let id = project.slides[0].addGradient(FreeGradient(start: .init(x: -200, y: 1400, opacity: 100), end: .init(x: 384, y: 5000, opacity: 0)))
        project.keepFreeItemsOnCanvas(after: project)
        let kept = project.slides[0].gradients.first { $0.id == id }!
        #expect(kept.start.point == CGPoint(x: -200, y: 1400))
        #expect(kept.end.point == CGPoint(x: 384, y: 2048))

        var moved = gradient()
        moved.move(dx: 0, dy: 5000, in: CGRect(x: 0, y: 0, width: 768, height: 1024))
        #expect(moved.start.y == 2048 && moved.end.y == 1648)
    }

    @Test func startBelowTheSlideShowsOnlyTheRestOfTheFade() {
        var slide = Slide()
        slide.addGradient(FreeGradient(start: .init(x: 384, y: 1424, opacity: 100), end: .init(x: 384, y: 624, opacity: 0)))
        let image = render(slide)
        // The bottom edge is half way.
        #expect((120...135).contains(image.pixel(x: 384, y: 1023).r))
        #expect(image.pixel(x: 384, y: 600) == (255, 255, 255))
    }

    @Test func endsOnTheSameSpotStillDraw() {
        var slide = Slide()
        slide.addGradient(FreeGradient(start: .init(x: 384, y: 500, opacity: 100), end: .init(x: 384, y: 500, opacity: 0)))
        let image = render(slide)
        #expect(image.pixel(x: 384, y: 400) == (0, 0, 0))
        #expect(image.pixel(x: 384, y: 600) == (255, 255, 255))
    }
}

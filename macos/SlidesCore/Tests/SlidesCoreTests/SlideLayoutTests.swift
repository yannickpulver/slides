import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

struct SlideLayoutTests {
    @Test func cropPreviewFitsWholePhotoAndShrinksTheBox() {
        var slide = Slide()
        slide.place([Media(file: "p", kind: .image)], at: nil)
        let crop = Crop(zoom: 2)
        let preview = SlideLayout(slide: slide, format: .portrait4x3).cropPreview(slot: 0, mediaSize: CGSize(width: 300, height: 400), crop: crop)
        #expect(preview.photo == CGRect(x: 0, y: 0, width: 768, height: 1024))
        #expect(preview.box == CGRect(x: 192, y: 256, width: 384, height: 512))
        #expect(preview.factor == 0.5)
    }

    @Test func olderStyleHasNoCropPreview() throws {
        let style = try JSONDecoder().decode(SlideStyle.self, from: Data(#"{"fit":"fill"}"#.utf8))
        #expect(style.showCrop == false)
    }

    @Test func stackedSlotsShareHeightMinusGaps() {
        var slide = Slide()
        slide.choose(.three)
        slide.style.gap = 32
        let slots = SlideLayout(slide: slide, format: .portrait4x3).slots
        #expect(slots.count == 3)
        #expect(slots[0].height == 320)
        #expect(slots[1].minY == 352)
        #expect(slots[2].maxY == 1024)
    }

    @Test func gridSlotsRunRowByRow() {
        var slide = Slide()
        slide.choose(.two, columns: 3)
        slide.style.gap = 24
        let slots = SlideLayout(slide: slide, format: .portrait4x3).slots
        #expect(slots.count == 6)
        #expect(slots[0] == CGRect(x: 0, y: 0, width: 240, height: 500))
        #expect(slots[4] == CGRect(x: 264, y: 524, width: 240, height: 500))
    }

    @Test func borderShrinksVisibleArea() {
        var slide = Slide()
        slide.style.border = 40
        let area = SlideLayout(slide: slide, format: .portrait4x3).visibleArea(slot: 0)
        #expect(area == CGRect(x: 40, y: 40, width: 688, height: 944))
    }

    @Test func borderRunsOnceAroundStackedPhotos() {
        var slide = Slide()
        slide.choose(.two)
        slide.style.border = 40
        slide.style.gap = 20
        let slots = SlideLayout(slide: slide, format: .portrait4x3).slots
        #expect(slots[0] == CGRect(x: 40, y: 40, width: 688, height: 462))
        #expect(slots[1] == CGRect(x: 40, y: 522, width: 688, height: 462))
    }

    @Test func filmEdgeKeepsItsThicknessOnAPanorama() {
        let mask = CGSize(width: 3072, height: 4096)
        let single = FilmEdge.pieces(maskSize: mask, in: CGRect(x: 0, y: 0, width: 768, height: 1024), frameHeight: 1024)
        let panorama = FilmEdge.pieces(maskSize: mask, in: CGRect(x: 0, y: 0, width: 1536, height: 1024), frameHeight: 1024)
        #expect(single.count == 8)
        // Top-left corner and left edge are the same size; only the top edge gets longer.
        #expect(single[0].target == panorama[0].target)
        #expect(single[3].target.width == panorama[3].target.width)
        #expect(panorama[1].target.width == 1536 - 2 * single[0].target.width)
        #expect(panorama.last!.target.maxX == 1536)
    }

    @Test func rotationInFullFitsTheTurnedPhoto() {
        let area = CGRect(x: 0, y: 0, width: 768, height: 1024)
        let rect = SlideLayout.mediaRect(in: area, mediaSize: CGSize(width: 400, height: 400), fit: .full, crop: Crop(angle: 45))
        let bounds = SlideLayout.turnedBounds(rect, angle: 45)
        #expect(abs(bounds.width - 768) < 0.001)
        #expect(area.insetBy(dx: -0.001, dy: -0.001).contains(bounds))
    }

    @Test func clampedCropKeepsTheAngleWithinRange() {
        let area = CGRect(x: 0, y: 0, width: 768, height: 1024)
        let crop = SlideLayout.clampedCrop(Crop(x: 5, y: 0, zoom: 1, angle: 90), in: area, mediaSize: CGSize(width: 300, height: 400))
        #expect(crop.angle == Crop.maxAngle)
        // At zoom 1 the turned photo just covers the slot along its own axes, so a sideways
        // pan has room only across the shorter side's overhang.
        #expect(abs(crop.x) < 0.5)
    }

    @Test func cropWithoutAngleDecodesUpright() throws {
        let crop = try JSONDecoder().decode(Crop.self, from: Data(#"{"x":0.1,"y":0,"zoom":2}"#.utf8))
        #expect(crop == Crop(x: 0.1, y: 0, zoom: 2, angle: 0))
    }

    @Test func layoutChangeKeepsTheRotation() {
        var slide = Slide()
        slide.place([Media(file: "a", kind: .image, crop: Crop(x: 0.2, y: 0, zoom: 2, angle: 3.5))], at: nil)
        slide.choose(.two)
        #expect(slide.slots[0]?.crop == Crop(angle: 3.5))
    }

    @Test func panoramaCanvasCoversAllParts() {
        var slide = Slide()
        slide.choose(.single, span: 3)
        let layout = SlideLayout(slide: slide, format: .portrait4x3)
        #expect(layout.canvas.width == 2304)
        #expect(layout.part(2) == CGRect(x: 1536, y: 0, width: 768, height: 1024))
    }

    @Test func fillCoversAndFullFits() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let wide = CGSize(width: 200, height: 100)
        let fill = SlideLayout.mediaRect(in: area, mediaSize: wide, fit: .fill, crop: Crop())
        #expect(fill == CGRect(x: -50, y: 0, width: 200, height: 100))
        let full = SlideLayout.mediaRect(in: area, mediaSize: wide, fit: .full, crop: Crop())
        #expect(full == CGRect(x: 0, y: 25, width: 100, height: 50))
    }

    @Test func cropShiftsByShareOfArea() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let rect = SlideLayout.mediaRect(in: area, mediaSize: CGSize(width: 200, height: 100), fit: .fill, crop: Crop(x: 0.25))
        #expect(rect.minX == -25)
    }

    @Test func clampKeepsPhotoCovering() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 100)
        let size = CGSize(width: 200, height: 100)
        let crop = SlideLayout.clampedCrop(Crop(x: 9, y: -9, zoom: 9), in: area, mediaSize: size)
        #expect(crop.zoom == Crop.maxZoom)
        // At zoom 5 the photo is 1000 × 500: 450 overhang each side horizontally, 200 vertically.
        #expect(crop.x == 4.5)
        #expect(crop.y == -2)
        let rect = SlideLayout.mediaRect(in: area, mediaSize: size, fit: .fill, crop: crop)
        #expect(rect.contains(area))
    }

    @Test func storedCropBeyondOverhangStillCovers() {
        let area = CGRect(x: 0, y: 0, width: 100, height: 50)
        let rect = SlideLayout.mediaRect(in: area, mediaSize: CGSize(width: 150, height: 100), fit: .fill, crop: Crop(x: 0.4, y: -3))
        #expect(rect.contains(area))
        // Shifted up as far as it goes: the bottom edges line up.
        #expect(abs(rect.maxY - area.maxY) < 0.001)
    }

    @Test func filmEdgeCoversOnlyVisiblePhoto() {
        var slide = Slide()
        slide.place([Media(file: "a", kind: .image)], at: nil)
        slide.style.fit = .full
        slide.style.border = 40
        let layout = SlideLayout(slide: slide, format: .portrait4x3)
        let rect = layout.filmEdgeRect(mediaSizes: [0: CGSize(width: 2000, height: 1000)])
        #expect(rect.width == 688)
        #expect(rect.height == 344)
    }

    @Test func instantFrameSitsInsideTheBorderAndAroundThePhoto() {
        var slide = Slide()
        slide.place([Media(file: "a", kind: .image)], at: nil)
        slide.style.border = 40
        slide.style.choose(.instant)
        slide.style.filmEdgeWidth = 20
        slide.style.filmEdgeFoot = 100
        var layout = SlideLayout(slide: slide, format: .portrait4x3)
        #expect(layout.slots == [CGRect(x: 60, y: 60, width: 648, height: 824)])
        let size = CGSize(width: 2000, height: 1000)
        #expect(layout.filmEdgeRect(mediaSizes: [0: size]) == layout.content)

        // A whole landscape photo gets the frame right around it.
        slide.style.fit = .full
        layout = SlideLayout(slide: slide, format: .portrait4x3)
        let rect = layout.filmEdgeRect(mediaSizes: [0: size])
        #expect(rect.width == 688)
        #expect(abs(rect.height - (324 + 120)) < 0.001)
        #expect(layout.filmEdgeRect(mediaSizes: [:]).isEmpty)
    }

    @Test func thickFrameAlwaysLeavesRoomForThePhotos() {
        var slide = Slide()
        slide.style.border = SlideStyle.maxBorder
        for edge in FilmEdge.allCases {
            slide.style.choose(edge)
            slide.style.filmEdgeWidth = 999
            slide.style.filmEdgeFoot = 999
            for format in Format.allCases {
                let slot = SlideLayout(slide: slide, format: format).slots[0]
                #expect(slot.width > 40 && slot.height > 40)
            }
        }
    }

    @Test func pickingAnEdgeResetsItsSizes() {
        var style = SlideStyle()
        style.choose(.instant)
        style.filmEdgeWidth = 60
        style.filmEdgeFoot = 200
        style.choose(.roll)
        #expect(style.filmEdgeThickness == FilmEdge.roll.width)
        #expect(style.filmEdgeFootHeight == nil)
    }

    @Test func filmEdgeRunsOnceAroundStackedPhotos() {
        var slide = Slide()
        slide.choose(.two)
        slide.place([Media(file: "a", kind: .image), Media(file: "b", kind: .image)], at: nil)
        slide.style.border = 40
        slide.style.gap = 20
        let size = CGSize(width: 1000, height: 1000)
        let rect = SlideLayout(slide: slide, format: .portrait4x3).filmEdgeRect(mediaSizes: [0: size, 1: size])
        #expect(rect == CGRect(x: 40, y: 40, width: 688, height: 944))
    }
}

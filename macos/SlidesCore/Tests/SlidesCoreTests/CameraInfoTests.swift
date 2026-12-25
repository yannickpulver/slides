import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SlidesCore

struct CameraInfoTests {
    /// A JPEG with the given EXIF and TIFF properties.
    private func photo(exif: [CFString: Any] = [:], tiff: [CFString: Any] = [:]) -> URL {
        let url = Fixtures.tempFolder().appending(path: "photo.jpg")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties = [kCGImagePropertyExifDictionary: exif, kCGImagePropertyTIFFDictionary: tiff] as CFDictionary
        CGImageDestinationAddImage(destination, Fixtures.image(width: 10, height: 10, color: .white), properties)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func showsTheCamerasTime() {
        let info = CameraInfo(url: photo(exif: [kCGImagePropertyExifDateTimeOriginal: "2026:11:14 16:32:05"]))
        #expect(info.takenText(locale: Locale(identifier: "en_GB")) == "14 Nov 2026, 16:32")
    }

    /// 02:30 doesn't exist in Swiss time on this day, but a camera's clock can show it.
    @Test func keepsTimesSkippedByDaylightSaving() {
        let info = CameraInfo(url: photo(exif: [kCGImagePropertyExifDateTimeOriginal: "2026:03:29 02:30:00"]))
        #expect(info.takenText(locale: Locale(identifier: "en_GB")) == "29 Mar 2026, 2:30")
    }

    @Test func dateAloneIsNotEmpty() {
        let info = CameraInfo(url: photo(exif: [kCGImagePropertyExifDateTimeOriginal: "2026:11:14 16:32:05"]))
        #expect(info.camera == nil && info.lens == nil && info.exposure.isEmpty)
        #expect(!info.isEmpty)
    }

    /// The TIFF date is when the file was last changed, not when the photo was taken.
    @Test func ignoresUnsetAndEditDates() {
        #expect(CameraInfo(url: photo(exif: [kCGImagePropertyExifDateTimeOriginal: "0000:00:00 00:00:00"])).taken == nil)
        #expect(CameraInfo(url: photo(tiff: [kCGImagePropertyTIFFDateTime: "2026:11:14 16:32:05"])).isEmpty)
    }

    @Test func readsCameraLensAndExposure() {
        let info = CameraInfo(url: photo(
            exif: [
                kCGImagePropertyExifLensModel: "RF35mm F1.8", kCGImagePropertyExifFocalLength: 35.0, kCGImagePropertyExifFNumber: 3.5,
                kCGImagePropertyExifExposureTime: 1.0 / 2000, kCGImagePropertyExifISOSpeedRatings: [100],
            ],
            tiff: [kCGImagePropertyTIFFMake: "Canon", kCGImagePropertyTIFFModel: "Canon EOS R5"]
        ))
        #expect(info.camera == "Canon EOS R5")
        #expect(info.lens == "RF35mm F1.8")
        #expect(info.exposure.count == 4)
        #expect(info.exposure[0] == "35 mm")
        #expect(info.exposure[2...] == ["1/2000 s", "ISO 100"])
    }
}

import Foundation
import ImageIO

/// What a photo was taken with, and when; `nil` where the file doesn't say.
public struct CameraInfo: Sendable {
    public private(set) var camera: String?
    public private(set) var lens: String?
    /// Focal length, aperture, shutter and ISO, as far as known: "35 mm", "f/3.5", "1/2000 s", "ISO 100".
    public private(set) var exposure: [String] = []
    /// The camera's clock when the photo was taken, held as if it were UTC.
    public private(set) var taken: Date?

    public init(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        camera = Self.camera(make: Self.text(tiff?[kCGImagePropertyTIFFMake]), model: Self.text(tiff?[kCGImagePropertyTIFFModel]))
        lens = Self.text(exif?[kCGImagePropertyExifLensModel])
        let focal = (exif?[kCGImagePropertyExifFocalLength] as? Double).map { "\(Self.number($0)) mm" }
        let aperture = (exif?[kCGImagePropertyExifFNumber] as? Double).map { "f/\(Self.number($0))" }
        let shutter = (exif?[kCGImagePropertyExifExposureTime] as? Double).flatMap(Self.shutter)
        let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first.map { "ISO \($0)" }
        taken = Self.text(exif?[kCGImagePropertyExifDateTimeOriginal]).flatMap(Self.exifDate.date)
        exposure = [focal, aperture, shutter, iso].compactMap { $0 }
    }

    /// Nothing about the camera; the date may still be known.
    public var isEmpty: Bool { camera == nil && lens == nil && exposure.isEmpty }

    /// "14 Nov 2026, 16:32", in the Mac's date style and with the time the camera showed.
    public func takenText(locale: Locale = .autoupdatingCurrent) -> String? {
        guard let taken else { return nil }
        // Formatted together, macOS puts "at" in between.
        let date = taken.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: .gmt))
        let time = taken.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: .gmt))
        return "\(date), \(time)"
    }

    /// EXIF dates carry no time zone. Read and shown in UTC, they stay the camera's time on any Mac.
    private static let exifDate = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// 1/2000 s below a second, 2 s or 0.5 s otherwise, as cameras show it.
    private static func shutter(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        return seconds < 0.4 ? "1/\(Int((1 / seconds).rounded())) s" : "\(number(seconds)) s"
    }

    /// At most one decimal, none when whole: 35, 5.6.
    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "Canon" + "Canon EOS R5" reads "Canon EOS R5"; "FUJIFILM" + "X100VI" reads "FUJIFILM X100VI".
    private static func camera(make: String?, model: String?) -> String? {
        guard let model else { return make }
        guard let brand = make?.split(separator: " ").first else { return model }
        return model.lowercased().hasPrefix(brand.lowercased()) ? model : "\(brand) \(model)"
    }

    private static func text(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text?.isEmpty == false ? text : nil
    }
}

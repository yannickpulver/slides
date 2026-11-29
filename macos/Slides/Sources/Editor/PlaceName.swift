import AVFoundation
import CoreLocation
import ImageIO
import MapKit

/// The place a photo or video was taken, from its GPS position: the city, or the country when there's none.
@MainActor
enum PlaceName {
    static func of(_ url: URL) async -> String? {
        guard let location = await location(of: url),
              let request = MKReverseGeocodingRequest(location: location),
              let address = try? await request.mapItems.first?.addressRepresentations else { return nil }
        return address.cityName ?? address.regionName
    }

    static func location(of url: URL) async -> CLLocation? {
        if let location = imageLocation(url) { return location }
        return await videoLocation(url)
    }

    private static func imageLocation(_ url: URL) -> CLLocation? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        let south = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S"
        let west = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W"
        return validLocation(south ? -latitude : latitude, west ? -longitude : longitude)
    }

    /// Videos store the position as ISO 6709, like `+46.0207+007.7491+1608.000/`.
    private static func videoLocation(_ url: URL) async -> CLLocation? {
        guard let metadata = try? await AVURLAsset(url: url).load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierLocation).first,
              let value = try? await item.load(.stringValue),
              let match = value.firstMatch(of: #/([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)/#),
              let latitude = Double(match.1),
              let longitude = Double(match.2) else { return nil }
        return validLocation(latitude, longitude)
    }

    /// Some apps write 0,0 for "no position".
    private static func validLocation(_ latitude: Double, _ longitude: Double) -> CLLocation? {
        guard latitude != 0 || longitude != 0 else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude)
    }
}

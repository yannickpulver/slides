import Foundation

/// Marks an exported file with the project it comes from, as an extended attribute. The mark stays when the file
/// is renamed, moved or copied in Finder, so what gets posted can be traced back to its project.
public enum ExportOrigin {
    /// The attribute's value is the project's ID.
    public static let attribute = "com.yannickpulver.slides.project"

    static func mark(_ url: URL, project: UUID) {
        let id = Data(project.uuidString.utf8)
        // Some drives can't hold attributes; the export is fine without.
        _ = id.withUnsafeBytes { setxattr(url.path, attribute, $0.baseAddress, $0.count, 0, 0) }
    }

    static func project(of url: URL) -> UUID? {
        var buffer = [UInt8](repeating: 0, count: 64)
        let length = getxattr(url.path, attribute, &buffer, buffer.count, 0, 0)
        return length > 0 ? UUID(uuidString: String(decoding: buffer.prefix(length), as: UTF8.self)) : nil
    }
}

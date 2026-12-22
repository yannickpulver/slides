import Foundation
import SlidesCore

/// Gridline's backend: the planned grid as rows of its `images` table, with the images in its storage.
///
/// The Instagram sign-in is all it takes: for its token, the `instagram-auth` function hands out Supabase's
/// public key and links an anonymous Supabase sign-in to the account's grid, as in the Gridline apps.
struct Gridline: Sendable {
    /// A Supabase sign-in linked to the account's grid.
    struct Session: Codable, Sendable {
        let key: String
        var accessToken: String
        var refreshToken: String
        var expiresAt: Double
        var gridlineID = ""
    }

    enum Failure: Error { case status(Int) }

    static let url: URL = {
        #if DEBUG
            // `SLIDES_BACKEND=<url>` sends Gridline and Instagram requests to a test server.
            if let test = testBackend { return test }
        #endif
        return URL(string: "https://aoxsydhimisbhutqcxyc.supabase.co")!
    }()

    #if DEBUG
        static let testBackend = ProcessInfo.processInfo.environment["SLIDES_BACKEND"].flatMap(URL.init(string:))
    #endif

    private static let bucket = "images"

    /// Supabase's public key, sent along with every request.
    private let key: String

    /// A test library must not reach the real grid.
    static var isAvailable: Bool {
        #if DEBUG
            return !AppModel.isTestRun || testBackend != nil
        #else
            return true
        #endif
    }

    // MARK: - Sign-in

    /// A valid session: the saved one, refreshed when it's about to expire, or a new one.
    /// Fails with 404 for an account that never used Gridline.
    static func session(_ saved: Session?, instagramToken: String) async throws -> Session {
        if let saved {
            guard saved.expiresAt < Date().timeIntervalSince1970 + 60 else { return saved }
            do {
                var session = try await Gridline(key: saved.key).authenticate("token", query: [.init(name: "grant_type", value: "refresh_token")], body: ["refresh_token": saved.refreshToken])
                session.gridlineID = saved.gridlineID
                return session
            } catch Failure.status(400..<500) {}
        }
        let proof = try JSONEncoder().encode(["access_token": instagramToken])
        struct Key: Decodable { let key: String }
        let key = try await JSONDecoder().decode(Key.self, from: Gridline(key: "").send("POST", "functions/v1/instagram-auth/key", token: "", body: proof)).key
        let gridline = Gridline(key: key)
        var session = try await gridline.authenticate("signup", body: [:])
        struct Linked: Decodable { let gridline_id: String }
        let linked = try await gridline.send("POST", "functions/v1/instagram-auth/link", token: session.accessToken, body: proof)
        session.gridlineID = try JSONDecoder().decode(Linked.self, from: linked).gridline_id
        return session
    }

    private func authenticate(_ path: String, query: [URLQueryItem] = [], body: [String: String]) async throws -> Session {
        struct Response: Decodable { let access_token: String; let refresh_token: String; let expires_at: Double }
        let data = try await send("POST", "auth/v1/\(path)", query: query, token: key, body: JSONEncoder().encode(body))
        let response = try JSONDecoder().decode(Response.self, from: data)
        return Session(key: key, accessToken: response.access_token, refreshToken: response.refresh_token, expiresAt: response.expires_at)
    }

    // MARK: - Grid

    /// The planned grid of one account.
    struct Grid: Sendable {
        private let gridline: Gridline
        private let token: String
        let id: String

        init(_ session: Session) {
            gridline = Gridline(key: session.key)
            token = session.accessToken
            id = session.gridlineID
        }

        func rows() async throws -> [GridlineRow] {
            let data = try await gridline.send("GET", Self.table, query: [owner, .init(name: "select", value: "id,url,order")], token: token)
            return try JSONDecoder().decode([GridlineRow].self, from: data)
        }

        func insert(url: String?, order: Int64) async throws -> Int {
            struct New: Encodable { let url: String?; let order: Int64; let user_id: String }
            let data = try await gridline.send("POST", Self.table, token: token, body: JSONEncoder().encode(New(url: url, order: order, user_id: id)), headers: ["Prefer": "return=representation"])
            guard let row = try JSONDecoder().decode([GridlineRow].self, from: data).first else { throw URLError(.cannotParseResponse) }
            return row.id
        }

        /// Only sends what changed here, so it doesn't undo a change from another device.
        func update(_ row: Int, order: Int64?, url: String?) async throws {
            struct Change: Encodable { let order: Int64?; let url: String? }
            _ = try await gridline.send("PATCH", Self.table, query: [owner, .init(name: "id", value: "eq.\(row)")], token: token, body: JSONEncoder().encode(Change(order: order, url: url)))
        }

        func delete(_ row: Int) async throws {
            _ = try await gridline.send("DELETE", Self.table, query: [owner, .init(name: "id", value: "eq.\(row)")], token: token)
        }

        /// Stores an image under a new name, so Gridline doesn't show a cached older one. Returns its public URL.
        func upload(_ jpeg: Data) async throws -> String {
            let path = "\(id)/\(UUID().uuidString.lowercased()).jpg"
            _ = try await gridline.send("POST", "storage/v1/object/\(Gridline.bucket)/\(path)", token: token, body: jpeg, contentType: "image/jpeg")
            return Self.publicURL.appending(path: path).absoluteString
        }

        /// Deletes an image that Slides uploaded.
        func deleteImage(_ url: String) async throws {
            let prefix = Self.publicURL.appending(path: id).absoluteString + "/"
            guard url.hasPrefix(prefix) else { return }
            _ = try await gridline.send("DELETE", "storage/v1/object/\(Gridline.bucket)/\(id)/\(url.dropFirst(prefix.count))", token: token)
        }

        // MARK: Pinned posts

        /// A pinned post as Gridline saves it.
        private struct Pinned: Codable { let shortcode: String; let mediaId: String }

        /// Nil when no device saved any yet.
        func pinnedPosts() async throws -> [Instagram.PinnedPost]? {
            struct Row: Decodable { let posts: [Pinned] }
            let data = try await gridline.send("GET", Self.pinnedTable, query: [owner, .init(name: "select", value: "posts")], token: token)
            return try JSONDecoder().decode([Row].self, from: data).first?.posts.map { .init(shortcode: $0.shortcode, mediaID: $0.mediaId) }
        }

        func save(pinned: [Instagram.PinnedPost]) async throws {
            struct Row: Encodable { let user_id: String; let posts: [Pinned] }
            let row = Row(user_id: id, posts: pinned.map { .init(shortcode: $0.shortcode, mediaId: $0.mediaID) })
            _ = try await gridline.send("POST", Self.pinnedTable, token: token, body: JSONEncoder().encode(row), headers: ["Prefer": "resolution=merge-duplicates"])
        }

        private static let table = "rest/v1/images"
        private static let pinnedTable = "rest/v1/pinned_posts"
        private static let publicURL = Gridline.url.appending(path: "storage/v1/object/public/\(Gridline.bucket)")
        private var owner: URLQueryItem { .init(name: "user_id", value: "eq.\(id)") }
    }

    private func send(
        _ method: String, _ path: String, query: [URLQueryItem] = [], token: String,
        body: Data? = nil, contentType: String = "application/json", headers: [String: String] = [:]
    ) async throws -> Data {
        var url = Self.url.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpBody = body
        if !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        return data
    }
}

import Foundation
import SlidesCore

/// Gridline's backend: the planned grid as rows of its `images` table, with the images in its storage.
///
/// Like the Gridline apps, Slides signs in to Supabase anonymously and shows its Instagram token to the
/// `instagram-auth` function, which links that sign-in to the account's grid.
struct Gridline: Sendable {
    /// An anonymous sign-in, linked to a grid once `gridlineID` is set.
    struct Session: Codable, Sendable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Double
        var gridlineID: String?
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

    /// Supabase's public key.
    private let key: String

    /// Nil in builds without `GRIDLINE_KEY`, which then keep the grid on this Mac.
    init?() {
        #if DEBUG
            if Self.testBackend != nil {
                key = "test"
                return
            }
            // A test library must not reach the real grid.
            if AppModel.isTestRun { return nil }
        #endif
        guard let key = Bundle.main.object(forInfoDictionaryKey: "GridlineKey") as? String, !key.isEmpty else { return nil }
        self.key = key
    }

    // MARK: - Sign-in

    /// A valid session: the saved one, refreshed when it's about to expire, or a new one.
    func session(_ saved: Session?) async throws -> Session {
        guard let saved else { return try await authenticate("signup", body: [:]) }
        guard saved.expiresAt < Date().timeIntervalSince1970 + 60 else { return saved }
        do {
            var session = try await authenticate("token", query: [.init(name: "grant_type", value: "refresh_token")], body: ["refresh_token": saved.refreshToken])
            session.gridlineID = saved.gridlineID
            return session
        } catch Failure.status(400..<500) {
            return try await authenticate("signup", body: [:])
        }
    }

    /// Links the session to the Instagram account's grid and returns the grid's ID. Fails with 404 for an
    /// account that never used Gridline.
    func link(_ session: Session, instagramToken: String) async throws -> String {
        struct Linked: Decodable { let gridline_id: String }
        let data = try await send("POST", "functions/v1/instagram-auth/link", token: session.accessToken, body: JSONEncoder().encode(["access_token": instagramToken]))
        return try JSONDecoder().decode(Linked.self, from: data).gridline_id
    }

    private func authenticate(_ path: String, query: [URLQueryItem] = [], body: [String: String]) async throws -> Session {
        struct Response: Decodable { let access_token: String; let refresh_token: String; let expires_at: Double }
        let data = try await send("POST", "auth/v1/\(path)", query: query, token: key, body: JSONEncoder().encode(body))
        let response = try JSONDecoder().decode(Response.self, from: data)
        return Session(accessToken: response.access_token, refreshToken: response.refresh_token, expiresAt: response.expires_at)
    }

    // MARK: - Grid

    /// The planned grid of one account.
    struct Grid: Sendable {
        let gridline: Gridline
        let token: String
        let id: String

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

        private static let table = "rest/v1/images"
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
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        return data
    }
}

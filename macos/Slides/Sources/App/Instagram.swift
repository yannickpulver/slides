import AppKit
import Foundation
import Observation

/// Instagram sign-in and the latest posts, for the grid preview.
///
/// Signs in through Gridline's Meta app and its `instagram-auth` function: the browser opens
/// Instagram's login, the function swaps the code for a long-lived token and keeps it under a
/// random state, and Slides polls for it. The app secret only lives in that function.
@MainActor
@Observable
final class Instagram {
    struct Account: Codable, Equatable {
        let username: String
        let pictureURL: URL?
    }

    struct Post: Codable, Identifiable, Equatable {
        let id: String
        let imageURL: URL
        let permalink: URL?
        var pinned = false
    }

    /// A post pinned on the profile. The API doesn't say which are pinned, so the user pastes their links.
    struct PinnedPost: Codable, Equatable {
        let shortcode: String
        let mediaID: String
    }

    /// Instagram pins up to 3 posts.
    static let maxPinned = 3

    enum Status { case signedOut, signingIn, signedIn }

    private(set) var status: Status
    private(set) var account: Account?
    private(set) var posts: [Post] = []
    private(set) var pinned: [PinnedPost]
    private(set) var loading = false
    var error: String?

    @ObservationIgnored private var signIn: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        status = defaults.string(forKey: Keys.token) == nil ? .signedOut : .signedIn
        pinned = defaults.data(forKey: Keys.pinned).flatMap { try? JSONDecoder().decode([PinnedPost].self, from: $0) } ?? []
        if let data = defaults.data(forKey: Keys.feed), let feed = try? JSONDecoder().decode(Feed.self, from: data) {
            account = feed.account
            posts = feed.posts
        }
    }

    /// Opens Instagram's login in the browser and waits until the token is there.
    func startSignIn() {
        signIn?.cancel()
        error = nil
        status = .signingIn
        let state = UUID().uuidString.lowercased()
        NSWorkspace.shared.open(Self.loginURL(state: state))
        signIn = Task {
            // The function keeps a login for 10 minutes.
            let deadline = ContinuousClock.now + .seconds(600)
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let token = try? await Self.fetchToken(state: state) {
                    defaults.set(token, forKey: Keys.token)
                    defaults.set(Date(), forKey: Keys.refreshedAt)
                    status = .signedIn
                    NSApp.activate()
                    await refresh()
                    return
                }
            }
            status = .signedOut
            error = "Sign-in timed out. Please try again."
        }
    }

    func cancelSignIn() {
        signIn?.cancel()
        signIn = nil
        status = .signedOut
    }

    func signOut() {
        cancelSignIn()
        for key in [Keys.token, Keys.refreshedAt, Keys.feed, Keys.pinned] { defaults.removeObject(forKey: key) }
        account = nil
        posts = []
        pinned = []
        error = nil
    }

    /// Loads the account and the latest posts; keeps the last ones when Instagram fails.
    func refresh() async {
        guard let stored = defaults.string(forKey: Keys.token), !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let token = try await refreshedToken(stored)
            async let account = Self.fetchAccount(token: token)
            async let posts = Self.fetchPosts(token: token, pinned: pinned)
            let feed = try await Feed(account: account, posts: posts)
            self.account = feed.account
            self.posts = feed.posts
            defaults.set(try? JSONEncoder().encode(feed), forKey: Keys.feed)
            error = nil
        } catch GraphError.loginExpired {
            signOut()
            error = "The Instagram sign-in expired. Please sign in again."
        } catch {
            self.error = "Couldn't load your Instagram posts."
        }
    }

    /// Finds the posts behind these links among the account's posts, keeps them as pinned and reloads.
    /// Returns how many links matched no post.
    @discardableResult
    func setPinned(links: [String]) async -> Int {
        var shortcodes: [String] = []
        for code in links.compactMap(Self.shortcode(of:)) where !shortcodes.contains(code) && shortcodes.count < Self.maxPinned {
            shortcodes.append(code)
        }
        var found: [PinnedPost] = []
        if !shortcodes.isEmpty, let token = defaults.string(forKey: Keys.token) {
            loading = true
            let ids = (try? await Self.findPosts(shortcodes, token: token)) ?? [:]
            loading = false
            found = shortcodes.compactMap { code in ids[code].map { PinnedPost(shortcode: code, mediaID: $0) } }
        }
        pinned = found
        defaults.set(try? JSONEncoder().encode(found), forKey: Keys.pinned)
        await refresh()
        let missing = links.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count - found.count
        if missing > 0 { error = "Couldn't find \(missing) of the pinned posts on your account." }
        return missing
    }

    /// `https://www.instagram.com/p/ABC123/?igsh=…` or just `ABC123` → `ABC123`.
    nonisolated static func shortcode(of link: String) -> String? {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        if let match = trimmed.firstMatch(of: /\/(?:p|reels?|tv)\/([\w-]+)/) { return String(match.1) }
        return trimmed.wholeMatch(of: /[\w-]+/).map { String($0.0) }
    }

    // MARK: - Requests

    private static let appID = "1797906374484097"
    private static let authURL = URL(string: "https://aoxsydhimisbhutqcxyc.supabase.co/functions/v1/instagram-auth")!
    private static let graphURL = URL(string: "https://graph.instagram.com")!
    /// As many as Instagram shows in the first rows of the profile, next to the cover.
    private static let postCount = 17

    private static func loginURL(state: String) -> URL {
        var components = URLComponents(string: "https://www.instagram.com/oauth/authorize")!
        components.queryItems = [
            .init(name: "client_id", value: appID),
            .init(name: "redirect_uri", value: authURL.appending(path: "callback").absoluteString),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "instagram_business_basic"),
            .init(name: "enable_fb_login", value: "false"),
            .init(name: "state", value: state),
        ]
        return components.url!
    }

    /// The token once the login finished in the browser; throws while it is pending.
    /// Without `gridline_id` the function only hands out the token and links no Gridline account.
    private static func fetchToken(state: String) async throws -> String {
        let url = authURL.appending(path: "token").appending(queryItems: [.init(name: "state", value: state)])
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
        struct Login: Decodable { let access_token: String }
        return try JSONDecoder().decode(Login.self, from: data).access_token
    }

    /// Long-lived tokens last 60 days; refreshing once a day keeps them alive while Slides is used.
    private func refreshedToken(_ token: String) async throws -> String {
        let refreshedAt = defaults.object(forKey: Keys.refreshedAt) as? Date ?? .distantPast
        guard Date().timeIntervalSince(refreshedAt) > 24 * 60 * 60 else { return token }
        struct Refreshed: Decodable { let access_token: String }
        guard let refreshed = try? await Self.graph(Refreshed.self, path: "refresh_access_token", token: token, [
            .init(name: "grant_type", value: "ig_refresh_token"),
        ]) else { return token }
        defaults.set(refreshed.access_token, forKey: Keys.token)
        defaults.set(Date(), forKey: Keys.refreshedAt)
        return refreshed.access_token
    }

    private static func fetchAccount(token: String) async throws -> Account {
        struct Me: Decodable { let username: String; let profile_picture_url: URL? }
        let me = try await graph(Me.self, path: "me", token: token, [.init(name: "fields", value: "username,profile_picture_url")])
        return Account(username: me.username, pictureURL: me.profile_picture_url)
    }

    private struct Media: Decodable {
        let id: String
        let media_type: String?
        let media_url: URL?
        let thumbnail_url: URL?
        let permalink: URL?
        let shortcode: String?

        var post: Post? {
            // A video's media_url is the video itself; the grid shows its cover.
            let image = media_type == "VIDEO" ? thumbnail_url : media_url
            return image.map { Post(id: id, imageURL: $0, permalink: permalink) }
        }
    }

    private struct Page: Decodable {
        struct Paging: Decodable { let next: URL? }
        let data: [Media]
        let paging: Paging?
    }

    private static let mediaFields = "id,media_type,media_url,thumbnail_url,permalink"

    /// Pinned posts first, like on the profile, then the latest ones.
    private static func fetchPosts(token: String, pinned: [PinnedPost]) async throws -> [Post] {
        let page = try await graph(Page.self, path: "me/media", token: token, [
            .init(name: "fields", value: mediaFields),
            .init(name: "limit", value: String(postCount)),
        ])
        var pinnedPosts: [Post] = []
        for post in pinned {
            // A pinned post that was deleted on Instagram just drops out.
            guard let media = try? await graph(Media.self, path: post.mediaID, token: token, [.init(name: "fields", value: mediaFields)]),
                  var item = media.post else { continue }
            item.pinned = true
            pinnedPosts.append(item)
        }
        let latest = page.data.compactMap(\.post).filter { post in !pinnedPosts.contains { $0.id == post.id } }
        return pinnedPosts + latest
    }

    /// Media IDs by shortcode. The API can't look a post up by its link, so this pages through the posts.
    private static func findPosts(_ shortcodes: [String], token: String) async throws -> [String: String] {
        var found: [String: String] = [:]
        var page = try await graph(Page.self, path: "me/media", token: token, [
            .init(name: "fields", value: "id,shortcode"),
            .init(name: "limit", value: "100"),
        ])
        while true {
            for media in page.data {
                if let code = media.shortcode, shortcodes.contains(code) { found[code] = media.id }
            }
            guard let next = page.paging?.next, found.count < shortcodes.count else { return found }
            // The next page's URL already carries the fields and the token.
            page = try await get(Page.self, from: next)
        }
    }

    private enum GraphError: Error { case loginExpired, failed }

    private struct Failure: Decodable {
        struct Detail: Decodable { let code: Int }
        let error: Detail
    }

    private static func graph<T: Decodable>(_ type: T.Type, path: String, token: String, _ query: [URLQueryItem]) async throws -> T {
        try await get(T.self, from: graphURL.appending(path: path).appending(queryItems: query + [.init(name: "access_token", value: token)]))
    }

    private static func get<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            // 190: the token is invalid or expired.
            if (try? JSONDecoder().decode(Failure.self, from: data))?.error.code == 190 { throw GraphError.loginExpired }
            throw GraphError.failed
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Storage

    /// The last loaded account and posts, so the grid shows right away on the next launch.
    private struct Feed: Codable {
        let account: Account
        let posts: [Post]
    }

    private enum Keys {
        static let token = "instagramToken"
        static let refreshedAt = "instagramTokenRefreshedAt"
        static let feed = "instagramFeed"
        static let pinned = "instagramPinned"
    }
}

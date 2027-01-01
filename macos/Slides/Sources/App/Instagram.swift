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
        /// Nil when saved by a version that didn't keep it.
        var id: String?
        let username: String
        let pictureURL: URL?

        /// The username can change, the ID can't.
        func isSame(as other: Account) -> Bool {
            if let id, let otherID = other.id { return id == otherID }
            return username.caseInsensitiveCompare(other.username) == .orderedSame
        }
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

        var link: String { "https://www.instagram.com/p/\(shortcode)/" }
    }

    /// Instagram pins up to 3 posts.
    static let maxPinned = 3

    enum Status { case signedOut, signingIn, signedIn }

    private(set) var status: Status
    /// The account this profile belongs to. Stays when signed out.
    private(set) var account: Account?
    /// The account's picture, cut to a circle. Kept as an image, because menus can't load one.
    private(set) var picture: NSImage?
    private(set) var posts: [Post] = []
    private(set) var pinned: [PinnedPost]
    /// Whether the pinned posts changed here and aren't in Gridline yet.
    var pinnedPending: Bool {
        get { defaults.bool(forKey: Keys.pinnedPending) }
        set { defaults.set(newValue, forKey: Keys.pinnedPending) }
    }
    private(set) var loading = false
    var error: String?
    /// Why this account can't sign in here, nil when it can.
    @ObservationIgnored var refusal: (Account) -> String? = { _ in nil }
    /// Whether to ask for the login even when the browser is signed in to Instagram, to get to another account.
    @ObservationIgnored var asksForLogin: () -> Bool = { false }
    @ObservationIgnored var onSignIn: () -> Void = {}
    @ObservationIgnored var onSignOut: () -> Void = {}
    @ObservationIgnored var onPinned: () -> Void = {}
    /// Gets the times the latest posts went live and when they were loaded.
    @ObservationIgnored var onPosts: ([Date], Date) -> Void = { _, _ in }

    /// The sign-in's access token, which also proves to Gridline whose grid this is.
    var token: String? { defaults.string(forKey: Keys.token) }

    @ObservationIgnored private var signIn: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        status = defaults.string(forKey: Keys.token) == nil ? .signedOut : .signedIn
        pinned = defaults.data(forKey: Keys.pinned).flatMap { try? JSONDecoder().decode([PinnedPost].self, from: $0) } ?? []
        if let data = defaults.data(forKey: Keys.feed), let feed = try? JSONDecoder().decode(Feed.self, from: data) {
            account = feed.account
            posts = feed.posts
        }
        picture = defaults.data(forKey: Keys.picture).flatMap(Self.image)
    }

    /// Opens Instagram's login in the browser and waits until the token is there.
    func startSignIn() {
        signIn?.cancel()
        error = nil
        status = .signingIn
        let state = UUID().uuidString.lowercased()
        Self.openLogin(Self.loginURL(state: state, asksForLogin: asksForLogin()))
        signIn = Task {
            // The function keeps a login for 10 minutes.
            let deadline = ContinuousClock.now + .seconds(600)
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let token = try? await Self.fetchToken(state: state) {
                    let account = try? await Self.fetchAccount(token: token)
                    guard !Task.isCancelled else { return }
                    Self.returnFromLogin()
                    guard let account else { return failSignIn("Couldn't load your Instagram account. Please try again.") }
                    if let refusal = refusal(account) { return failSignIn(refusal) }
                    defaults.set(token, forKey: Keys.token)
                    defaults.set(Date(), forKey: Keys.refreshedAt)
                    save(Feed(account: account, posts: []))
                    status = .signedIn
                    onSignIn()
                    await refresh()
                    return
                }
            }
            failSignIn("Sign-in timed out. Please try again.")
        }
    }

    private func failSignIn(_ message: String) {
        status = .signedOut
        error = message
    }

    func cancelSignIn() {
        signIn?.cancel()
        signIn = nil
        status = .signedOut
    }

    /// Forgets the sign-in. The account stays, so its projects still show whose they are, and the pinned posts
    /// for the next sign-in.
    func signOut() {
        cancelSignIn()
        for key in [Keys.token, Keys.refreshedAt] { defaults.removeObject(forKey: key) }
        if let account { save(Feed(account: account, posts: [])) }
        error = nil
        onSignOut()
    }

    /// Signs out and forgets the account too.
    func erase() {
        signOut()
        for key in [Keys.feed, Keys.picture, Keys.pinned, Keys.pinnedPending] { defaults.removeObject(forKey: key) }
        account = nil
        picture = nil
        pinned = []
    }

    /// Loads the account and the latest posts; keeps the last ones when Instagram fails.
    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var shown: [PinnedPost]
        repeat {
            shown = pinned
            await load()
            // Changed while loading, by the user or another device
        } while shown != pinned && token != nil
    }

    private func load() async {
        guard let stored = token else { return }
        let now = Date()
        do {
            let token = try await refreshedToken(stored)
            async let account = Self.fetchAccount(token: token)
            async let posts = Self.fetchPosts(token: token, pinned: pinned)
            let feed = try await Feed(account: account, posts: posts.shown)
            let times = try await posts.times
            // Signed out meanwhile
            guard self.token != nil else { return }
            save(feed)
            error = nil
            onPosts(times, now)
            await loadPicture()
        } catch GraphError.loginExpired {
            guard self.token != nil else { return }
            signOut()
            error = "The Instagram sign-in expired. Please sign in again."
        } catch {
            self.error = "Couldn't load your Instagram posts."
        }
    }

    /// Finds the posts behind these links among the account's posts, keeps them as pinned and reloads.
    /// Returns how many links matched no post, or nil when they couldn't be looked up and nothing changed.
    @discardableResult
    func setPinned(links: [String]) async -> Int? {
        var shortcodes: [String] = []
        for code in links.compactMap(Self.shortcode(of:)) where !shortcodes.contains(code) && shortcodes.count < Self.maxPinned {
            shortcodes.append(code)
        }
        var found: [PinnedPost] = []
        if !shortcodes.isEmpty, let token = defaults.string(forKey: Keys.token) {
            loading = true
            let ids = try? await Self.findPosts(shortcodes, token: token)
            loading = false
            guard let ids else {
                // Saving none would unpin them on every device.
                error = "Couldn't look up the pinned posts. Please try again."
                return nil
            }
            found = shortcodes.compactMap { code in ids[code].map { PinnedPost(shortcode: code, mediaID: $0) } }
        }
        save(pinned: found)
        pinnedPending = true
        onPinned()
        await refresh()
        let missing = links.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count - found.count
        if missing > 0 { error = "Couldn't find \(missing) of the pinned posts on your account." }
        return missing
    }

    /// Takes over the pinned posts set on another device.
    func takePinned(_ posts: [PinnedPost]) {
        guard posts != pinned else { return }
        save(pinned: posts)
        Task { await refresh() }
    }

    private func save(pinned posts: [PinnedPost]) {
        pinned = posts
        defaults.set(try? JSONEncoder().encode(posts), forKey: Keys.pinned)
    }

    /// `https://www.instagram.com/p/ABC123/?igsh=…` or just `ABC123` → `ABC123`.
    nonisolated static func shortcode(of link: String) -> String? {
        let trimmed = link.trimmingCharacters(in: .whitespaces)
        if let match = trimmed.firstMatch(of: /\/(?:p|reels?|tv)\/([\w-]+)/) { return String(match.1) }
        return trimmed.wholeMatch(of: /[\w-]+/).map { String($0.0) }
    }

    private func save(_ feed: Feed) {
        account = feed.account
        posts = feed.posts
        defaults.set(try? JSONEncoder().encode(feed), forKey: Keys.feed)
    }

    /// Instagram's picture links expire, so a small copy is kept.
    private func loadPicture() async {
        guard let url = account?.pictureURL, let (data, _) = try? await URLSession.shared.data(from: url),
              let round = Self.roundPicture(data), token != nil else { return }
        picture = Self.image(round)
        defaults.set(round, forKey: Keys.picture)
    }

    /// Side of the picture in points; it's kept at 2x.
    private static let pictureSize = 20.0

    private static func image(_ png: Data) -> NSImage? {
        let image = NSImage(data: png)
        image?.size = NSSize(width: pictureSize, height: pictureSize)
        return image
    }

    private static func roundPicture(_ data: Data) -> Data? {
        let pixels = Int(pictureSize * 2)
        guard let source = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                  data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.addEllipse(in: bounds)
        context.clip()
        context.interpolationQuality = .high
        context.draw(source, in: bounds)
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    // MARK: - Requests

    private static let appID = "1797906374484097"
    private static let authURL = Gridline.url.appending(path: "functions/v1/instagram-auth")
    private static let graphURL: URL = {
        #if DEBUG
            if let test = Gridline.testBackend { return test.appending(path: "graph") }
        #endif
        return URL(string: "https://graph.instagram.com")!
    }()
    /// As many as Instagram shows in the first rows of the profile, next to the cover.
    private static let postCount = 17
    /// More than the grid shows, to find scheduled posts that went live while Slides wasn't running.
    private static let loadedPosts = 50

    private static func openLogin(_ url: URL) {
        #if DEBUG
            // A test server hands out its token without a login.
            if Gridline.testBackend != nil { return }
        #endif
        NSWorkspace.shared.open(url)
    }

    private static func returnFromLogin() {
        #if DEBUG
            if Gridline.testBackend != nil { return }
        #endif
        NSApp.activate()
    }

    private static func loginURL(state: String, asksForLogin: Bool) -> URL {
        var components = URLComponents(string: "https://www.instagram.com/oauth/authorize")!
        components.queryItems = [
            .init(name: "client_id", value: appID),
            .init(name: "redirect_uri", value: authURL.appending(path: "callback").absoluteString),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "instagram_business_basic"),
            .init(name: "enable_fb_login", value: "false"),
            .init(name: "force_reauth", value: String(asksForLogin)),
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
        struct Me: Decodable { let id: String?; let username: String; let profile_picture_url: URL? }
        let me = try await graph(Me.self, path: "me", token: token, [.init(name: "fields", value: "username,profile_picture_url")])
        return Account(id: me.id, username: me.username, pictureURL: me.profile_picture_url)
    }

    private struct Media: Decodable {
        let id: String
        let media_type: String?
        let media_url: URL?
        let thumbnail_url: URL?
        let permalink: URL?
        let shortcode: String?
        /// When it went live, like `2026-09-26T22:36:43+0000`.
        let timestamp: String?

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

    private static let mediaFields = "id,media_type,media_url,thumbnail_url,permalink,timestamp"

    /// The posts for the grid, pinned ones first, like on the profile, and the times the latest posts went live.
    private static func fetchPosts(token: String, pinned: [PinnedPost]) async throws -> (shown: [Post], times: [Date]) {
        let page = try await graph(Page.self, path: "me/media", token: token, [
            .init(name: "fields", value: mediaFields),
            .init(name: "limit", value: String(loadedPosts)),
        ])
        var pinnedPosts: [Post] = []
        for post in pinned {
            // A pinned post that was deleted on Instagram just drops out.
            guard let media = try? await graph(Media.self, path: post.mediaID, token: token, [.init(name: "fields", value: mediaFields)]),
                  var item = media.post else { continue }
            item.pinned = true
            pinnedPosts.append(item)
        }
        let latest = page.data.prefix(postCount).compactMap(\.post).filter { post in !pinnedPosts.contains { $0.id == post.id } }
        let times = page.data.compactMap { $0.timestamp.flatMap { try? Date($0, strategy: .iso8601) } }
        return (pinnedPosts + latest, times)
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
        static let picture = "instagramPicture"
        static let pinned = "instagramPinned"
        static let pinnedPending = "instagramPinnedPending"
    }
}

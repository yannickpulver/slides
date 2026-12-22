import AppKit
import Foundation
import Observation
import SlidesCore

/// The planned grid on this Mac, kept in sync with Gridline. Every change shows right away and is saved,
/// then a sync sends it; what can't be sent stays pending for the next sync.
@MainActor
@Observable
final class GridPlan {
    private(set) var grid: PlannedGrid
    /// Whether the planned tiles are shared with Gridline.
    private(set) var linked: Bool
    private(set) var error: String?

    /// The projects' cover fingerprints and their rendered covers.
    @ObservationIgnored var covers: () -> [UUID: String] = { [:] }
    @ObservationIgnored var renderCover: (UUID) async -> Data? = { _ in nil }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let instagram: Instagram
    @ObservationIgnored private let gridline = Gridline()
    @ObservationIgnored private var session: Gridline.Session? {
        didSet {
            defaults.set(session.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.session)
            linked = session?.gridlineID != nil
        }
    }
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    /// The Instagram token of an account without Gridline, so it's only asked about once per launch.
    @ObservationIgnored private var unknownToken: String?

    /// `projects` are the ones that still exist, to take over a grid saved before it synced.
    init(defaults: UserDefaults, instagram: Instagram, projects: Set<UUID>) {
        self.defaults = defaults
        self.instagram = instagram
        let session = defaults.data(forKey: Keys.session).flatMap { try? JSONDecoder().decode(Gridline.Session.self, from: $0) }
        self.session = session
        linked = session?.gridlineID != nil
        grid = defaults.data(forKey: Keys.grid).flatMap { try? JSONDecoder().decode(PlannedGrid.self, from: $0) }
            ?? Self.oldGrid(defaults, projects: projects)
    }

    func change(_ edit: (inout PlannedGrid) -> Void) {
        apply(edit)
        sync()
    }

    /// Starts a sync, or another one after the running one.
    func sync() {
        guard running == nil else {
            syncAgain = true
            return
        }
        running = Task {
            repeat {
                syncAgain = false
                // Dragging a tile across the grid changes it many times in a row.
                try? await Task.sleep(for: .milliseconds(500))
                await syncOnce()
            } while syncAgain
            running = nil
        }
    }

    /// Forgets the link to the grid; the tiles stay for the next sign-in.
    func unlink() {
        session = nil
        error = nil
    }

    private func syncOnce() async {
        guard let gridline, let token = instagram.token, token != unknownToken else { return }
        do {
            var session = try await gridline.session(session)
            if session.gridlineID == nil {
                do {
                    session.gridlineID = try await gridline.link(session, instagramToken: token)
                } catch Gridline.Failure.status(404) {
                    unknownToken = token
                }
            }
            // Signed out or in again meanwhile: this session belongs to the account before.
            guard instagram.token == token else { return }
            self.session = session
            guard let id = session.gridlineID else { return }
            let remote = Gridline.Grid(gridline: gridline, token: session.accessToken, id: id)

            let rows = try await remote.rows()
            apply {
                $0.link(to: id, rows: rows)
                $0.merge(rows)
                $0.update(covers: covers())
            }
            var failure: Error?
            for tile in grid.tiles where tile.pending {
                // One tile that can't be sent doesn't hold back the others.
                do { try await send(tile, to: remote) } catch { failure = error }
            }
            if let failure { throw failure }
            error = nil
        } catch {
            self.error = "Couldn't reach Gridline. Your changes sync later."
        }
    }

    private func send(_ tile: PlannedTile, to remote: Gridline.Grid) async throws {
        if tile.deleted {
            if let row = tile.row { try await remote.delete(row) }
            apply { $0.forget(tile.id) }
            return
        }
        var url = tile.url
        var cover = tile.cover
        if tile.outdated, let project = tile.project, let fingerprint = covers()[project] {
            guard let jpeg = await renderCover(project) else { return }
            url = try await remote.upload(jpeg)
            cover = fingerprint
        }
        let row: Int
        if let known = tile.row {
            try await remote.update(known, order: tile.moved ? tile.order : nil, url: url == tile.url ? nil : url)
            row = known
        } else {
            row = try await remote.insert(url: url, order: tile.order)
        }
        apply { $0.sent(tile, row: row, url: url, cover: cover) }
        // The cover before is only in the way in Gridline's image library. Images added there stay.
        if let old = tile.url, tile.cover != nil, old != url, !grid.tiles.contains(where: { $0.url == old }) {
            try? await remote.deleteImage(old)
        }
    }

    private func apply(_ edit: (inout PlannedGrid) -> Void) {
        var changed = grid
        edit(&changed)
        guard changed != grid else { return }
        grid = changed
        defaults.set(try? JSONEncoder().encode(changed), forKey: Keys.grid)
    }

    /// The grid as saved before it synced with Gridline: projects, placeholders and their order in separate lists.
    private static func oldGrid(_ defaults: UserDefaults, projects: Set<UUID>) -> PlannedGrid {
        func ids(_ key: String) -> [UUID] { defaults.stringArray(forKey: key)?.compactMap(UUID.init(uuidString:)) ?? [] }
        let present = ids("gridPlaceholders").map { "placeholder:\($0.uuidString)" } + ids("gridProjects").map { "project:\($0.uuidString)" }
        let saved = (defaults.string(forKey: "gridOrder") ?? "").split(separator: ",").map(String.init).filter(present.contains)
        var grid = PlannedGrid()
        for key in (present.filter { !saved.contains($0) } + saved).reversed() {
            guard let project = GridPreview.projectID(key) else {
                grid.addPlaceholder()
                continue
            }
            if projects.contains(project) { grid.place(project: project) }
        }
        return grid
    }

    private enum Keys {
        static let grid = "plannedGrid"
        static let session = "gridlineSession"
    }
}

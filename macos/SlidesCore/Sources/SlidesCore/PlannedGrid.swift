import CryptoKit
import Foundation

/// One tile planned for the Instagram grid: a project, an image added in Gridline, or an empty placeholder.
public struct PlannedTile: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    /// The highest order comes first in the grid.
    public internal(set) var order: Int64
    /// The tile's row in Gridline, nil until it is sent.
    public internal(set) var row: Int?
    /// The image Gridline shows, nil for a placeholder.
    public internal(set) var url: String?
    public internal(set) var project: UUID?
    /// Fingerprint of the project's cover behind `url`, nil when Slides didn't upload that image.
    public internal(set) var cover: String?
    /// The order changed here and isn't in Gridline yet.
    public internal(set) var moved = false
    /// The project's cover isn't in Gridline yet.
    public internal(set) var outdated = false
    /// Taken off the grid here, removed from Gridline on the next sync.
    public internal(set) var deleted = false

    public var pending: Bool { row == nil || moved || outdated || deleted }
    public var isPlaceholder: Bool { project == nil && url == nil }
}

/// A row of Gridline's `images` table.
public struct GridlineRow: Codable, Equatable, Sendable {
    public let id: Int
    public let url: String?
    public let order: Int64?

    public init(id: Int, url: String?, order: Int64?) {
        self.id = id
        self.url = url
        self.order = order
    }
}

/// The planned part of the Instagram grid, shared with Gridline. Changes land here first, so the grid
/// works offline; `pending` tiles go to Gridline on the next sync.
public struct PlannedGrid: Codable, Equatable, Sendable {
    /// Every tile, also deleted ones that Gridline still has.
    public private(set) var tiles: [PlannedTile] = []
    /// The Gridline ID these tiles were synced with.
    public private(set) var gridlineID: String?

    /// Room between two tiles, the same as in Gridline.
    static let gap: Int64 = 1 << 50

    public init() {}

    /// The tiles as shown, top first.
    public var visible: [PlannedTile] {
        tiles.filter { !$0.deleted }.sorted { $0.order > $1.order }
    }

    public var projects: Set<UUID> { Set(tiles.filter { !$0.deleted }.compactMap(\.project)) }

    // MARK: - Edits

    /// Puts a project on the grid: in place of a placeholder or image, in front of another project, or on top
    /// without a target. A project that is already there moves.
    public mutating func place(project: UUID, on target: UUID? = nil) {
        let current = visible.first { $0.project == project }
        if let target, target == current?.id { return }
        if let target, let index = tiles.firstIndex(where: { $0.id == target }), tiles[index].project == nil {
            tiles[index].project = project
            tiles[index].cover = nil
            tiles[index].outdated = true
            if let current { remove(current.id) }
            return
        }
        let id = current?.id ?? append(project: project)
        let others = visible.filter { $0.id != id }
        put(id, at: target.flatMap { target in others.firstIndex { $0.id == target } } ?? 0)
    }

    /// Puts a scheduled project where it goes live: below everything without a date, with later dates further up.
    /// It joins the grid if it isn't there. Without a date of its own any more, it goes back above the scheduled ones.
    public mutating func place(project: UUID, scheduled dates: [UUID: Date]) {
        func date(of tile: PlannedTile) -> Date? { tile.project.flatMap { dates[$0] } }
        let current = visible.firstIndex { $0.project == project }
        let others = visible.filter { $0.project != project }
        let index: Int
        if let own = dates[project] {
            index = others.firstIndex { date(of: $0).map { $0 <= own } ?? false } ?? others.count
        } else {
            guard let current, let first = others.firstIndex(where: { date(of: $0) != nil }), current > first else { return }
            index = first
        }
        guard index != current else { return }
        put(current.map { visible[$0].id } ?? append(project: project), at: index)
    }

    public mutating func addPlaceholder() {
        put(append(project: nil), at: 0)
    }

    public mutating func remove(_ id: UUID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        // A tile without a row may be on its way to Gridline right now, so it stays until the next sync too.
        tiles[index].deleted = true
    }

    public mutating func remove(project: UUID) {
        for tile in visible where tile.project == project { remove(tile.id) }
    }

    /// Puts a tile in the place of `target`; the others slide aside.
    public mutating func move(_ id: UUID, to target: UUID) {
        let ids = visible.map(\.id)
        guard id != target, ids.contains(id), let index = ids.firstIndex(of: target) else { return }
        put(id, at: index)
    }

    /// Marks the tiles whose project looks different from the cover in Gridline. Projects missing in `covers`
    /// aren't on this Mac; their tiles keep the image they have.
    public mutating func update(covers: [UUID: String]) {
        for index in tiles.indices {
            let current = tiles[index].project.flatMap { covers[$0] }
            tiles[index].outdated = current != nil && current != tiles[index].cover
        }
    }

    private mutating func append(project: UUID?) -> UUID {
        let id = UUID()
        tiles.append(PlannedTile(id: id, order: 0, project: project, outdated: project != nil))
        return id
    }

    /// Orders the tile to be at `index` among the visible ones, changing the others only when there is no room.
    private mutating func put(_ id: UUID, at index: Int) {
        var ids = visible.map(\.id).filter { $0 != id }
        let above = index > 0 ? order(of: ids[index - 1]) : nil
        let below = index < ids.count ? order(of: ids[index]) : nil
        if let order = Self.order(above: above, below: below) {
            setOrder(order, of: id)
        } else {
            ids.insert(id, at: index)
            for (offset, id) in ids.reversed().enumerated() { setOrder(Int64(offset + 1) * Self.gap, of: id) }
        }
    }

    private func order(of id: UUID) -> Int64? { tiles.first { $0.id == id }?.order }

    private mutating func setOrder(_ order: Int64, of id: UUID) {
        guard let index = tiles.firstIndex(where: { $0.id == id }), tiles[index].order != order else { return }
        tiles[index].order = order
        tiles[index].moved = true
    }

    /// An order between two neighbours, or nil when there is no room left.
    static func order(above: Int64?, below: Int64?) -> Int64? {
        switch (above, below) {
        case (nil, nil): return gap
        case let (nil, below?):
            let (order, overflow) = below.addingReportingOverflow(gap)
            return overflow ? nil : order
        case let (above?, nil):
            let (order, overflow) = above.subtractingReportingOverflow(gap)
            return overflow ? nil : order
        case let (above?, below?):
            let (space, overflow) = above.subtractingReportingOverflow(below)
            return overflow || space < 2 ? nil : below + space / 2
        }
    }

    // MARK: - Sync

    /// Starts syncing with a grid. The tiles planned so far go on top of what is there;
    /// tiles that belong to another account's grid drop out.
    public mutating func link(to gridlineID: String, rows: [GridlineRow]) {
        guard gridlineID != self.gridlineID else { return }
        self.gridlineID = gridlineID
        tiles = visible.filter { $0.row == nil }
        let top = max(rows.compactMap(\.order).max() ?? 0, 0)
        for (offset, tile) in visible.reversed().enumerated() {
            let (order, overflow) = top.addingReportingOverflow(Int64(offset + 1) * Self.gap)
            // Without room above, they share the top and get spread out when moved.
            setOrder(overflow ? .max : order, of: tile.id)
        }
    }

    /// Gridline is right for everything that wasn't changed here. Rows it no longer has were removed there.
    public mutating func merge(_ rows: [GridlineRow]) {
        let known = Dictionary(tiles.compactMap { tile in tile.row.map { ($0, tile) } }, uniquingKeysWith: { first, _ in first })
        tiles = rows.map { row in
            guard var tile = known[row.id] else { return PlannedTile(id: UUID(), order: row.order ?? 0, row: row.id, url: row.url) }
            guard !tile.deleted else { return tile }
            if !tile.moved { tile.order = row.order ?? 0 }
            if !tile.outdated, tile.url != row.url {
                // Another image was picked in Gridline, so the tile no longer shows the project.
                tile.url = row.url
                tile.project = nil
                tile.cover = nil
            }
            return tile
        } + tiles.filter { $0.row == nil }
    }

    /// Gridline has the tile as it was `sent`. What changed here since then stays pending.
    public mutating func sent(_ sent: PlannedTile, row: Int, url: String?, cover: String?) {
        guard let index = tiles.firstIndex(where: { $0.id == sent.id }) else { return }
        tiles[index].row = row
        if tiles[index].order == sent.order { tiles[index].moved = false }
        if tiles[index].project == sent.project {
            tiles[index].url = url
            tiles[index].cover = cover
            tiles[index].outdated = false
        }
    }

    /// The deleted tile is gone from Gridline too.
    public mutating func forget(_ id: UUID) {
        tiles.removeAll { $0.id == id }
    }
}

public extension ProjectSummary {
    /// Changes whenever the cover, the first slide, would look different.
    var coverFingerprint: String? {
        struct Cover: Encodable { let slide: Slide; let format: Format }
        guard var slide = slides.first else { return nil }
        slide.caption = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(Cover(slide: slide, format: format)) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

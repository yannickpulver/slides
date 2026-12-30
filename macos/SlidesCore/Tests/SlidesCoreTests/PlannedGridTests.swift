import Foundation
import Testing
@testable import SlidesCore

struct PlannedGridTests {
    let a = UUID(), b = UUID(), c = UUID()

    /// A grid that has everything in Gridline, as rows 1, 2, … from the top.
    private func synced(_ projects: [UUID]) -> PlannedGrid {
        var grid = PlannedGrid()
        grid.link(to: "me", rows: [])
        for project in projects.reversed() { grid.place(project: project) }
        for (index, tile) in grid.visible.enumerated() {
            grid.sent(tile, row: index + 1, url: "\(index + 1).jpg", cover: "cover")
        }
        return grid
    }

    private func rows(_ grid: PlannedGrid) -> [GridlineRow] {
        grid.visible.compactMap { tile in tile.row.map { GridlineRow(id: $0, url: tile.url, order: tile.order) } }
    }

    @Test func newTilesGoOnTopAndMoveChangesOnlyOne() {
        var grid = synced([a, b, c])
        #expect(grid.visible.map(\.project) == [a, b, c])
        #expect(grid.tiles.filter(\.pending).isEmpty)
        grid.move(grid.visible[2].id, to: grid.visible[0].id)
        #expect(grid.visible.map(\.project) == [c, a, b])
        grid.move(grid.visible[0].id, to: grid.visible[1].id)
        #expect(grid.visible.map(\.project) == [a, c, b])
        #expect(grid.tiles.filter(\.moved).map(\.project) == [c])
        grid.move(grid.visible[0].id, to: grid.visible[2].id)
        #expect(grid.visible.map(\.project) == [c, b, a])
    }

    @Test func noRoomSpreadsTilesOut() {
        var grid = PlannedGrid()
        grid.merge([GridlineRow(id: 1, url: "1", order: .max), GridlineRow(id: 2, url: "2", order: .max - 1), GridlineRow(id: 3, url: "3", order: 5)])
        grid.move(grid.visible[2].id, to: grid.visible[1].id)
        #expect(grid.visible.map(\.row) == [1, 3, 2])
        grid.addPlaceholder()
        #expect(grid.visible.map(\.row) == [nil, 1, 3, 2])
    }

    @Test func projectFillsPlaceholderOrImageButStaysBeforeProjects() {
        var grid = synced([a])
        grid.addPlaceholder()
        let placeholder = grid.visible[0]
        grid.sent(placeholder, row: 9, url: nil, cover: nil)
        grid.place(project: b, on: placeholder.id)
        #expect(grid.visible.map(\.project) == [b, a])
        #expect(grid.visible[0].row == 9)
        #expect(grid.visible[0].outdated)
        grid.place(project: c, on: grid.visible[1].id)
        #expect(grid.visible.map(\.project) == [b, c, a])
        // Already there: moves instead of showing twice.
        grid.place(project: a)
        #expect(grid.visible.map(\.project) == [a, b, c])
        grid.addPlaceholder()
        grid.place(project: c, on: grid.visible[0].id)
        #expect(grid.visible.map(\.project) == [c, a, b])
    }

    @Test func scheduledProjectsGoLiveBeforeTheOthers() {
        let day = { (count: Double) in Date(timeIntervalSince1970: count * 86_400) }
        var grid = synced([a, b])
        // Not on the grid yet: joins it at the bottom.
        var dates = [c: day(2)]
        grid.place(project: c, scheduled: dates)
        #expect(grid.visible.map(\.project) == [a, b, c])
        // Later than c: above it, but below what has no date.
        dates[a] = day(3)
        grid.place(project: a, scheduled: dates)
        #expect(grid.visible.map(\.project) == [b, a, c])
        dates[a] = day(1)
        grid.place(project: a, scheduled: dates)
        #expect(grid.visible.map(\.project) == [b, c, a])
        // Nothing to move, so nothing to sync.
        let before = grid
        grid.place(project: a, scheduled: dates)
        #expect(grid == before)
        // No longer scheduled: back above the scheduled ones, below the others.
        dates[a] = nil
        grid.place(project: a, scheduled: dates)
        #expect(grid.visible.map(\.project) == [b, a, c])
        dates[c] = nil
        grid.place(project: c, scheduled: dates)
        #expect(grid.visible.map(\.project) == [b, a, c])
        // Not on the grid and not scheduled: stays off it.
        let other = UUID()
        grid.place(project: other, scheduled: dates)
        #expect(!grid.projects.contains(other))
    }

    @Test func linkingPutsPlannedTilesOnTopInOrder() {
        var grid = PlannedGrid()
        grid.place(project: b)
        grid.place(project: a)
        let rows = [GridlineRow(id: 7, url: "x", order: 40 * PlannedGrid.gap)]
        grid.link(to: "me", rows: rows)
        grid.merge(rows)
        #expect(grid.visible.map(\.project) == [a, b, nil])
        #expect(grid.visible.map(\.row) == [nil, nil, 7])
    }

    @Test func otherAccountDropsSyncedTiles() {
        var grid = synced([a])
        grid.place(project: b)
        grid.link(to: "other", rows: [])
        #expect(grid.visible.map(\.project) == [b])
    }

    @Test func mergeTakesChangesFromGridline() {
        var grid = synced([a, b, c])
        var rows = rows(grid)
        // On the phone: b removed, c moved to the top, a new image at the bottom.
        rows.remove(at: 1)
        rows[1] = GridlineRow(id: 3, url: "3.jpg", order: rows[0].order! + 10)
        rows.append(GridlineRow(id: 8, url: "phone.jpg", order: 1))
        grid.merge(rows)
        #expect(grid.visible.map(\.project) == [c, a, nil])
        #expect(grid.visible[2].url == "phone.jpg")
        let again = grid
        grid.merge(rows)
        #expect(grid == again)
    }

    @Test func mergeKeepsChangesMadeHere() {
        var grid = synced([a, b, c])
        let server = rows(grid)
        grid.move(grid.visible[2].id, to: grid.visible[0].id)
        grid.remove(project: a)
        grid.addPlaceholder()
        grid.merge(server)
        #expect(grid.visible.map(\.project) == [nil, c, b])
        #expect(grid.tiles.first { $0.deleted }?.row == 1)
    }

    @Test func otherImagePickedInGridlineReplacesProject() {
        var grid = synced([a])
        grid.merge([GridlineRow(id: 1, url: "phone.jpg", order: grid.visible[0].order)])
        #expect(grid.visible[0].project == nil)
        #expect(grid.visible[0].url == "phone.jpg")
    }

    @Test func changesWhileSendingStayPending() {
        var grid = synced([a, b])
        grid.place(project: c)
        let sent = grid.visible[0]
        grid.move(sent.id, to: grid.visible[2].id)
        grid.sent(sent, row: 3, url: "3.jpg", cover: "cover")
        #expect(grid.visible[2].moved)
        #expect(!grid.visible[2].outdated)
        // Removed while the new row was on its way: the row is known, so the next sync deletes it.
        grid.addPlaceholder()
        let placeholder = grid.visible[0]
        grid.remove(placeholder.id)
        grid.sent(placeholder, row: 4, url: nil, cover: nil)
        #expect(grid.tiles.first { $0.row == 4 }?.deleted == true)
    }

    @Test func onlyChangedCoversAreOutdated() {
        var grid = synced([a, b, c])
        grid.update(covers: [a: "cover", b: "new"])
        #expect(grid.tiles.filter(\.outdated).map(\.project) == [b])
    }

    @Test func survivesEncoding() throws {
        var grid = synced([a, b])
        grid.addPlaceholder()
        #expect(try JSONDecoder().decode(PlannedGrid.self, from: JSONEncoder().encode(grid)) == grid)
    }

    @Test func fingerprintFollowsFirstSlideOnly() {
        func summary(_ slides: [Slide], name: String = "x") -> ProjectSummary {
            ProjectSummary(id: a, url: URL(filePath: "/x"), name: name, modified: .now, frameCount: 1, hasPanorama: false, format: Project(name: "").format, slides: slides)
        }
        let first = Slide()
        var changed = first
        changed.place([Media(file: "a.jpg", kind: .image)], at: nil)
        #expect(summary([first]).coverFingerprint == summary([first, Slide()], name: "y").coverFingerprint)
        #expect(summary([first]).coverFingerprint != summary([changed]).coverFingerprint)
        // A caption isn't on the cover, so it must not upload a new one to Gridline.
        var captioned = first
        captioned.caption = "Morning in Arolla"
        #expect(summary([first]).coverFingerprint == summary([captioned]).coverFingerprint)
    }
}

import Foundation

/// The projects that are scheduled on Instagram, with the time each goes live.
/// A time alone doesn't prove a post is out, so `check` looks for one that went live around it.
public struct PostSchedule: Equatable, Sendable {
    public private(set) var dates: [UUID: Date]
    /// When the posts on Instagram were last compared with all these dates.
    public private(set) var checkedAt: Date?

    /// How far a post's time may be from its date: someone shares it a bit early, or Instagram is late.
    static let early: TimeInterval = 5 * 60
    static let late: TimeInterval = 60 * 60

    public init(dates: [UUID: Date] = [:]) {
        self.dates = dates
    }

    /// Sets when a project goes live, nil when it is no longer scheduled.
    public mutating func set(_ date: Date?, for project: UUID) {
        guard dates[project] != date else { return }
        dates[project] = date
        // The posts loaded before were never compared with this date.
        if date != nil { checkedAt = nil }
    }

    /// Whether a post could be out that the last check didn't see.
    public func needsCheck(at now: Date = .now) -> Bool {
        dates.values.contains { $0 <= now && !isOver($0) }
    }

    /// The project's time is over and no post showed up: it failed, or was moved or deleted on Instagram.
    public func missed(_ project: UUID) -> Bool {
        dates[project].map(isOver) ?? false
    }

    private func isOver(_ date: Date) -> Bool {
        checkedAt.map { $0 > date.addingTimeInterval(Self.late) } ?? false
    }

    /// Compares with the times posts went live, as loaded at `now`. Returns the projects that are out and drops
    /// their dates. Each post counts for one project, the one with the closest date.
    public mutating func check(posts: [Date], at now: Date) -> Set<UUID> {
        checkedAt = now
        let pairs = dates.flatMap { project, date in
            posts.enumerated().compactMap { index, post -> (project: UUID, post: Int, distance: TimeInterval)? in
                let delay = post.timeIntervalSince(date)
                return delay >= -Self.early && delay <= Self.late ? (project, index, abs(delay)) : nil
            }
        }
        var taken: Set<Int> = []
        var published: Set<UUID> = []
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) where !taken.contains(pair.post) && !published.contains(pair.project) {
            taken.insert(pair.post)
            published.insert(pair.project)
        }
        for project in published { dates[project] = nil }
        return published
    }
}

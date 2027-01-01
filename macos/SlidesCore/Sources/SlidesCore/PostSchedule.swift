import Foundation

/// The projects that are scheduled on Instagram, with the time each goes live.
/// A time alone doesn't prove a post is out, so `check` looks for one that went live around it.
public struct PostSchedule: Equatable, Sendable {
    public private(set) var dates: [UUID: Date]
    /// When each project's date was last compared with the posts on its Instagram account.
    private var checkedAt: [UUID: Date] = [:]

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
        checkedAt[project] = nil
    }

    /// The projects whose post could be out without the last check having seen it.
    public func toCheck(at now: Date = .now) -> Set<UUID> {
        Set(dates.filter { $0.value <= now && !missed($0.key) }.keys)
    }

    /// The project's time is over and no post showed up: it failed, or was moved or deleted on Instagram.
    public func missed(_ project: UUID) -> Bool {
        guard let date = dates[project], let checked = checkedAt[project] else { return false }
        return checked > date.addingTimeInterval(Self.late)
    }

    /// Compares `projects`, the ones of one Instagram account, with the times its posts went live, as loaded at `now`.
    /// Returns the projects that are out and drops their dates. Each post counts for one project, the one with the closest date.
    public mutating func check(_ projects: Set<UUID>, posts: [Date], at now: Date) -> Set<UUID> {
        let dates = dates.filter { projects.contains($0.key) }
        for project in dates.keys { checkedAt[project] = now }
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
        for project in published { set(nil, for: project) }
        return published
    }
}

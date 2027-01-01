import Foundation
import Testing
@testable import SlidesCore

struct PostScheduleTests {
    let a = UUID(), b = UUID()
    let ten = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ count: Double) -> Date { ten.addingTimeInterval(count * 60) }

    @Test func postAroundTheDateMakesItPublished() {
        var schedule = PostSchedule(dates: [a: ten])
        #expect(schedule.check([a, b], posts: [minutes(-600), minutes(1)], at: minutes(2)) == [a])
        #expect(schedule.dates.isEmpty)
        #expect(schedule.toCheck(at: minutes(3)).isEmpty)
    }

    @Test func foundLongAfterItWentLive() {
        var schedule = PostSchedule(dates: [a: ten])
        #expect(schedule.toCheck(at: minutes(20_000)) == [a])
        #expect(schedule.check([a, b], posts: [minutes(9_000), minutes(0.5)], at: minutes(20_000)) == [a])
    }

    @Test func withoutAPostItStaysAndCountsAsMissedAfterAnHour() {
        var schedule = PostSchedule(dates: [a: ten])
        #expect(schedule.toCheck(at: minutes(-1)).isEmpty)
        #expect(schedule.toCheck(at: ten) == [a])
        #expect(schedule.check([a, b], posts: [minutes(-30), minutes(90)], at: minutes(5)).isEmpty)
        #expect(!schedule.missed(a))
        #expect(schedule.toCheck(at: minutes(7)) == [a])
        #expect(schedule.check([a, b], posts: [minutes(-30)], at: minutes(61)).isEmpty)
        #expect(schedule.missed(a))
        #expect(schedule.dates == [a: ten])
        // Nothing can change any more, so it stops asking Instagram.
        #expect(schedule.toCheck(at: minutes(63)).isEmpty)
        schedule.set(minutes(120), for: a)
        #expect(!schedule.missed(a))
        #expect(schedule.toCheck(at: minutes(120)) == [a])
    }

    @Test func onePostCountsForTheClosestProjectOnly() {
        var schedule = PostSchedule(dates: [a: ten, b: minutes(15)])
        // a failed.
        #expect(schedule.check([a, b], posts: [minutes(15.5)], at: minutes(17)) == [b])
        #expect(schedule.dates == [a: ten])
        schedule = PostSchedule(dates: [a: ten, b: minutes(15)])
        #expect(schedule.check([a, b], posts: [minutes(15.5), minutes(0.5)], at: minutes(17)) == [a, b])
    }

    @Test func dateSetAfterTheLastCheckIsCheckedToo() {
        var schedule = PostSchedule()
        #expect(schedule.check([a, b], posts: [], at: minutes(500)).isEmpty)
        schedule.set(ten, for: a)
        #expect(schedule.toCheck(at: minutes(501)) == [a])
        #expect(!schedule.missed(a))
    }

    @Test func postsOfAnotherAccountDontCount() {
        var schedule = PostSchedule(dates: [a: ten, b: ten])
        #expect(schedule.check([a], posts: [minutes(1)], at: minutes(70)) == [a])
        #expect(schedule.dates == [b: ten])
        #expect(!schedule.missed(b))
        #expect(schedule.toCheck(at: minutes(70)) == [b])
    }
}

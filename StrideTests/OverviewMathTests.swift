import XCTest
import SwiftData
import Foundation

/// `OverviewMath` (RELEASE-1.5.1.md D1): Statistics' Overview of All or of a group is its members'
/// cached stats — the rate is the mean of the rates printed under it, the changes leave out the
/// members too young to have one, the ranking is by strength then name then id, and the 8-week
/// trend is the members' mean weekly counted rate with the weeks nobody counted left undrawn.
///
/// Stats are built in Asia/Tokyo, America/Los_Angeles, UTC and the process's own zone for the
/// day-key "today", Tuesday 30 June 2026 (2026-06-01 is a Monday).
@MainActor
final class OverviewMathTests: XCTestCase {

    typealias Math = OverviewMath

    var container: ModelContainer!
    var context: ModelContext!
    let utc = HabitCalendar.utc

    override func setUp() {
        super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
    }

    override func tearDown() {
        container = nil
        context = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    private let tokyo = gregorian(TimeZone(identifier: "Asia/Tokyo")!)
    private let la = gregorian(TimeZone(identifier: "America/Los_Angeles")!)
    private let local = gregorian(.current)
    private var zones: [Calendar] { [tokyo, la, local, utc] }

    private func key(_ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func keys(_ first: Date, through last: Date) -> [Date] {
        var out: [Date] = [], d = first
        while d <= last { out.append(d); d = utc.date(byAdding: .day, value: 1, to: d)! }
        return out
    }

    private var today: Date { key(6, 30) }

    private func habit(_ name: String, _ schedule: HabitSchedule = .daily, timesPerWeek: Int = 7,
                       created: Date, id: UUID? = nil) -> Habit {
        let h = Habit(name: name)
        if let id { h.id = id }
        h.schedule = schedule
        h.timesPerWeek = timesPerWeek
        h.createdAt = created
        context.insert(h)
        return h
    }

    private func checkIn(_ h: Habit, on dates: [Date]) {
        for d in dates { h.records.append(HabitRecord(date: d)) }
    }

    private func members(_ habits: [Habit], calendar: Calendar? = nil) -> [Math.Member] {
        let live = HabitStats.liveRecordIDs(of: habits, in: context)
        return habits.map {
            Math.Member(habit: $0, stats: HabitStats(habit: $0, liveRecordIDs: live, calendar: calendar ?? utc, today: today))
        }
    }

    private func overview(_ habits: [Habit], calendar: Calendar? = nil) -> Math.Overview? {
        guard case .overview(let o) = Math.overview(of: members(habits, calendar: calendar), today: today) else { return nil }
        return o
    }

    /// Done every day of May; in June, the 1st to the 14th only.
    private func slipping(_ name: String = "Slipping") -> Habit {
        let h = habit(name, created: key(3, 1))
        checkIn(h, on: keys(key(5, 1), through: key(5, 31)) + keys(key(6, 1), through: key(6, 14)))
        return h
    }

    /// Done every day since 1 March.
    private func steady(_ name: String = "Steady") -> Habit {
        let h = habit(name, created: key(3, 1))
        checkIn(h, on: keys(key(3, 1), through: key(6, 29)))
        return h
    }

    /// Created 20 June, done every day since.
    private func young(_ name: String = "Young") -> Habit {
        let h = habit(name, created: key(6, 20))
        checkIn(h, on: keys(key(6, 20), through: key(6, 29)))
        return h
    }

    // MARK: - The Overview is its members' cached stats

    /// The rate is the mean of the rates printed under it, each member's own `countedRate(days:
    /// 30)`; the strength is the members' mean strength (gate 2).
    func testTheRateIsTheMeanOfTheMembersPrintedRates() throws {
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let habits = [steady(), slipping(), young(), habit("New today", created: today)]
            let ms = members(habits, calendar: calendar)
            let o = try XCTUnwrap(overview(habits, calendar: calendar), zone)
            XCTAssertEqual(o.ranking.count, 4, zone)
            for row in o.ranking {
                let stats = try XCTUnwrap(ms.first { $0.id == row.id }).stats
                XCTAssertEqual(row.rate, stats.countedRate(days: 30), zone)
                XCTAssertEqual(row.strength, stats.strength, zone)
            }
            let printed = o.ranking.compactMap(\.rate)
            XCTAssertEqual(printed.count, 3, "\(zone): the habit created today has nothing counted (a dash)")
            XCTAssertEqual(o.rate, printed.reduce(0, +) / 3, accuracy: 1e-12, zone)
            XCTAssertEqual(o.rate, (1 + 14.0 / 29 + 1) / 3, accuracy: 1e-12, zone)
            XCTAssertEqual(o.strength, ms.map(\.stats.strength).reduce(0, +) / 4, accuracy: 1e-12, zone)
        }
    }

    /// The printed rate is never a point below the exact mean of the rows printed under it: Jog
    /// 6 of 30 days (20 %) and Read 21 of 30 (70 %) average 0.44999999999999996, which truncated
    /// printed 44 % (and so did Statistics' 30d Avg, the same mean).
    func testThePrintedRateIsTheExactMeanOfWholePercentRows() throws {
        let jog = habit("Jog", created: key(3, 1))
        checkIn(jog, on: keys(key(6, 25), through: today))
        let read = habit("Read", created: key(3, 1))
        checkIn(read, on: keys(key(6, 10), through: today))
        let o = try XCTUnwrap(overview([jog, read]))
        XCTAssertEqual(o.ranking.compactMap(\.rate).map(StatsInsights.percent).sorted(), [20, 70])
        XCTAssertEqual(StatsInsights.percent(o.rate), 45)
        XCTAssertEqual(StatsInsights.percent((0.15 + 0.95) / 2), 55)
        XCTAssertEqual(StatsInsights.percent((0.16 + 1) / 2), 58)
        XCTAssertEqual(StatsInsights.percent(0.629), 62, "still truncated: 62.9 % reads 62 %")
        XCTAssertEqual(StatsInsights.percent(1), 100)
        XCTAssertEqual(StatsInsights.percent(0), 0)
    }

    // MARK: - Young members

    /// The change of the rate is over the members with both windows only: a habit younger than 30
    /// days never counts in it (review R5). One such member is enough.
    func testTheRateChangeLeavesOutYoungMembers() throws {
        let steadyHabit = steady(), slip = slipping(), new = young()
        let o = try XCTUnwrap(overview([steadyHabit, slip, new]))
        // Now: 1 and 14/29 (young's 1 is left out); before: 1 and 1.
        XCTAssertEqual(try XCTUnwrap(o.rateChange), (1 + 14.0 / 29) / 2 - 1, accuracy: 1e-12)

        let one = try XCTUnwrap(overview([steadyHabit, new]))
        XCTAssertEqual(try XCTUnwrap(one.rateChange), 0, accuracy: 1e-12,
                       "one member with both windows: its own change (1 → 1)")
        XCTAssertEqual(one.rate, 1)
        XCTAssertNil(try XCTUnwrap(overview([new, young("Younger")])).rateChange, "none has a previous window")
    }

    /// The 30 days before must be whole: a habit 31 days old has a "previous window" of its first
    /// day only, and a missed first day read as +100 points (Gemini N6). It counts from the 60th
    /// day: begun by 2 May for today, 30 June.
    func testTheRateChangeNeedsTheWholeThirtyDaysBefore() throws {
        let month = habit("A month old", created: key(5, 31))
        checkIn(month, on: keys(key(6, 1), through: key(6, 29)))
        let alone = try XCTUnwrap(overview([month]))
        XCTAssertEqual(alone.rate, 1)
        XCTAssertNil(alone.rateChange, "one missed first day is not a change of +100 points")

        let sixty = habit("Sixty days", created: key(5, 2))
        checkIn(sixty, on: keys(key(6, 1), through: key(6, 29)))
        let whole = try XCTUnwrap(overview([sixty, month]))
        XCTAssertEqual(try XCTUnwrap(whole.rateChange), 1, accuracy: 1e-12, "only Sixty days: 0 in May, 1 in June")

        let fiftyNine = habit("Fifty-nine days", created: key(5, 3))
        checkIn(fiftyNine, on: keys(key(6, 1), through: key(6, 29)))
        XCTAssertNil(try XCTUnwrap(overview([fiftyNine])).rateChange)
    }

    /// The change of the strength is over the members at least 30 days old only: a younger habit's
    /// `strengthDelta30` is everything it has gained.
    func testTheStrengthChangeLeavesOutYoungMembers() throws {
        let steadyHabit = steady(), slip = slipping(), new = young()
        let ms = members([steadyHabit, slip, new])
        let youngStats = ms[2].stats
        XCTAssertFalse(Math.isOldEnoughForStrengthChange(youngStats))
        XCTAssertEqual(youngStats.strengthDelta30, youngStats.strength, accuracy: 1e-12, "its whole gain")
        XCTAssertTrue(Math.isOldEnoughForStrengthChange(ms[0].stats))

        let o = try XCTUnwrap(overview([steadyHabit, slip, new]))
        let expected = (ms[0].stats.strengthDelta30 + ms[1].stats.strengthDelta30) / 2
        XCTAssertEqual(try XCTUnwrap(o.strengthChange), expected, accuracy: 1e-12)
        XCTAssertNil(try XCTUnwrap(overview([new])).strengthChange, "no member old enough")
    }

    /// "At least 30 days old" is read off the strength walk: its last walked day (yesterday while
    /// today is open) is 30 days after a day it walked.
    func testOldEnoughIsThirtyWalkedDaysBeforeTheLast() {
        let thirtyOne = habit("31 days", created: key(5, 30))   // walks 30 May – 29 June: 31 days
        let thirty = habit("30 days", created: key(5, 31))      // 31 May – 29 June: 30 days
        let ms = members([thirtyOne, thirty])
        XCTAssertTrue(Math.isOldEnoughForStrengthChange(ms[0].stats))
        XCTAssertFalse(Math.isOldEnoughForStrengthChange(ms[1].stats))
    }

    // MARK: - The ranking

    /// Strongest first, by the strength as printed; ties by name, then id.
    func testTheRankingIsByStrengthThenNameThenID() throws {
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let high = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!
        let strong = steady("Zed")
        let beta = young("Beta"), alpha = young("alpha")
        let twinHigh = young("Twin"), twinLow = young("Twin")
        twinHigh.id = high
        twinLow.id = low
        let weak = habit("Weak", created: key(6, 1))
        checkIn(weak, on: [key(6, 2)])
        let o = try XCTUnwrap(overview([weak, twinHigh, beta, strong, twinLow, alpha]))
        XCTAssertEqual(o.ranking.map(\.id), [strong.id, alpha.id, beta.id, low, high, weak.id])
        let printed = o.ranking.map { HabitScore.displayValue($0.strength) }
        XCTAssertEqual(printed, printed.sorted(by: >))
    }

    // MARK: - The 8 weeks

    /// The last 8 Monday weeks, this one last; each the members' mean weekly counted rate (the
    /// review's section rule); a week no member counted is nil (not drawn).
    func testTheTrendIsTheMembersMeanWeeklyCountedRate() throws {
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let habits = [slipping(), young()]
            let ms = members(habits, calendar: calendar)
            let o = try XCTUnwrap(overview(habits, calendar: calendar), zone)
            XCTAssertEqual(o.trend.map(\.week.monday),
                           [key(5, 11), key(5, 18), key(5, 25), key(6, 1), key(6, 8), key(6, 15), key(6, 22), key(6, 29)], zone)
            for bar in o.trend {
                let rates = ms.compactMap { $0.stats.countedRate(ofWeekStarting: bar.week.monday) }
                XCTAssertEqual(bar.rate, rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count),
                               "\(zone): \(bar.week.monday)")
            }
            // Slipping started in May (its startDay is 1 March, its creation): every week has it.
            XCTAssertEqual(o.trend[3].rate, 1, "\(zone): week of 1 June, young not started")
            XCTAssertEqual(try XCTUnwrap(o.trend[5].rate), (0 + 1) / 2, accuracy: 1e-12, "\(zone): 15 June")
            XCTAssertEqual(o.trend[7].rate, 0.5, "\(zone): Monday the 29th: slipping missed it, young did it")
        }
        // Only a young habit: the weeks before it began are not drawn.
        let alone = try XCTUnwrap(overview([young("Alone")]))
        XCTAssertEqual(alone.trend.map { $0.rate == nil }, [true, true, true, true, true, false, false, false])
    }

    // MARK: - Empty

    /// No member with a counted day: one line instead of numbers.
    func testAnEmptyOverview() {
        XCTAssertEqual(Math.overview(of: [], today: today), .empty)
        let new = habit("New", created: today)
        XCTAssertEqual(Math.overview(of: members([new]), today: today), .empty, "begun today, not done")
        checkIn(new, on: [today])
        guard case .overview(let o) = Math.overview(of: members([new]), today: today) else {
            return XCTFail("done today is a counted day")
        }
        XCTAssertEqual(o.rate, 1)
        XCTAssertNil(o.rateChange)
    }
}

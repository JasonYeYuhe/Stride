import XCTest
import SwiftData
import Foundation

/// `HabitStats.countedRate(days:endingDaysAgo:)` (RELEASE-1.5.1.md D1, "One rate, defined once"):
/// the due days of a trailing window that the habit had begun, through today if today is done,
/// else through yesterday; nil when none was due. The Overview's 30-day rate and its comparison.
///
/// Stats are built in Asia/Tokyo, America/Los_Angeles, UTC and the process's own zone for the
/// day-key "today", so a run under `TEST_RUNNER_TZ=America/Los_Angeles` and one in the default
/// zone both cover the Americas. 2026-06-01 is a Monday; "today" is mostly Tuesday 30 June.
@MainActor
final class CountedRateTests: XCTestCase {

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
    /// The process's zone: Asia/Tokyo by default, Los Angeles under TEST_RUNNER_TZ.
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

    /// Monday, Wednesday, Friday (bits 1, 3, 5).
    private let mwf = (1 << 1) | (1 << 3) | (1 << 5)

    private func habit(_ schedule: HabitSchedule = .daily, timesPerWeek: Int = 7, activeDays: Int = 127,
                       kind: HabitKind = .binary, target: Double = 1, created: Date) -> Habit {
        let h = Habit(name: "Habit")
        h.schedule = schedule
        h.timesPerWeek = timesPerWeek
        h.activeDaysMask = activeDays
        h.habitKind = kind
        h.targetValue = target
        h.createdAt = created
        context.insert(h)
        return h
    }

    private func checkIn(_ h: Habit, on dates: [Date], value: Double = 1) {
        for d in dates { h.records.append(HabitRecord(date: d, value: value)) }
    }

    private func stats(_ h: Habit, today: Date, calendar: Calendar) -> HabitStats {
        HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context),
                   calendar: calendar, today: today)
    }

    // MARK: - Daily

    /// An open today is not a miss: the window runs through yesterday until today is done, then
    /// through today. `completionRate(days:)` (Statistics' rows, unchanged in 1.5.1, Q10) counts it
    /// as missed.
    func testAnOpenTodayIsNotCountedAndADoneTodayIs() {
        let read = habit(created: key(3, 1))
        let misses: Set<Date> = [key(6, 3), key(6, 10), key(6, 17)]
        checkIn(read, on: keys(key(6, 1), through: key(6, 29)).filter { !misses.contains($0) })
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let open = stats(read, today: key(6, 30), calendar: calendar)
            XCTAssertEqual(open.countedRate(days: 30)!, 26.0 / 29.0, accuracy: 1e-12, zone)
            XCTAssertEqual(open.completionRate(days: 30), 26.0 / 30.0, accuracy: 1e-12, "\(zone): the rows' rate")
        }
        checkIn(read, on: [key(6, 30)])
        for calendar in zones {
            XCTAssertEqual(stats(read, today: key(6, 30), calendar: calendar).countedRate(days: 30)!, 27.0 / 30.0,
                           accuracy: 1e-12, calendar.timeZone.identifier)
        }
    }

    /// The 30 days before: `endingDaysAgo: 30` is 1–31 May for 30 June, all of it past.
    func testTheThirtyDaysBefore() {
        let read = habit(created: key(3, 1))
        let may = keys(key(5, 1), through: key(5, 31))
        // Done every day of May but the 5th to the 10th. The window is the 30 days ending 31 May:
        // 2–31 May, so the 1st is outside it.
        checkIn(read, on: may.filter { !(key(5, 5)...key(5, 10)).contains($0) })
        for calendar in zones {
            let s = stats(read, today: key(6, 30), calendar: calendar)
            XCTAssertEqual(s.countedRate(days: 30, endingDaysAgo: 30)!, 24.0 / 30.0, accuracy: 1e-12,
                           calendar.timeZone.identifier)
            XCTAssertEqual(s.countedRate(days: 30)!, 0, "nothing done in June: 0 %, not nil")
        }
    }

    // MARK: - Nil and young

    /// Nothing was due: a habit created today and not done yet has no window at all; done, it is
    /// 100 %. Before its start, the previous window is nil, never 0 %.
    func testNilWhenNothingWasDue() {
        let new = habit(created: key(6, 30))
        for calendar in zones {
            let s = stats(new, today: key(6, 30), calendar: calendar)
            XCTAssertNil(s.countedRate(days: 30), calendar.timeZone.identifier)
            XCTAssertNil(s.countedRate(days: 30, endingDaysAgo: 30))
            XCTAssertEqual(s.completionRate(days: 30), 0, "the rows' rate reads 0 % for the same habit")
        }
        checkIn(new, on: [key(6, 30)])
        XCTAssertEqual(stats(new, today: key(6, 30), calendar: utc).countedRate(days: 30), 1)

        // Mon/Wed/Fri on a weekend: Saturday and Sunday rest, so a 2-day window has nothing due.
        let gym = habit(.specificDays, activeDays: mwf, created: key(3, 1))
        let sunday = stats(gym, today: key(6, 28), calendar: utc)
        XCTAssertNil(sunday.countedRate(days: 2), "rest days only")
        XCTAssertEqual(sunday.completionRate(days: 2), 0)
    }

    /// A habit younger than the window is rated over the days it existed only.
    func testAYoungHabitCountsOnlyItsOwnDays() {
        let new = habit(created: key(6, 20))
        checkIn(new, on: [key(6, 20), key(6, 22), key(6, 24), key(6, 26), key(6, 28)])
        for calendar in zones {
            let s = stats(new, today: key(6, 30), calendar: calendar)
            XCTAssertEqual(s.countedRate(days: 30)!, 5.0 / 10.0, accuracy: 1e-12, "20–29 June")
            XCTAssertNil(s.countedRate(days: 30, endingDaysAgo: 30), "it did not exist in May")
        }
        // A backdated check-in moves the start (`startDay`), as for every rate.
        checkIn(new, on: [key(6, 18)])
        XCTAssertEqual(stats(new, today: key(6, 30), calendar: utc).countedRate(days: 30)!, 6.0 / 12.0, accuracy: 1e-12)
    }

    // MARK: - Specific days, counts

    func testSpecificDaysCountOnlyScheduledDays() {
        let gym = habit(.specificDays, activeDays: mwf, created: key(3, 1))
        // June 1–29: Mondays 1, 8, 15, 22, 29; Wednesdays 3, 10, 17, 24; Fridays 5, 12, 19, 26 = 13.
        checkIn(gym, on: [key(6, 1), key(6, 3), key(6, 5), key(6, 8), key(6, 13)])   // the 13th is a Saturday
        for calendar in zones {
            XCTAssertEqual(stats(gym, today: key(6, 30), calendar: calendar).countedRate(days: 30)!,
                           4.0 / 13.0, accuracy: 1e-12, "a rest day's check-in is neither due nor counted (`dueRate`)")
        }
    }

    /// A count habit is done when the day's largest value reaches the target; a target of 0 is never
    /// done (DailyProgress's rule), so it is due and missed, not nothing to count.
    func testCountHabits() {
        let water = habit(kind: .count, target: 8, created: key(6, 25))
        checkIn(water, on: [key(6, 25), key(6, 26)], value: 8)
        checkIn(water, on: [key(6, 27)], value: 5)
        XCTAssertEqual(stats(water, today: key(6, 30), calendar: utc).countedRate(days: 30)!, 2.0 / 5.0, accuracy: 1e-12)
        let zero = habit(kind: .count, target: 0, created: key(6, 25))
        checkIn(zero, on: [key(6, 25), key(6, 26)], value: 3)
        XCTAssertEqual(stats(zero, today: key(6, 30), calendar: utc).countedRate(days: 30), 0)
    }

    // MARK: - Times per week

    /// "3 times a week" done Wednesday, Friday and Sunday every week is on track on a Tuesday: this
    /// week owes nothing yet (`goalSoFarRate`'s rule, the Weekly Review's), so it reads 100 %, where
    /// `completionRate` spreads the goal over Monday and Tuesday and reads less.
    func testATimesPerWeekHabitOnTrackIsNotBehindEarlyInTheWeek() {
        let run = habit(.timesPerWeek, timesPerWeek: 3, created: key(4, 1))
        let wfs = keys(key(4, 1), through: key(6, 28)).filter {
            [4, 6, 1].contains(utc.component(.weekday, from: $0))   // Wed, Fri, Sun
        }
        checkIn(run, on: wfs)
        for calendar in zones {
            let s = stats(run, today: key(6, 30), calendar: calendar)
            XCTAssertEqual(s.countedRate(days: 30), 1, calendar.timeZone.identifier)
            XCTAssertLessThan(s.completionRate(days: 30), 1)
            XCTAssertEqual(s.countedRate(ofWeekStarting: key(6, 29)), nil, "the review's week: nothing owed yet")
            XCTAssertEqual(s.countedRate(days: 30, endingDaysAgo: 30), 1)
        }
    }

    /// The same habit in a window cut mid-week: the 30 days before Thursday 11 June end on Tuesday
    /// 12 May, in a week finished long ago and met (Wednesday, Friday, Sunday). It read 93 % then,
    /// and the Overview a change of +6 nobody earned (third review round, T8).
    func testAWindowCutMidWeekCountsTheWholeFinishedWeek() {
        let run = habit(.timesPerWeek, timesPerWeek: 3, created: key(3, 2))
        checkIn(run, on: keys(key(3, 2), through: key(6, 10)).filter {
            [4, 6, 1].contains(utc.component(.weekday, from: $0))
        })
        for calendar in zones {
            let s = stats(run, today: key(6, 11), calendar: calendar)
            XCTAssertEqual(s.countedRate(days: 30), 1, calendar.timeZone.identifier)
            XCTAssertEqual(s.countedRate(days: 30, endingDaysAgo: 30), 1, calendar.timeZone.identifier)
        }
    }

    /// This week's check-ins count as they are made, beside a missed week: 0 of 3 last week, then
    /// Monday, Tuesday and Wednesday. The goal met on Wednesday read 0 % until Saturday (third
    /// review round, T7).
    func testThisWeeksCheckInsCountBesideAMissedWeek() {
        let run = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 15))
        checkIn(run, on: [key(6, 22)])
        XCTAssertEqual(stats(run, today: key(6, 22), calendar: utc).countedRate(days: 30)!, 1.0 / 4, accuracy: 1e-12)
        checkIn(run, on: [key(6, 23), key(6, 24)])
        for day in 24...29 {
            XCTAssertEqual(stats(run, today: key(6, day), calendar: utc).countedRate(days: 30)!, 3.0 / 6, accuracy: 1e-12,
                           "June \(day): met on Wednesday, the same until the next week owes something")
        }
    }

    /// Behind in past weeks: each whole week owes its goal, and a week met twice over counts once.
    func testTimesPerWeekPastWeeksOweTheirGoal() {
        let run = habit(.timesPerWeek, timesPerWeek: 2, created: key(4, 1))
        // Weeks of 1, 8, 15, 22 June: 2, 1, 0, 4 check-ins. Today is Monday the 29th, not done, so
        // Sunday the 28th is the last counted day.
        checkIn(run, on: [key(6, 1), key(6, 2), key(6, 8), key(6, 22), key(6, 23), key(6, 24), key(6, 25)])
        let s = stats(run, today: key(6, 29), calendar: utc)
        // The window is 31 May – 28 June: the week of 25 May owes 2 × 1/7 for its Sunday (not
        // done); the four June weeks owe 2 each and earn 2, 1, 0, 2 (4 done, capped at the goal).
        let owed = 2.0 / 7 + 8, earned = 5.0
        XCTAssertEqual(s.countedRate(days: 30)!, earned / owed, accuracy: 1e-12)
        // A whole past week alone is that week's counted rate.
        for monday in [key(6, 1), key(6, 8), key(6, 15), key(6, 22)] {
            let sunday = utc.date(byAdding: .day, value: 6, to: monday)!
            let back = utc.dateComponents([.day], from: sunday, to: key(6, 29)).day!
            XCTAssertEqual(s.countedRate(days: 7, endingDaysAgo: back), s.countedRate(ofWeekStarting: monday), "\(monday)")
        }
    }

    /// A times-per-week habit created this week, with a check-in while nothing is owed yet, is
    /// 100 %, as its week's counted rate is.
    func testTimesPerWeekCreatedThisWeekWithACheckIn() {
        let run = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 29))
        checkIn(run, on: [key(6, 29)])
        let s = stats(run, today: key(6, 30), calendar: utc)
        XCTAssertEqual(s.countedRate(days: 30), 1)
        XCTAssertEqual(s.countedRate(ofWeekStarting: key(6, 29)), 1)
        let idle = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 29))
        XCTAssertNil(stats(idle, today: key(6, 30), calendar: utc).countedRate(days: 30), "nothing owed, nothing done")
    }

    // MARK: - The same rule as the review's weeks

    /// A daily habit's 7 days ending a Sunday that is done are exactly the review's week.
    func testAWeekEndingTodayIsTheReviewsWeek() {
        let read = habit(created: key(3, 1))
        checkIn(read, on: [key(6, 22), key(6, 24), key(6, 25), key(6, 28)])
        for calendar in zones {
            let s = stats(read, today: key(6, 28), calendar: calendar)
            XCTAssertEqual(s.countedRate(days: 7), s.countedRate(ofWeekStarting: key(6, 22)), calendar.timeZone.identifier)
            XCTAssertEqual(s.countedRate(days: 7)!, 4.0 / 7.0, accuracy: 1e-12)
        }
        XCTAssertNil(stats(read, today: key(6, 28), calendar: utc).countedRate(days: 0), "an empty window")
    }
}

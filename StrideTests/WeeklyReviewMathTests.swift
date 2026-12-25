import XCTest
import SwiftData
import Foundation

/// Weekly Review's and Today's week math (`WeeklyReviewMath`, RELEASE-1.4.2.md W1: D8, D9's
/// numbers, D10) and the two HabitStats additions beside it: the 12-week weekday tally (D7) and
/// strength on a given day. 1.5.0 (RELEASE-1.5.0.md V1): at risk through `DailyProgress`, what a
/// times-per-week row prints (`owed`, the last day), the strip and its agreement with the counted
/// rate, perfect days and the navigation bounds.
///
/// Weeks are Monday-anchored on UTC day-keys (Data safety 5). The local-clock cases build their
/// instants in an explicit zone (Asia/Tokyo, America/Los_Angeles) and in the process's own zone,
/// so a run under `TEST_RUNNER_TZ=America/Los_Angeles` and one in the default zone both cover
/// it; the DST cases use 2026-11-01 and 2027-03-14 in Los Angeles; one case uses
/// `ja_JP@calendar=japanese`. Check-in dates are fixed day-keys: 2026-06-01 is a Monday.
@MainActor
final class WeeklyReviewMathTests: XCTestCase {

    typealias Math = WeeklyReviewMath

    var container: ModelContainer!
    var context: ModelContext!
    let utc = HabitCalendar.utc

    override func setUp() {
        super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
        print("WEEKLYREVIEW zone: TimeZone.current=\(TimeZone.current.identifier)")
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

    /// The day-key of a Gregorian date.
    private func key(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// The day-key of a date in 2026.
    private func key(_ month: Int, _ day: Int) -> Date { key(2026, month, day) }

    private func keys(_ first: Date, through last: Date) -> [Date] {
        var out: [Date] = [], d = first
        while d <= last { out.append(d); d = utc.date(byAdding: .day, value: 1, to: d)! }
        return out
    }

    /// The instant of a local wall-clock time in `calendar`'s zone (always Gregorian Y/M/D).
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int,
                    in calendar: Calendar) -> Date {
        let c = Self.gregorian(calendar.timeZone)
        return c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// `at` in 2026.
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, in calendar: Calendar) -> Date {
        at(2026, month, day, hour, minute, in: calendar)
    }

    private func habit(_ schedule: HabitSchedule = .daily, timesPerWeek: Int = 7, activeDays: Int = 127,
                       created: Date, archived: Bool = false, group: UUID? = nil) -> Habit {
        let h = Habit(name: "Habit")
        h.schedule = schedule
        h.timesPerWeek = timesPerWeek
        h.activeDaysMask = activeDays
        h.createdAt = created
        h.isArchived = archived
        h.groupId = group
        context.insert(h)
        return h
    }

    private func checkIn(_ h: Habit, on dates: [Date]) {
        for d in dates { h.records.append(HabitRecord(date: d)) }
    }

    /// Stats as StatsCache builds them, for the day `today` (a day-key, so no instant is ever
    /// re-read as a key).
    private func stats(_ h: Habit, today: Date, calendar: Calendar? = nil) -> HabitStats {
        HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context),
                   calendar: calendar ?? utc, today: today)
    }

    private func review(_ habits: [Habit], today: Date, week: Math.WeekRange,
                        groups: [UUID] = []) -> Math.Review {
        Math.review(of: habits.map { Math.HabitInput(habit: $0, stats: stats($0, today: today)) },
                    week: week, groupOrder: groups)
    }

    private func week(of dayKey: Date) -> Math.WeekRange {
        Math.weekRange(containing: dayKey, in: utc)
    }

    /// Monday to Friday (bits 1…5).
    private let weekdays = 0b011_1110

    // MARK: - Weeks

    func testSundayLastMinuteAndMondayMidnight() {
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let sunday = Math.weekRange(containing: at(6, 7, 23, 59, in: calendar), in: calendar)
            XCTAssertEqual(sunday.monday, key(6, 1), "\(zone): Sunday 23:59 is in the week of Monday 1 June")
            XCTAssertEqual(sunday.sunday, key(6, 7), zone)
            XCTAssertEqual(sunday.days, keys(key(6, 1), through: key(6, 7)), zone)
            let monday = Math.weekRange(containing: at(6, 8, 0, 0, in: calendar), in: calendar)
            XCTAssertEqual(monday.monday, key(6, 8), "\(zone): Monday 00:00 starts the next week")
            XCTAssertEqual(monday, sunday.next, zone)
            XCTAssertEqual(monday.previous, sunday, zone)
            XCTAssertTrue(monday.contains(key(6, 14)), zone)
            XCTAssertFalse(monday.contains(key(6, 7)), zone)
        }
        // A day-key is kept as it is, in every zone: never re-read as a local instant.
        for calendar in zones {
            XCTAssertEqual(Math.weekRange(containing: key(6, 7), in: calendar).monday, key(6, 1))
            XCTAssertEqual(Math.weekRange(containing: key(6, 8), in: calendar).monday, key(6, 8))
        }
    }

    func testTheDSTWeeks() {
        // 2026-11-01: Los Angeles falls back at 02:00 (a 25-hour Sunday).
        XCTAssertEqual(Math.weekRange(containing: at(11, 1, 1, 30, in: la), in: la).monday, key(10, 26))
        XCTAssertEqual(Math.weekRange(containing: at(11, 1, 23, 59, in: la), in: la).monday, key(10, 26))
        XCTAssertEqual(Math.weekRange(containing: at(11, 2, 0, 0, in: la), in: la).monday, key(11, 2))
        XCTAssertEqual(Math.weekRange(containing: at(11, 1, 23, 59, in: la), in: la).sunday, key(11, 1))
        // 2027-03-14: it springs forward at 02:00 (a 23-hour Sunday).
        XCTAssertEqual(Math.weekRange(containing: at(2027, 3, 14, 3, 30, in: la), in: la).monday, key(2027, 3, 8))
        XCTAssertEqual(Math.weekRange(containing: at(2027, 3, 14, 23, 59, in: la), in: la).monday, key(2027, 3, 8))
        XCTAssertEqual(Math.weekRange(containing: at(2027, 3, 15, 0, 0, in: la), in: la).monday, key(2027, 3, 15))
        // The opening week across them.
        XCTAssertEqual(Math.openingWeek(now: at(10, 28, 23, 59, in: la), calendar: la).week.monday, key(10, 19))
        XCTAssertEqual(Math.openingWeek(now: at(10, 29, 0, 0, in: la), calendar: la).week.monday, key(10, 26))
        XCTAssertEqual(Math.openingWeek(now: at(11, 2, 0, 0, in: la), calendar: la).week.monday, key(10, 26))
        XCTAssertEqual(Math.openingWeek(now: at(2027, 3, 10, 23, 59, in: la), calendar: la).week.monday, key(2027, 3, 1))
        XCTAssertEqual(Math.openingWeek(now: at(2027, 3, 11, 0, 0, in: la), calendar: la).week.monday, key(2027, 3, 8))
        // And in the process's own zone (Tokyo has no DST; Los Angeles under TEST_RUNNER_TZ).
        XCTAssertEqual(Math.weekRange(containing: at(11, 1, 23, 59, in: local), in: local).monday, key(10, 26))
        XCTAssertEqual(Math.weekRange(containing: at(2027, 3, 15, 0, 0, in: local), in: local).monday, key(2027, 3, 15))
    }

    func testTheJapaneseCalendar() {
        var japanese = Calendar(identifier: .japanese)
        japanese.locale = Locale(identifier: "ja_JP@calendar=japanese")
        japanese.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // Reiwa 8 is 2026: the weeks are Gregorian day-keys, never year 8.
        let sunday = Math.weekRange(containing: at(6, 7, 23, 59, in: japanese), in: japanese)
        XCTAssertEqual(sunday.monday, key(6, 1))
        XCTAssertEqual(Math.weekRange(containing: at(6, 8, 0, 0, in: japanese), in: japanese).monday, key(6, 8))
        XCTAssertEqual(Math.openingWeek(now: at(6, 10, 23, 59, in: japanese), calendar: japanese),
                       Math.OpeningWeek(week: sunday, relation: .lastWeek))
        XCTAssertEqual(Math.openingWeek(now: at(6, 11, 0, 0, in: japanese), calendar: japanese).relation, .thisWeek)

        // The same review from stats keyed with the Japanese calendar.
        let h = habit(created: key(5, 1))
        checkIn(h, on: keys(key(5, 25), through: key(6, 7)))
        let a = HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context),
                           calendar: japanese, today: at(6, 9, 12, 0, in: japanese))
        XCTAssertEqual(a.today, key(6, 9))
        let r = Math.review(of: [Math.HabitInput(stats: a)], week: sunday)
        XCTAssertEqual(r.rows.map(\.rate), [1])
        XCTAssertEqual(r.changePoints, 0)
        // A specific-days habit's weekday is the real one under it (Monday/Wednesday/Friday).
        let mwf = habit(.specificDays, activeDays: (1 << 1) | (1 << 3) | (1 << 5), created: key(5, 1))
        checkIn(mwf, on: [key(6, 1), key(6, 3), key(6, 5)])
        let b = HabitStats(habit: mwf, liveRecordIDs: HabitStats.liveRecordIDs(of: [mwf], in: context),
                           calendar: japanese, today: at(6, 9, 12, 0, in: japanese))
        XCTAssertEqual(b.countedRate(ofWeekStarting: sunday.monday), 1)
    }

    // MARK: - The opening week (D8)

    func testWednesdayLastMinuteAndThursdayMidnight() {
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let lastWeek = Math.WeekRange(containingDay: HabitStats.dayNumber(ofKey: key(6, 1)))
            let monday = Math.openingWeek(now: at(6, 8, 0, 0, in: calendar), calendar: calendar)
            XCTAssertEqual(monday, Math.OpeningWeek(week: lastWeek, relation: .lastWeek), "\(zone): Monday opens on last week")
            XCTAssertTrue(monday.isFinished, zone)
            let wednesday = Math.openingWeek(now: at(6, 10, 23, 59, in: calendar), calendar: calendar)
            XCTAssertEqual(wednesday.week, lastWeek, "\(zone): Wednesday 23:59 still opens on last week")
            XCTAssertEqual(wednesday.relation, .lastWeek, zone)
            let thursday = Math.openingWeek(now: at(6, 11, 0, 0, in: calendar), calendar: calendar)
            XCTAssertEqual(thursday.week, lastWeek.next, "\(zone): Thursday 00:00 opens on this week so far")
            XCTAssertEqual(thursday.relation, .thisWeek, zone)
            XCTAssertFalse(thursday.isFinished, zone)
            let sunday = Math.openingWeek(now: at(6, 14, 23, 59, in: calendar), calendar: calendar)
            XCTAssertEqual(sunday.week, lastWeek.next, zone)
            XCTAssertEqual(Math.openingWeek(now: at(6, 15, 0, 0, in: calendar), calendar: calendar).week,
                           lastWeek.next, "\(zone): the next Monday opens on the week just over")
        }
        XCTAssertEqual(Math.daysBeforeThisWeekOpens, 4)
    }

    func testARequestedWeekOpensOnThatWeek() {
        let now = at(6, 9, 10, 0, in: local)   // Tuesday 9 June
        let thisWeek = Math.weekRange(containing: key(6, 8), in: utc)
        XCTAssertEqual(Math.openingWeek(now: now, calendar: local, requested: key(6, 3)),
                       Math.OpeningWeek(week: thisWeek.previous, relation: .lastWeek))
        XCTAssertEqual(Math.openingWeek(now: now, calendar: local, requested: key(5, 20)),
                       Math.OpeningWeek(week: Math.weekRange(containing: key(5, 18), in: utc), relation: .earlier))
        // This week asked for on a Tuesday opens on it (not over).
        XCTAssertEqual(Math.openingWeek(now: now, calendar: local, requested: key(6, 8)),
                       Math.OpeningWeek(week: thisWeek, relation: .thisWeek))
        // A week after this one is never opened.
        XCTAssertEqual(Math.openingWeek(now: now, calendar: local, requested: key(7, 1)).week, thisWeek)
    }

    // MARK: - Change and highlights (D8)

    func testATuesdayOneOfOneAgainstSixtyPercentGivesNoHighlight() {
        // Monday to Friday: last week 3 of 5 (60 %); this week Monday done, Tuesday not yet.
        let h = habit(.specificDays, activeDays: weekdays, created: key(5, 1))
        checkIn(h, on: [key(6, 1), key(6, 3), key(6, 5), key(6, 8)])
        let thisWeek = week(of: key(6, 8))
        let tuesday = review([h], today: key(6, 9), week: thisWeek)
        XCTAssertEqual(tuesday.rows.first?.rate, 1, "1 of 1 counted: 100 %")
        XCTAssertEqual(tuesday.rows.first?.previousRate, 0.6)
        XCTAssertEqual(tuesday.rows.first?.countsChange, false)
        XCTAssertNil(tuesday.rows.first?.changePoints)
        XCTAssertNil(tuesday.changePoints, "no change line: it would read +40")
        XCTAssertNil(tuesday.mostImproved)
        XCTAssertFalse(tuesday.isFinished)

        // Wednesday after its check-in: 3 counted days, still nothing.
        checkIn(h, on: [key(6, 9), key(6, 10)])
        XCTAssertNil(review([h], today: key(6, 10), week: thisWeek).changePoints)
        // Thursday before its check-in: Monday to Wednesday counted, 3 days: nothing yet.
        XCTAssertNil(review([h], today: key(6, 11), week: thisWeek).changePoints)
        // Thursday after it: 4 counted days, 4 of 4 against 3 of 5.
        checkIn(h, on: [key(6, 11)])
        let thursday = review([h], today: key(6, 11), week: thisWeek)
        XCTAssertEqual(thursday.changePoints, 40)
        XCTAssertEqual(thursday.mostImproved, 0)
        XCTAssertFalse(thursday.isFinished, "labelled so far")
        // The finished week always counts.
        let after = review([h], today: key(6, 15), week: thisWeek)
        XCTAssertTrue(after.isFinished)
        XCTAssertEqual(after.rows.first?.countsChange, true)
    }

    func testAHabitAtEightyPercentOrMoreIsNeverSlipped() {
        // A 90 % week cannot be made from one week of one habit (at most 7 days are due), so the
        // two nearest: 6 of 7 (85 %) after 7 of 7, and 4 of 5 (80 %, the ceiling) after 5 of 5.
        let daily = habit(created: key(5, 1))
        checkIn(daily, on: keys(key(6, 1), through: key(6, 7)) + keys(key(6, 8), through: key(6, 13)))
        let five = habit(.specificDays, activeDays: weekdays, created: key(5, 1))
        checkIn(five, on: keys(key(6, 1), through: key(6, 5)) + keys(key(6, 8), through: key(6, 11)))
        let r = review([daily, five], today: key(6, 15), week: week(of: key(6, 8)))
        XCTAssertEqual(r.rows.map(\.changePoints), [-15, -20])
        XCTAssertNil(r.slipped, "85 % and 80 % this week: never Slipped")
        XCTAssertEqual(r.changePoints, -18, "the change line still says it (−17.5 rounded)")

        // Below the ceiling, the larger drop is Slipped.
        let low = habit(created: key(5, 1))
        checkIn(low, on: keys(key(6, 1), through: key(6, 7)) + keys(key(6, 8), through: key(6, 12)))
        let withLow = review([daily, five, low], today: key(6, 15), week: week(of: key(6, 8)))
        XCTAssertEqual(withLow.rows[2].changePoints, -29, "5 of 7 (71 %) after 7 of 7")
        XCTAssertEqual(withLow.slipped, 2)
        XCTAssertNil(withLow.mostImproved)
    }

    func testHighlightsNeedTenPointsAndTheLargestWins() {
        // Created on Wednesday of the week before: 4 of 5 (80 %), then 6 of 7 (85 %): +5.
        let small = habit(created: key(6, 3))
        checkIn(small, on: keys(key(6, 3), through: key(6, 6)) + keys(key(6, 8), through: key(6, 13)))
        // Monday to Friday: 3 of 5, then 4 of 5 (+20); and 1 of 5, then 4 of 5 (+60).
        let twenty = habit(.specificDays, activeDays: weekdays, created: key(5, 1))
        checkIn(twenty, on: [key(6, 1), key(6, 2), key(6, 3)] + keys(key(6, 8), through: key(6, 11)))
        let sixty = habit(.specificDays, activeDays: weekdays, created: key(5, 1))
        checkIn(sixty, on: [key(6, 1)] + keys(key(6, 8), through: key(6, 11)))
        let thisWeek = week(of: key(6, 8))

        let onlySmall = review([small], today: key(6, 15), week: thisWeek)
        XCTAssertEqual(onlySmall.changePoints, 5, "a change line")
        XCTAssertNil(onlySmall.mostImproved, "under 10 points: no highlight")

        let all = review([small, twenty, sixty], today: key(6, 15), week: thisWeek)
        XCTAssertEqual(all.rows.map(\.changePoints), [5, 20, 60])
        XCTAssertEqual(all.mostImproved, 2, "the largest rise")
        XCTAssertEqual(all.changePoints, 28, "(5 + 20 + 60) ÷ 3, rounded")
        XCTAssertNil(all.slipped)
        // A tie goes to the habit first in the caller's order.
        let tie = habit(.specificDays, activeDays: weekdays, created: key(5, 1))
        checkIn(tie, on: [key(6, 1), key(6, 2), key(6, 3)] + keys(key(6, 8), through: key(6, 11)))
        XCTAssertEqual(review([small, tie, twenty], today: key(6, 15), week: thisWeek).mostImproved, 1)
    }

    func testALevelWeekAndTheOverallRate() {
        let a = habit(created: key(5, 1)), b = habit(created: key(5, 1))
        checkIn(a, on: keys(key(6, 1), through: key(6, 7)) + keys(key(6, 8), through: key(6, 14)))
        checkIn(b, on: keys(key(6, 1), through: key(6, 4)) + keys(key(6, 8), through: key(6, 11)))
        let r = review([a, b], today: key(6, 15), week: week(of: key(6, 8)))
        XCTAssertEqual(r.changePoints, 0, "Level with the previous week")
        XCTAssertEqual(r.overall!, (1 + 4.0 / 7) / 2, accuracy: 1e-12)
        XCTAssertNil(r.mostImproved)
        XCTAssertNil(r.slipped)
    }

    func testAHabitCreatedMidWeek() {
        // Created on Wednesday 3 June, done Wednesday to Friday; Saturday before its check-in.
        let h = habit(created: key(6, 3).addingTimeInterval(9 * 3600))
        checkIn(h, on: [key(6, 3), key(6, 4), key(6, 5)])
        let thisWeek = week(of: key(6, 1))
        let saturday = review([h], today: key(6, 6), week: thisWeek)
        let row = try! XCTUnwrap(saturday.rows.first)
        XCTAssertEqual(row.rate, 1)
        XCTAssertNil(row.previousRate, "it did not exist last week")
        XCTAssertFalse(row.endsBeforeStart)
        XCTAssertFalse(row.countsChange, "Wednesday to Friday: 3 counted days")
        XCTAssertNil(saturday.changePoints)
        // The week before it ended before its start: "Not started", never a missed week.
        let before = review([h], today: key(6, 6), week: thisWeek.previous).rows[0]
        XCTAssertTrue(before.endsBeforeStart)
        XCTAssertNil(before.rate)
        XCTAssertEqual(stats(h, today: key(6, 6)).countedDayCount(ofWeekStarting: thisWeek.monday), 3)
        // Its second week compares with its first (3 of 5 days of it, as its rate counts them).
        checkIn(h, on: keys(key(6, 8), through: key(6, 14)))
        let next = review([h], today: key(6, 15), week: thisWeek.next)
        XCTAssertEqual(next.rows[0].previousRate, 0.6, "Wednesday to Sunday, 3 of 5")
        XCTAssertEqual(next.changePoints, 40)
    }

    func testArchivedHabitsAreLeftOut() {
        let kept = habit(created: key(5, 1))
        checkIn(kept, on: keys(key(6, 1), through: key(6, 14)))
        let archived = habit(created: key(5, 1), archived: true)
        checkIn(archived, on: keys(key(6, 1), through: key(6, 7)))
        let r = review([archived, kept], today: key(6, 15), week: week(of: key(6, 8)))
        XCTAssertEqual(r.rows.map(\.index), [1], "only the habit not archived, by its input position")
        XCTAssertNil(r.slipped, "the archived habit's 100 → 0 is not a slip")
        XCTAssertEqual(r.overall, 1)
        XCTAssertEqual(r.sections.map(\.members), [[1]])
        // Never at risk either.
        let s = stats(archived, today: key(6, 15))
        XCTAssertFalse(Math.isAtRisk(s, isArchived: true, now: at(6, 15, 23, 0, in: local), calendar: local,
                                     eveningTime: .defaultEvening))
        XCTAssertFalse(Math.isAtRisk(archived, stats: s, now: at(6, 15, 23, 0, in: local), calendar: local,
                                     dailyReminder: nil))
    }

    /// W6 review, finding 1: the previous week needs 4 counted days too. A habit created on Sunday
    /// 7 June and missed that day (0 % over 1 day), then done all week, read "+100 points, Most
    /// improved". Left out of the mean change as well, and since it has a rate the ring counts,
    /// there is no change line beside a level habit either (pre-freeze review A3).
    func testAOneDayPreviousWeekGivesNoChangeAndNoHighlight() {
        let sunday = habit(created: key(6, 7))
        checkIn(sunday, on: keys(key(6, 8), through: key(6, 14)))
        let level = habit(created: key(5, 1))
        checkIn(level, on: keys(key(6, 1), through: key(6, 5)) + keys(key(6, 8), through: key(6, 12)))
        let thisWeek = week(of: key(6, 8))

        let alone = review([sunday], today: key(6, 15), week: thisWeek)
        XCTAssertEqual(alone.rows[0].rate, 1)
        XCTAssertEqual(alone.rows[0].previousRate, 0, "Sunday alone, missed")
        XCTAssertFalse(alone.rows[0].countsChange)
        XCTAssertNil(alone.rows[0].changePoints)
        XCTAssertNil(alone.changePoints, "no change line")
        XCTAssertNil(alone.mostImproved)

        let both = review([sunday, level], today: key(6, 15), week: thisWeek)
        XCTAssertEqual(both.rows.map(\.changePoints), [nil, 0])
        XCTAssertNil(both.changePoints, "the ring counts the 100 % habit the line would leave out (A3)")
        XCTAssertNil(both.mostImproved)

        // The edge: a first week of Thursday to Sunday (4 counted days) is compared; Friday to
        // Sunday (3) is not.
        let thursday = habit(created: key(6, 4))
        checkIn(thursday, on: [key(6, 4)] + keys(key(6, 8), through: key(6, 14)))
        let friday = habit(created: key(6, 5))
        checkIn(friday, on: [key(6, 5)] + keys(key(6, 8), through: key(6, 14)))
        let edge = review([thursday, friday], today: key(6, 15), week: thisWeek)
        XCTAssertEqual(edge.rows.map(\.changePoints), [75, nil], "1 of 4 (25 %) → 100 %; 1 of 3 is not compared")
        XCTAssertEqual(edge.mostImproved, 0)
    }

    /// W6 review, finding 2: a times-per-week habit is compared only once its week is over. On
    /// Thursday one check-in reads 100 % (nothing is owed yet of 3 a week), so 2 of 3 last week
    /// would have made it "Most improved". Its row still shows; a daily habit beside it is compared.
    func testATimesPerWeekHabitWaitsForItsWeekToEnd() {
        let tpw = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
        checkIn(tpw, on: [key(6, 2), key(6, 4), key(6, 11)])
        let daily = habit(created: key(5, 1))
        checkIn(daily, on: keys(key(6, 1), through: key(6, 4)) + keys(key(6, 8), through: key(6, 11)))
        let thisWeek = week(of: key(6, 8))

        let thursday = review([tpw, daily], today: key(6, 11), week: thisWeek)
        XCTAssertEqual(thursday.rows.count, 2, "its row still shows")
        XCTAssertEqual(thursday.rows[0].rate, 1, "1 check-in, nothing owed yet")
        XCTAssertEqual(thursday.rows[0].previousRate.map(StatsInsights.percent), 66)
        XCTAssertFalse(thursday.rows[0].countsChange)
        XCTAssertNil(thursday.rows[0].changePoints)
        XCTAssertEqual(thursday.rows[1].changePoints, 43, "4 of 4 against 4 of 7")
        XCTAssertNil(thursday.changePoints, "the times-per-week habit is in the ring, not compared: no line (A3)")
        XCTAssertEqual(thursday.mostImproved, 1, "never the times-per-week habit")

        // Alone, on Thursday: nothing to say.
        let alone = review([tpw], today: key(6, 11), week: thisWeek)
        XCTAssertNil(alone.changePoints)
        XCTAssertNil(alone.mostImproved)

        // Once the week is over: 1 of 3 (33 %) against 2 of 3 (66 %).
        let after = review([tpw], today: key(6, 15), week: thisWeek)
        XCTAssertTrue(after.rows[0].countsChange)
        XCTAssertEqual(after.rows[0].changePoints, -33)
        XCTAssertEqual(after.slipped, 0)
    }

    /// W6 review, finding 4: when nothing existed last week (every habit started after it), a
    /// review asked for with no week opens on this week "so far", Monday to Wednesday too. One
    /// habit from last week keeps last week; a requested week is always kept.
    func testABrandNewUserOpensOnThisWeek() {
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let thisWeek = Math.weekRange(containing: key(6, 8), in: utc)
            let tuesday = at(6, 9, 10, 0, in: calendar)
            XCTAssertEqual(Math.openingWeek(now: tuesday, calendar: calendar, earliestStart: key(6, 8)),
                           Math.OpeningWeek(week: thisWeek, relation: .thisWeek), "\(zone): all new this Monday")
            XCTAssertEqual(Math.openingWeek(now: at(6, 8, 0, 0, in: calendar), calendar: calendar,
                                            earliestStart: key(6, 8)).relation, .thisWeek, zone)
            XCTAssertEqual(Math.openingWeek(now: tuesday, calendar: calendar, earliestStart: key(6, 7)).relation,
                           .lastWeek, "\(zone): a habit started last Sunday")
            XCTAssertEqual(Math.openingWeek(now: tuesday, calendar: calendar, earliestStart: nil).relation,
                           .lastWeek, "\(zone): no habit, or unknown")
            XCTAssertEqual(Math.openingWeek(now: tuesday, calendar: calendar, requested: key(6, 1),
                                            earliestStart: key(6, 8)).relation,
                           .lastWeek, "\(zone): a requested week is kept")
            XCTAssertEqual(Math.openingWeek(now: at(6, 11, 9, 0, in: calendar), calendar: calendar,
                                            earliestStart: key(5, 1)).relation, .thisWeek, zone)
        }
        // The rows of that week: Monday done, Tuesday not yet: 1 counted day, no change.
        let new = habit(created: key(6, 8))
        checkIn(new, on: [key(6, 8)])
        let r = review([new], today: key(6, 9), week: week(of: key(6, 8)))
        XCTAssertEqual(r.rows[0].rate, 1)
        XCTAssertFalse(r.rows[0].endsBeforeStart)
        XCTAssertNil(r.changePoints)
        XCTAssertNil(r.mostImproved)
    }

    /// W6 review, finding 5: the review's `today` is `now`'s local date, as `openingWeek` reads it.
    /// Sunday 7 June 17:00 PDT is exactly 2026-06-08 00:00 UTC, which `HabitStats.dayNumber(of:)`
    /// takes for Monday's stored day-key.
    func testTodayIsTheLocalDateEvenAtAnExactUTCMidnight() {
        let edge = key(6, 8)   // the instant 2026-06-08T00:00:00Z
        XCTAssertEqual(Math.today(now: edge, calendar: la), key(6, 7), "Sunday in Los Angeles")
        XCTAssertEqual(Math.today(now: edge, calendar: tokyo), key(6, 8), "Monday 09:00 in Tokyo")
        XCTAssertEqual(HabitStats.dayNumber(of: edge, in: la), HabitStats.dayNumber(ofKey: key(6, 8)),
                       "the instant itself reads as Monday's day-key: why the review keys it first")

        let opening = Math.openingWeek(now: edge, calendar: la)
        XCTAssertEqual(opening.relation, .thisWeek)
        XCTAssertEqual(opening.week, week(of: key(6, 1)))
        let h = habit(created: key(5, 1))
        checkIn(h, on: keys(key(6, 1), through: key(6, 6)))
        let s = HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context),
                           calendar: la, today: Math.today(now: edge, calendar: la))
        XCTAssertEqual(s.today, key(6, 7))
        let r = Math.review(of: [Math.HabitInput(habit: h, stats: s)], week: opening.week)
        XCTAssertFalse(r.isFinished, "Sunday: so far, as the header says")
        XCTAssertEqual(r.rows[0].rate, 1, "Sunday not done yet is not a miss")
    }

    /// Pre-freeze review A3: the change line speaks only for the ring's own rows. Last week
    /// (06-08 to 06-14) on Monday 06-15: Up went 3 of 7 (42 %) → 7 of 7 (+58), and New, created
    /// Thursday 06-11 and never done, is 0 % with nothing to compare. The ring is (100 + 0) ÷ 2 =
    /// 50 %, and the line said "+58 points". Now: no line; Up is still "Most improved". Once New has a
    /// comparable week, the line is back.
    func testTheChangeLineNeedsEveryRowTheRingCounts() {
        let up = habit(created: key(5, 1))
        checkIn(up, on: [key(6, 1), key(6, 3), key(6, 5)] + keys(key(6, 8), through: key(6, 14)))
        let new = habit(created: key(6, 11))
        let lastWeek = week(of: key(6, 8))

        let r = review([up, new], today: key(6, 15), week: lastWeek)
        XCTAssertEqual(r.rows.map(\.rate), [1, 0])
        XCTAssertEqual(r.rows.map(\.changePoints), [58, nil])
        XCTAssertEqual(r.overall, 0.5)
        XCTAssertNil(r.changePoints, "a +58 line over a 50 % ring")
        XCTAssertEqual(r.mostImproved, 0, "the highlight names one habit, and stays")
        XCTAssertEqual(review([up], today: key(6, 15), week: lastWeek).changePoints, 58, "alone, the same rows")

        // A row with no rate (not started) is in neither, so it does not hide the line.
        let later = habit(created: key(6, 20))
        XCTAssertEqual(review([up, later], today: key(6, 22), week: lastWeek).changePoints, 58)

        checkIn(new, on: keys(key(6, 15), through: key(6, 21)))
        checkIn(up, on: keys(key(6, 15), through: key(6, 21)))
        let next = review([up, new], today: key(6, 22), week: lastWeek.next)
        XCTAssertEqual(next.rows.map(\.changePoints), [0, 100])
        XCTAssertEqual(next.changePoints, 50)
    }

    /// RELEASE-1.5.2.md S3.3: a habit that counted last week but has no rate yet this week has left
    /// the ring's average, so a change line of the others would not explain the ring. Thursday
    /// 06-11: Fridays Only was missed on 06-05 (0 %) and is not due before tomorrow; Daily went 4 of 7
    /// → 4 of 4. Last week's ring was (57 + 0) ÷ 2, this week's is 100 %, and the line said +43.
    func testAHabitThatLeftTheRingHidesTheChangeLine() {
        let daily = habit(created: key(5, 1))
        checkIn(daily, on: keys(key(6, 1), through: key(6, 4)) + keys(key(6, 8), through: key(6, 11)))
        let friday = habit(.specificDays, activeDays: 1 << 5, created: key(5, 1))
        let thisWeek = week(of: key(6, 8))

        let thursday = review([daily, friday], today: key(6, 11), week: thisWeek)
        XCTAssertEqual(thursday.rows.map(\.rate), [1, nil])
        XCTAssertEqual(thursday.rows[1].previousRate, 0, "it was in last week's ring")
        XCTAssertEqual(thursday.rows.map(\.changePoints), [43, nil])
        XCTAssertNil(thursday.changePoints, "the ring lost a habit the line leaves out")
        XCTAssertEqual(thursday.mostImproved, 0, "the highlight names one habit, and stays")

        // A row that was in neither ring still does not hide it.
        let later = habit(created: key(6, 20))
        XCTAssertEqual(review([daily, later], today: key(6, 11), week: thisWeek).changePoints, 43)
    }

    /// Pre-freeze review A6, Monday to Wednesday: a Mon/Wed/Fri habit created Saturday 06-06 had
    /// nothing due last week (no ring, one dash row), while Monday 06-08's check-in counts this
    /// week. The review opens on this week, "so far". Before the check-in neither week has
    /// anything: last week, as before. A requested week is kept.
    func testTheReviewOpensOnThisWeekWhenLastWeekHasNothingToCount() {
        let mwf = habit(.specificDays, activeDays: (1 << 1) | (1 << 3) | (1 << 5), created: key(6, 6))
        func opened(_ now: Date, in calendar: Calendar, requested: Date? = nil) -> (Math.OpeningWeek, Math.Review) {
            let s = stats(mwf, today: Math.today(now: now, calendar: calendar), calendar: calendar)
            let r = Math.openingReview(of: [Math.HabitInput(habit: mwf, stats: s)], now: now, calendar: calendar,
                                       requested: requested)
            return (r.opening, r.review)
        }
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let before = opened(at(6, 8, 9, 0, in: calendar), in: calendar)
            XCTAssertEqual(before.0.relation, .lastWeek, "\(zone): nothing anywhere yet")
            XCTAssertNil(before.1.overall, zone)
        }
        checkIn(mwf, on: [key(6, 8)])
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            for now in [at(6, 8, 20, 0, in: calendar), at(6, 10, 23, 59, in: calendar)] {
                let (opening, review) = opened(now, in: calendar)
                XCTAssertEqual(opening, Math.OpeningWeek(week: week(of: key(6, 8)), relation: .thisWeek), "\(zone) \(now)")
                XCTAssertEqual(review.week, opening.week, zone)
                XCTAssertNotNil(review.overall, zone)
            }
            let asked = opened(at(6, 9, 9, 0, in: calendar), in: calendar, requested: key(6, 1))
            XCTAssertEqual(asked.0.relation, .lastWeek, "\(zone): a requested week is kept")
            XCTAssertNil(asked.1.overall, zone)
        }
    }

    /// Pre-freeze review A6, Thursday to Sunday: 3 times a week, met last week, nothing yet this
    /// week. Thursday morning nothing is owed yet (three days left for three), so this week has no
    /// rate: the review opens on last week. Once this week owes something (Friday), this week.
    func testTheReviewOpensOnLastWeekWhenThisWeekHasNothingToCount() {
        let tpw = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
        checkIn(tpw, on: [key(6, 1), key(6, 3), key(6, 5)])
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            func opened(_ now: Date) -> (opening: Math.OpeningWeek, review: Math.Review) {
                let s = stats(tpw, today: Math.today(now: now, calendar: calendar), calendar: calendar)
                return Math.openingReview(of: [Math.HabitInput(habit: tpw, stats: s)], now: now, calendar: calendar)
            }
            let thursday = opened(at(6, 11, 9, 0, in: calendar))
            XCTAssertEqual(thursday.opening, Math.OpeningWeek(week: week(of: key(6, 1)), relation: .lastWeek), zone)
            XCTAssertEqual(thursday.review.overall, 1, zone)
            XCTAssertTrue(thursday.review.isFinished, zone)
            let saturday = opened(at(6, 13, 9, 0, in: calendar))
            XCTAssertEqual(saturday.opening.relation, .thisWeek, "\(zone): Friday's miss is owed now")
            XCTAssertEqual(saturday.review.overall, 0, zone)
        }
    }

    func testAnEmptyReview() {
        let r = Math.review(of: [], week: week(of: key(6, 8)))
        XCTAssertEqual(r.rows, [])
        XCTAssertNil(r.overall)
        XCTAssertNil(r.changePoints)
        XCTAssertEqual(r.sections, [])
    }

    // MARK: - Group sections

    func testGroupSectionRates() {
        let morning = UUID(), evening = UUID(), empty = UUID(), gone = UUID()
        let a = habit(created: key(5, 1), group: evening)
        let b = habit(created: key(5, 1), group: morning)
        let c = habit(created: key(5, 1), group: evening)
        let d = habit(created: key(5, 1))
        let e = habit(created: key(5, 1), group: gone)
        let late = habit(created: key(6, 20), group: morning)   // nothing to count that week
        checkIn(a, on: keys(key(6, 8), through: key(6, 14)))                     // 100 %
        checkIn(b, on: keys(key(6, 8), through: key(6, 10)))                     // 3 of 7
        checkIn(c, on: keys(key(6, 8), through: key(6, 11)))                     // 4 of 7
        checkIn(d, on: [key(6, 8)])                                              // 1 of 7
        let r = review([a, b, c, d, e, late], today: key(6, 22), week: week(of: key(6, 8)),
                       groups: [morning, evening, empty])
        XCTAssertEqual(r.sections.map(\.groupID), [morning, evening, nil], "group order, empty left out, Ungrouped last")
        XCTAssertEqual(r.sections.map(\.members), [[1, 5], [0, 2], [3, 4]], "a missing group is Ungrouped")
        XCTAssertEqual(r.sections[0].rate!, 3.0 / 7, accuracy: 1e-12, "a member with nothing to count is left out")
        XCTAssertEqual(r.sections[1].rate!, (1 + 4.0 / 7) / 2, accuracy: 1e-12)
        XCTAssertEqual(r.sections[2].rate!, (1.0 / 7) / 2, accuracy: 1e-12)

        // No groups: one section of every row.
        let flat = review([a, b], today: key(6, 22), week: week(of: key(6, 8)))
        XCTAssertEqual(flat.sections, [Math.Section(groupID: nil, members: [0, 1], rate: flat.overall)])
    }

    // MARK: - Strength (D9's numbers)

    func testStrengthOnADayAndItsWeeklyChange() {
        let h = habit(created: key(5, 4))
        checkIn(h, on: keys(key(5, 4), through: key(6, 14)))
        let s = stats(h, today: key(6, 15))
        let lastWeek = week(of: key(6, 8))
        let end = s.strength(on: key(6, 14)), before = s.strength(on: key(6, 7))
        XCTAssertGreaterThan(end, before)
        XCTAssertEqual(s.strengthChange(ofWeekStarting: lastWeek.monday)!, end - before, accuracy: 1e-15)
        XCTAssertEqual(Math.strengthChangePoints(of: s, week: lastWeek),
                       HabitScore.displayValue(end) - HabitScore.displayValue(before))
        XCTAssertEqual(s.strength(on: key(6, 14)), s.strengthSeries.score(on: key(6, 14)))
        // Today not done yet: the latest score holds, and this week reads it.
        XCTAssertEqual(s.strength(on: key(6, 15)), s.strength)
        XCTAssertEqual(s.strengthChange(ofWeekStarting: key(6, 15))!, s.strength - end, accuracy: 1e-15)
        // Before the start: 0, and no change for a week that ended before it.
        XCTAssertEqual(s.strength(on: key(5, 1)), 0)
        XCTAssertNil(s.strengthChange(ofWeekStarting: key(4, 27)))
        XCTAssertNil(Math.strengthChangePoints(of: s, week: week(of: key(4, 27))))
        // Its first week gains everything it has.
        XCTAssertEqual(s.strengthChange(ofWeekStarting: key(5, 4))!, s.strength(on: key(5, 10)), accuracy: 1e-15)
        // A week after today has none.
        XCTAssertNil(s.strengthChange(ofWeekStarting: key(6, 22)))
    }

    // MARK: - The 12-week weekday tally (D7)

    func testTheTwelveWeekTallyBesideTheAllTimeOne() {
        // Daily since 2026-01-05 (a Monday), every Sunday missed until 22 March, every day since.
        let h = habit(created: key(1, 5))
        let all = keys(key(1, 5), through: key(6, 14))
        checkIn(h, on: all.filter { $0 >= key(3, 23) || HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)) != 1 })
        let s = stats(h, today: key(6, 15))   // Monday, not done: counted through Sunday 14 June
        XCTAssertEqual(HabitStats.recentWeekdayWeeks, 12)
        let recent = s.recentWeekdayTallies
        XCTAssertEqual(Set(recent.keys), Set(1...7))
        for weekday in 1...7 {
            XCTAssertEqual(recent[weekday], StatsInsights.WeekdayTally(done: 12, due: 12), "weekday \(weekday)")
        }
        XCTAssertEqual(s.weekdayTallies[1], StatsInsights.WeekdayTally(done: 12, due: 23), "all time keeps the misses")
        XCTAssertEqual(s.weekdayTallies(lastWeeks: 12), recent)
        XCTAssertEqual(s.weekdayTallies(lastWeeks: 20)[1], StatsInsights.WeekdayTally(done: 12, due: 20))
        // A habit younger than the window: the window is its whole life, as the all-time tally.
        let young = habit(created: key(5, 25))
        checkIn(young, on: keys(key(5, 25), through: key(6, 14)))
        let y = stats(young, today: key(6, 15))
        XCTAssertEqual(y.recentWeekdayTallies, y.weekdayTallies)
        XCTAssertEqual(y.recentWeekdayTallies[2], StatsInsights.WeekdayTally(done: 3, due: 3))
        // Times-per-week has no weekday schedule.
        let tpw = habit(.timesPerWeek, timesPerWeek: 3, created: key(1, 5))
        checkIn(tpw, on: [key(6, 1)])
        XCTAssertEqual(stats(tpw, today: key(6, 15)).recentWeekdayTallies, [:])
    }

    // MARK: - At risk (D10)

    func testTimesPerWeekAtRiskOnFridaySaturdaySundayAndMonday() {
        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            // 3 times a week, nothing done this week (1–7 June).
            let h = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
            func goal(_ today: Date, _ hour: Int = 9) -> Math.WeekGoal? {
                let comps = utc.dateComponents([.month, .day], from: today)
                return Math.weekGoal(of: stats(h, today: today), now: at(6, comps.day!, hour, 0, in: calendar),
                                     calendar: calendar)
            }
            XCTAssertEqual(goal(key(6, 4)), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 4, isAtRisk: false, owed: 3, isLastDay: false), "\(zone) Thursday")
            XCTAssertEqual(goal(key(6, 5)), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 3, isAtRisk: true, owed: 3, isLastDay: false), "\(zone) Friday")
            XCTAssertEqual(goal(key(6, 5), 0)?.isAtRisk, true, "\(zone): from Friday 00:00, whatever the hour")
            // Saturday with one done (Friday's): 2 more, 2 days left.
            checkIn(h, on: [key(6, 5)])
            XCTAssertEqual(goal(key(6, 6)), Math.WeekGoal(done: 1, goal: 3, remaining: 2, daysLeft: 2, isAtRisk: true, owed: 2, isLastDay: false), "\(zone) Saturday")
            // Sunday: done today, 1 more still owed and no day left: out of reach, so not at risk
            // (RELEASE-1.5.0.md D7, integrator's call 2026-11-27).
            checkIn(h, on: [key(6, 7)])
            XCTAssertEqual(goal(key(6, 7)), Math.WeekGoal(done: 2, goal: 3, remaining: 1, daysLeft: 0, isAtRisk: false, owed: 1, isLastDay: true), "\(zone) Sunday")
            XCTAssertEqual(goal(key(6, 7))?.isReachable, false, "\(zone) Sunday")
            // Monday: a new week, 3 more and 7 days.
            XCTAssertEqual(goal(key(6, 8)), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 7, isAtRisk: false, owed: 3, isLastDay: false), "\(zone) Monday")
            // Met: nothing remains, never at risk.
            checkIn(h, on: [key(6, 6)])
            XCTAssertEqual(goal(key(6, 7)), Math.WeekGoal(done: 3, goal: 3, remaining: 0, daysLeft: 0, isAtRisk: false, owed: 0, isLastDay: true), "\(zone) met")

            // 7 times a week is at risk from Monday: every day is owed.
            let every = habit(.timesPerWeek, timesPerWeek: 7, created: key(5, 1))
            let monday = Math.weekGoal(of: stats(every, today: key(6, 8)), now: at(6, 8, 0, 0, in: calendar), calendar: calendar)
            XCTAssertEqual(monday, Math.WeekGoal(done: 0, goal: 7, remaining: 7, daysLeft: 7, isAtRisk: true, owed: 7, isLastDay: false), "\(zone) 7× Monday")
            XCTAssertTrue(Math.isAtRisk(stats(every, today: key(6, 8)), isArchived: false, now: at(6, 8, 0, 0, in: calendar),
                                        calendar: calendar, eveningTime: .defaultEvening))
            // Only for times-per-week.
            XCTAssertNil(Math.weekGoal(of: stats(habit(created: key(5, 1)), today: key(6, 8)),
                                       now: at(6, 8, 9, 0, in: calendar), calendar: calendar))
        }
    }

    /// Integrator's call (2026-11-27, on RELEASE-1.5.0.md D7): at risk only while the goal can
    /// still be met and every day left is needed (owed == daysLeft). Once more is owed than days
    /// are left, no check-in saves the week: not at risk, and Today reads the plain count.
    func testATimesPerWeekGoalOutOfReachIsNotAtRisk() {
        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            let h = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
            func goal(_ day: Int, _ hour: Int = 12) -> Math.WeekGoal? {
                Math.weekGoal(of: stats(h, today: key(6, day)), now: at(6, day, hour, 0, in: calendar), calendar: calendar)
            }
            func risk(_ day: Int) -> Bool {
                Math.isAtRisk(stats(h, today: key(6, day)), isArchived: false, now: at(6, day, 12, 0, in: calendar),
                              calendar: calendar, eveningTime: .defaultEvening)
            }
            // Friday at 0 of 3: 3 owed, 3 days left — every day needed: at risk.
            XCTAssertEqual(goal(5), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 3, isAtRisk: true, owed: 3, isLastDay: false), zone)
            XCTAssertEqual(goal(5)?.isReachable, true, zone)
            // Saturday at 0 of 3: 3 owed, 2 days left — out of reach: not at risk.
            XCTAssertEqual(goal(6), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 2, isAtRisk: false, owed: 3, isLastDay: false),
                           "\(zone): Saturday 0/3 can no longer be met")
            XCTAssertEqual(goal(6)?.isReachable, false, zone)
            XCTAssertFalse(risk(6), zone)
            // Sunday at 1 of 3, not done today: 2 owed, 1 day left — out of reach.
            checkIn(h, on: [key(6, 2)])
            XCTAssertEqual(goal(7), Math.WeekGoal(done: 1, goal: 3, remaining: 2, daysLeft: 1, isAtRisk: false, owed: 2, isLastDay: true),
                           "\(zone): Sunday 1/3")
            XCTAssertFalse(risk(7), zone)
            // Sunday at 2 of 3, not done today: 1 owed, today left — at risk ("1 more · today").
            checkIn(h, on: [key(6, 4)])
            XCTAssertEqual(goal(7), Math.WeekGoal(done: 2, goal: 3, remaining: 1, daysLeft: 1, isAtRisk: true, owed: 1, isLastDay: true), zone)
            XCTAssertTrue(risk(7), zone)
            // Mid-week with a day to spare: reachable, not at risk.
            XCTAssertEqual(goal(4)?.isAtRisk, false, "\(zone): Thursday 2/3 done today, 1 owed, 3 days left")
            XCTAssertEqual(goal(4)?.isReachable, true, zone)
        }
        // The creation week's share: created on Thursday (owes 2), Sunday with none done — out of
        // reach of its share too.
        let thursday = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 4).addingTimeInterval(10 * 3600))
        let sunday = Math.weekGoal(of: stats(thursday, today: key(6, 7)), now: at(6, 7, 9, 0, in: local), calendar: local)
        XCTAssertEqual(sunday?.owed, 2)
        XCTAssertEqual(sunday?.isAtRisk, false)
    }

    func testATimesPerWeekHabitCreatedMidWeekOwesItsShare() {
        let saturday = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 6).addingTimeInterval(10 * 3600))
        let s = stats(saturday, today: key(6, 6))
        let goal = Math.weekGoal(of: s, now: at(6, 6, 20, 0, in: local), calendar: local)
        XCTAssertEqual(goal, Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 2, isAtRisk: false, owed: 1, isLastDay: false),
                       "2 of 7 days: owes 1 (3 × 2 ÷ 7, rounded up), with 2 days left")
        // Created on Thursday: owes 2 (3 × 4 ÷ 7 rounded up); on Saturday with none done, at risk.
        let thursday = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 4).addingTimeInterval(10 * 3600))
        XCTAssertEqual(Math.weekGoal(of: stats(thursday, today: key(6, 6)), now: at(6, 6, 9, 0, in: local),
                                     calendar: local)?.isAtRisk, true)
        XCTAssertEqual(Math.weekGoal(of: stats(thursday, today: key(6, 5)), now: at(6, 5, 9, 0, in: local),
                                     calendar: local)?.isAtRisk, false, "Friday: 2 owed, 3 days left")
        // A daily habit created today is at risk after the evening like any other.
        let daily = habit(created: key(6, 6).addingTimeInterval(10 * 3600))
        XCTAssertTrue(Math.isAtRisk(stats(daily, today: key(6, 6)), isArchived: false, now: at(6, 6, 18, 0, in: local),
                                    calendar: local, eveningTime: .defaultEvening))
    }

    func testDailyAtRiskBeforeAndAfterTheEveningTime() {
        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            let h = habit(created: key(5, 1))
            let s = stats(h, today: key(6, 9))
            func risk(_ hour: Int, _ minute: Int, _ evening: Math.TimeOfDay = .defaultEvening) -> Bool {
                Math.isAtRisk(s, isArchived: false, now: at(6, 9, hour, minute, in: calendar), calendar: calendar,
                              eveningTime: evening)
            }
            XCTAssertFalse(risk(17, 59), "\(zone): before 18:00")
            XCTAssertTrue(risk(18, 0), "\(zone): from 18:00")
            XCTAssertTrue(risk(23, 59), zone)
            XCTAssertFalse(risk(0, 0), zone)
            // Done today: never.
            checkIn(h, on: [key(6, 9)])
            XCTAssertFalse(Math.isAtRisk(stats(h, today: key(6, 9)), isArchived: false, now: at(6, 9, 22, 0, in: calendar),
                                         calendar: calendar, eveningTime: .defaultEvening), zone)
            // A specific-days habit on a rest day: never.
            let mwf = habit(.specificDays, activeDays: (1 << 1) | (1 << 3) | (1 << 5), created: key(5, 1))
            XCTAssertFalse(Math.isAtRisk(stats(mwf, today: key(6, 9)), isArchived: false, now: at(6, 9, 22, 0, in: calendar),
                                         calendar: calendar, eveningTime: .defaultEvening), "\(zone): Tuesday is a rest day")
            XCTAssertTrue(Math.isAtRisk(stats(mwf, today: key(6, 10)), isArchived: false, now: at(6, 10, 22, 0, in: calendar),
                                        calendar: calendar, eveningTime: .defaultEvening), "\(zone): Wednesday is due")
        }
    }

    func testTheEveningTimeIsTheHabitsReminderThenTheDailyReminderThen18() {
        let nine = Math.TimeOfDay(hour: 21, minute: 0), eight = Math.TimeOfDay(hour: 20, minute: 30)
        XCTAssertEqual(Math.eveningTime(habitReminder: nine, dailyReminder: eight), nine)
        XCTAssertEqual(Math.eveningTime(habitReminder: nil, dailyReminder: eight), eight)
        XCTAssertEqual(Math.eveningTime(habitReminder: nil, dailyReminder: nil), Math.TimeOfDay(hour: 18, minute: 0))

        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            let h = habit(created: key(5, 1))
            let s = stats(h, today: key(6, 9))
            func risk(_ hour: Int, _ minute: Int, daily: Math.TimeOfDay?) -> Bool {
                Math.isAtRisk(h, stats: s, now: at(6, 9, hour, minute, in: calendar), calendar: calendar, dailyReminder: daily)
            }
            // Its own reminder at 21:00: not at 20:59 though past 18:00 and the Daily Reminder's 20:30.
            h.reminderEnabled = true; h.reminderHour = 21; h.reminderMinute = 0
            XCTAssertFalse(risk(20, 59, daily: eight), "\(zone): before its own reminder")
            XCTAssertTrue(risk(21, 0, daily: eight), "\(zone): after its own reminder")
            // Its own reminder at 07:15 (a morning one) is still its time.
            h.reminderHour = 7; h.reminderMinute = 15
            XCTAssertFalse(risk(7, 14, daily: nil), zone)
            XCTAssertTrue(risk(7, 15, daily: nil), zone)
            // Its reminder off: the Daily Reminder's time, not its stored one.
            h.reminderEnabled = false
            XCTAssertFalse(risk(20, 29, daily: eight), "\(zone): before the Daily Reminder")
            XCTAssertTrue(risk(20, 30, daily: eight), "\(zone): after the Daily Reminder")
            // Neither on: 18:00.
            XCTAssertFalse(risk(17, 59, daily: nil), zone)
            XCTAssertTrue(risk(18, 0, daily: nil), zone)
        }
    }

    func testAtRiskOnTheDSTSundays() {
        // 18:00 on the 25-hour and the 23-hour Sunday, Los Angeles.
        let h = habit(created: key(10, 1))
        let fall = stats(h, today: key(11, 1))
        XCTAssertFalse(Math.isAtRisk(fall, isArchived: false, now: at(11, 1, 17, 59, in: la), calendar: la, eveningTime: .defaultEvening))
        XCTAssertTrue(Math.isAtRisk(fall, isArchived: false, now: at(11, 1, 18, 0, in: la), calendar: la, eveningTime: .defaultEvening))
        let spring = stats(h, today: key(2027, 3, 14))
        XCTAssertFalse(Math.isAtRisk(spring, isArchived: false, now: at(2027, 3, 14, 17, 59, in: la), calendar: la, eveningTime: .defaultEvening))
        XCTAssertTrue(Math.isAtRisk(spring, isArchived: false, now: at(2027, 3, 14, 18, 0, in: la), calendar: la, eveningTime: .defaultEvening))
        // Sunday 16:00 PST is exactly UTC midnight of Monday: still Sunday, keyed as an instant.
        let tpw = habit(.timesPerWeek, timesPerWeek: 2, created: key(10, 1))
        checkIn(tpw, on: [key(11, 2)])
        let sundayAfternoon = Math.weekGoal(of: stats(tpw, today: key(11, 8)), now: at(11, 8, 16, 0, in: la), calendar: la)
        XCTAssertEqual(sundayAfternoon, Math.WeekGoal(done: 1, goal: 2, remaining: 1, daysLeft: 1, isAtRisk: true, owed: 1, isLastDay: true))
    }

    // MARK: - 1.5.0: at risk through DailyProgress (RELEASE-1.5.0.md D1, D7)

    /// Monday, Wednesday, Friday (bits 1, 3, 5).
    private let mwf = (1 << 1) | (1 << 3) | (1 << 5)

    private func countHabit(target: Double, created: Date, _ schedule: HabitSchedule = .daily,
                            activeDays: Int = 127, timesPerWeek: Int = 7) -> Habit {
        let h = habit(schedule, timesPerWeek: timesPerWeek, activeDays: activeDays, created: created)
        h.habitKind = .count
        h.targetValue = target
        return h
    }

    private func log(_ h: Habit, _ value: Double, on day: Date) {
        h.records.append(HabitRecord(date: day, value: value))
    }

    func testAtRiskReadsDailyProgressForDueAndNotDone() {
        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            func risk(_ h: Habit, _ hour: Int = 20) -> Bool {
                Math.isAtRisk(stats(h, today: key(6, 9)), isArchived: false, now: at(6, 9, hour, 0, in: calendar),
                              calendar: calendar, eveningTime: .defaultEvening)
            }
            // A count habit at 2 of 3 is still due; at its target it is done.
            let glasses = countHabit(target: 3, created: key(5, 1))
            log(glasses, 2, on: key(6, 9))
            XCTAssertTrue(risk(glasses), "\(zone): 2 of 3")
            XCTAssertFalse(risk(glasses, 17), "\(zone): before the evening")
            log(glasses, 3, on: key(6, 9))
            XCTAssertFalse(risk(glasses), "\(zone): 3 of 3")
            // A target of 0 is never done (D1): open, so at risk after the evening like any other.
            let zero = countHabit(target: 0, created: key(5, 1))
            log(zero, 5, on: key(6, 9))
            XCTAssertTrue(risk(zero), zone)
            // A start after today (a creation stamp from a device whose clock was ahead) is not
            // started: nothing is due, so never at risk.
            XCTAssertFalse(risk(habit(created: key(6, 10))), zone)
            // Each case agrees with DailyProgress's state.
            XCTAssertEqual(DailyProgress.state(of: stats(glasses, today: key(6, 9)), on: key(6, 9)), .done)
            XCTAssertEqual(DailyProgress.state(of: stats(zero, today: key(6, 9)), on: key(6, 9)), .due)
        }
    }

    // MARK: - 1.5.0: what a times-per-week row prints (D7)

    func testTheRowPrintsOwedInTheCreationWeek() {
        // 3 a week, created on Friday 5 June: the week owes its share, ceil(3 × 3 ÷ 7) = 2.
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 5).addingTimeInterval(9 * 3600))
        func goal(_ day: Int, _ hour: Int = 9) -> Math.WeekGoal? {
            Math.weekGoal(of: stats(h, today: key(6, day)), now: at(6, day, hour, 0, in: local), calendar: local)
        }
        XCTAssertEqual(goal(6), Math.WeekGoal(done: 0, goal: 3, remaining: 3, daysLeft: 2, isAtRisk: true,
                                              owed: 2, isLastDay: false),
                       "Saturday reads \"2 more · 2 days left\", not 3 more")
        checkIn(h, on: [key(6, 6)])
        XCTAssertEqual(goal(6), Math.WeekGoal(done: 1, goal: 3, remaining: 2, daysLeft: 1, isAtRisk: true,
                                              owed: 1, isLastDay: false))
        XCTAssertEqual(goal(7), Math.WeekGoal(done: 1, goal: 3, remaining: 2, daysLeft: 1, isAtRisk: true,
                                              owed: 1, isLastDay: true), "Sunday: \"1 more · today\"")
        // The share met, the whole goal not: nothing owed, not at risk, and the week is not met.
        checkIn(h, on: [key(6, 7)])
        let sunday = goal(7)
        XCTAssertEqual(sunday?.owed, 0)
        XCTAssertEqual(sunday?.remaining, 1)
        XCTAssertEqual(sunday?.isAtRisk, false)
        XCTAssertEqual(DailyProgress.state(of: stats(h, today: key(6, 7)), on: key(6, 7)), .done)
        // The next week owes the whole goal: owed is remaining.
        let monday = goal(8)
        XCTAssertEqual(monday?.owed, 3)
        XCTAssertEqual(monday?.owed, monday?.remaining)
        // A habit created on a Monday owes the whole goal in its first week.
        let fromMonday = habit(.timesPerWeek, timesPerWeek: 3, created: key(6, 1))
        let wednesday = Math.weekGoal(of: stats(fromMonday, today: key(6, 3)), on: key(6, 3))
        XCTAssertEqual(wednesday?.owed, 3)
        XCTAssertEqual(wednesday?.remaining, 3)
    }

    func testTheLastDayFlagNeverLeavesZeroDaysLeft() {
        for calendar in [tokyo, la, local] {
            let zone = calendar.timeZone.identifier
            let h = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
            checkIn(h, on: [key(6, 6)])
            func goal(_ day: Int) -> Math.WeekGoal? {
                Math.weekGoal(of: stats(h, today: key(6, day)), now: at(6, day, 12, 0, in: calendar), calendar: calendar)
            }
            // Saturday, done: Sunday is left — "1 day left", not the last day.
            XCTAssertEqual(goal(6)?.daysLeft, 1, zone)
            XCTAssertEqual(goal(6)?.isLastDay, false, zone)
            // Sunday, not done: 1 day left, and it is today.
            XCTAssertEqual(goal(7)?.daysLeft, 1, zone)
            XCTAssertEqual(goal(7)?.isLastDay, true, zone)
            // Sunday, done: 0 days left, still the last day ("today", never "0 days left").
            checkIn(h, on: [key(6, 7)])
            XCTAssertEqual(goal(7)?.daysLeft, 0, zone)
            XCTAssertEqual(goal(7)?.isLastDay, true, zone)
            XCTAssertEqual(goal(8)?.isLastDay, false, "\(zone): Monday")
            // Every day of a week: only Sunday.
            for day in 1...7 {
                XCTAssertEqual(Math.weekGoal(of: stats(h, today: key(6, 7)), on: key(6, day))?.isLastDay, day == 7,
                               "\(zone): June \(day)")
            }
        }
        // Sunday 16:00 PST is exactly UTC midnight of Monday: keyed as an instant, still Sunday.
        let tpw = habit(.timesPerWeek, timesPerWeek: 2, created: key(10, 1))
        let sunday = Math.weekGoal(of: stats(tpw, today: key(11, 8)), now: at(11, 8, 16, 0, in: la), calendar: la)
        XCTAssertEqual(sunday?.isLastDay, true)
    }

    // MARK: - 1.5.0: the strip (D6)

    func testTheStripStates() {
        let thisWeek = week(of: key(6, 1))
        // Friday 5 June, not done yet: a daily habit created on Wednesday, done on Wednesday.
        let daily = habit(created: key(6, 3))
        checkIn(daily, on: [key(6, 3)])
        XCTAssertEqual(Math.dayStates(of: stats(daily, today: key(6, 5)), week: thisWeek),
                       [.beforeStart, .beforeStart, .done, .missed, .todayOpen, .future, .future])
        checkIn(daily, on: [key(6, 5)])
        XCTAssertEqual(Math.dayStates(of: stats(daily, today: key(6, 5)), week: thisWeek)[4], .done, "done today")
        // A week wholly after today: future; wholly before the start: before the start.
        XCTAssertEqual(Math.dayStates(of: stats(daily, today: key(6, 5)), week: thisWeek.next),
                       Array(repeating: .future, count: 7))
        XCTAssertEqual(Math.dayStates(of: stats(daily, today: key(6, 5)), week: thisWeek.previous),
                       Array(repeating: .beforeStart, count: 7))

        // Mon/Wed/Fri, a past week: rest days, a missed Wednesday, a check-in on Saturday (a rest day).
        let days = habit(.specificDays, activeDays: mwf, created: key(5, 1))
        checkIn(days, on: [key(6, 1), key(6, 5), key(6, 6)])
        XCTAssertEqual(Math.dayStates(of: stats(days, today: key(6, 10)), week: thisWeek),
                       [.done, .rest, .missed, .rest, .done, .done, .rest])
        // A rest day today is a rest day, not an open one.
        XCTAssertEqual(Math.dayStates(of: stats(days, today: key(6, 9)), week: thisWeek.next)[1], .rest)

        // Times-per-week: a day without a check-in is neutral, never missed; today is open until
        // the week is met, then neutral.
        let tpw = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 1))
        checkIn(tpw, on: [key(6, 2)])
        XCTAssertEqual(Math.dayStates(of: stats(tpw, today: key(6, 4)), week: thisWeek),
                       [.neutral, .done, .neutral, .todayOpen, .future, .future, .future])
        checkIn(tpw, on: [key(6, 3), key(6, 4)])
        XCTAssertEqual(Math.dayStates(of: stats(tpw, today: key(6, 6)), week: thisWeek),
                       [.neutral, .done, .done, .done, .neutral, .neutral, .future], "met on Thursday")
        XCTAssertFalse(Math.dayStates(of: stats(tpw, today: key(6, 20)), week: thisWeek.next).contains(.missed),
                       "a whole week without a check-in is never missed")

        // Count: a partial day is missed in the past and open today; a target of 0 is never done.
        let glasses = countHabit(target: 3, created: key(5, 1))
        log(glasses, 3, on: key(6, 1))
        log(glasses, 1, on: key(6, 2))
        log(glasses, 2, on: key(6, 3))
        XCTAssertEqual(Math.dayStates(of: stats(glasses, today: key(6, 3)), week: thisWeek),
                       [.done, .missed, .todayOpen, .future, .future, .future, .future])
        let zero = countHabit(target: 0, created: key(5, 1))
        log(zero, 4, on: key(6, 1))
        log(zero, 4, on: key(6, 2))
        XCTAssertEqual(Math.dayStates(of: stats(zero, today: key(6, 2)), week: thisWeek),
                       [.missed, .todayOpen, .future, .future, .future, .future, .future])

        // Every zone keys the same cells: the stats' calendar only keys instants.
        let created = habit(created: at(6, 3, 9, 0, in: la))
        checkIn(created, on: [key(6, 3)])
        for calendar in zones {
            XCTAssertEqual(Math.dayStates(of: stats(created, today: key(6, 5), calendar: calendar), week: thisWeek),
                           [.beforeStart, .beforeStart, .done, .missed, .todayOpen, .future, .future],
                           calendar.timeZone.identifier)
        }
    }

    func testTheStripSummary() {
        // Every day but Sunday, a past week: 5 done, 1 missed, 1 rest — "5 of 7 done, 1 rest day".
        let sixDays = habit(.specificDays, activeDays: 0b111_1110, created: key(5, 1))
        checkIn(sixDays, on: [key(6, 1), key(6, 2), key(6, 3), key(6, 5), key(6, 6)])
        XCTAssertEqual(Math.stripSummary(of: stats(sixDays, today: key(6, 10)), week: week(of: key(6, 1))),
                       Math.StripSummary(done: 5, rest: 1, missed: 1, days: 7))
        // This week, created on Wednesday, today Friday not done: 2 days counted (today is still
        // open, as the rate leaves it out), 1 done, 1 missed. Done today, 3.
        let daily = habit(created: key(6, 3))
        checkIn(daily, on: [key(6, 3)])
        XCTAssertEqual(Math.stripSummary(of: stats(daily, today: key(6, 5)), week: week(of: key(6, 1))),
                       Math.StripSummary(done: 1, rest: 0, missed: 1, days: 2))
        checkIn(daily, on: [key(6, 5)])
        XCTAssertEqual(Math.stripSummary(of: stats(daily, today: key(6, 5)), week: week(of: key(6, 1))),
                       Math.StripSummary(done: 2, rest: 0, missed: 1, days: 3))
        XCTAssertEqual(Math.StripSummary([.done, .done, .rest, .neutral, .todayOpen, .future, .beforeStart]),
                       Math.StripSummary(done: 2, rest: 1, missed: 0, days: 4))
    }

    /// Integrator's calls (2026-11-27): the summary's days leave out a today still open, so "N of
    /// M done" never disagrees with the rate beside it; and every unscheduled day is a rest day,
    /// done or not, so a done rest day is both done and rest ("1 of 7 done, 4 rest days").
    func testTheStripSummaryAgreesWithTheRateAndCountsEveryRestDay() {
        let thisWeek = week(of: key(6, 1))
        // Mon/Wed/Fri checked in only on Tuesday, a past week: 1 done, 3 missed, 4 rest days.
        let days = habit(.specificDays, activeDays: mwf, created: key(5, 1))
        checkIn(days, on: [key(6, 2)])
        let past = stats(days, today: key(6, 10))
        XCTAssertEqual(Math.dayStates(of: past, week: thisWeek), [.missed, .done, .missed, .rest, .missed, .rest, .rest],
                       "the done rest day is still drawn done")
        XCTAssertEqual(Math.stripSummary(of: past, week: thisWeek), Math.StripSummary(done: 1, rest: 4, missed: 3, days: 7))
        // The cells alone cannot tell a done rest day: the summary reads the schedule.
        XCTAssertEqual(Math.StripSummary(Math.dayStates(of: past, week: thisWeek)).rest, 3)
        // A rest day not yet begun is not counted.
        XCTAssertEqual(Math.stripSummary(of: stats(days, today: key(6, 3)), week: thisWeek),
                       Math.StripSummary(done: 1, rest: 1, missed: 1, days: 2), "Wednesday still open")

        // Daily, done Monday to Wednesday, today Thursday open: "3 of 3 done" beside 100 %.
        let daily = habit(created: key(5, 1))
        checkIn(daily, on: [key(6, 1), key(6, 2), key(6, 3)])
        let thursday = stats(daily, today: key(6, 4))
        let summary = Math.stripSummary(of: thursday, week: thisWeek)
        XCTAssertEqual(Math.dayStates(of: thursday, week: thisWeek)[3], .todayOpen, "the open cell is still drawn")
        XCTAssertEqual(summary, Math.StripSummary(done: 3, rest: 0, missed: 0, days: 3))
        XCTAssertEqual(thursday.countedRate(ofWeekStarting: thisWeek.monday), 1)
        // Monday morning, nothing begun but today: no day counted yet.
        XCTAssertEqual(Math.stripSummary(of: stats(daily, today: key(6, 8)), week: thisWeek.next).days, 0)

        // Every zone keys the same rest days.
        for calendar in zones {
            XCTAssertEqual(Math.stripSummary(of: stats(days, today: key(6, 10), calendar: calendar), week: thisWeek),
                           Math.StripSummary(done: 1, rest: 4, missed: 3, days: 7), calendar.timeZone.identifier)
        }
    }

    func testTheStripAgreesWithTheCountedRate() {
        // A user can hold the strip against the rate beside it: for a daily or specific-days
        // habit, the rate is the done cells on scheduled days over those and the missed cells;
        // for times-per-week, the done cells are the check-ins its goal is credited with.
        let daily = habit(created: key(5, 20))
        checkIn(daily, on: [key(5, 20), key(5, 22), key(5, 25), key(5, 26), key(5, 27), key(5, 30),
                            key(6, 1), key(6, 3)])
        let days = habit(.specificDays, activeDays: mwf, created: key(5, 13))
        checkIn(days, on: [key(5, 18), key(5, 20), key(5, 23), key(5, 25), key(5, 29), key(6, 1), key(6, 4)])
        let glasses = countHabit(target: 2, created: key(5, 18))
        for (day, value) in [(18, 2.0), (19, 1), (21, 3), (25, 2), (26, 1), (28, 2)] { log(glasses, value, on: key(5, day)) }
        log(glasses, 2, on: key(6, 2))
        log(glasses, 1, on: key(6, 3))
        let zero = countHabit(target: 0, created: key(5, 25))
        log(zero, 1, on: key(5, 26))
        let tpw = habit(.timesPerWeek, timesPerWeek: 3, created: key(5, 21))
        checkIn(tpw, on: [key(5, 22), key(5, 26), key(5, 27), key(5, 28), key(6, 2)])
        let tpwMet = habit(.timesPerWeek, timesPerWeek: 2, created: key(5, 1))
        checkIn(tpwMet, on: [key(6, 1), key(6, 3)])

        let weeks = [week(of: key(5, 11)), week(of: key(5, 18)), week(of: key(5, 25)), week(of: key(6, 1))]
        var compared = 0
        for today in [key(6, 3), key(6, 4), key(6, 7)] {
            let todayNumber = HabitStats.dayNumber(ofKey: today)
            for h in [daily, days, glasses, zero, tpw, tpwMet] {
                let s = stats(h, today: today)
                for w in weeks {
                    let label = "today \(todayNumber), week \(w.mondayNumber), \(h.schedule)"
                    let cells = Math.dayStates(of: s, week: w)
                    let rate = s.countedRate(ofWeekStarting: w.monday)
                    let doneDays = zip(w.days, cells).filter { $0.1 == .done }.map(\.0)
                    if h.schedule == .timesPerWeek {
                        XCTAssertFalse(cells.contains(.missed), label)
                        // The rate's own terms, from the cells: the share of the goal from the
                        // start to Sunday, less the days not counted yet (after today, and today
                        // until it is done).
                        let first = max(w.mondayNumber, HabitStats.dayNumber(ofKey: s.startDay))
                        let last = min(w.sundayNumber, s.isCompleted(on: today) ? todayNumber : todayNumber - 1)
                        guard first <= last else { XCTAssertNil(rate, label); continue }
                        let done = Double(doneDays.count)
                        let share = Double(max(1, h.timesPerWeek)) * Double(w.sundayNumber - first + 1) / 7
                        let owed = share - Double(w.sundayNumber - last)
                        let expected: Double? = owed > 0 ? min(1, done / owed) : (done > 0 ? 1 : nil)
                        XCTAssertEqual(rate, expected, label)
                    } else {
                        let doneDue = doneDays.filter { s.isScheduled(on: $0) }.count
                        let missed = cells.filter { $0 == .missed }.count
                        let expected: Double? = doneDue + missed == 0 ? nil : Double(doneDue) / Double(doneDue + missed)
                        XCTAssertEqual(rate, expected, label)
                    }
                    compared += 1
                }
            }
        }
        XCTAssertGreaterThan(compared, 60)
    }

    // MARK: - 1.5.0: perfect days (D6)

    func testThePerfectDaysOfAWeek() {
        let thisWeek = week(of: key(6, 1))
        // Daily: every day but Thursday. Mon/Wed/Fri: Monday and Wednesday (Friday missed).
        let daily = habit(created: key(5, 1))
        checkIn(daily, on: [key(6, 1), key(6, 2), key(6, 3), key(6, 5), key(6, 6), key(6, 7)])
        let days = habit(.specificDays, activeDays: mwf, created: key(5, 1))
        checkIn(days, on: [key(6, 1), key(6, 3)])
        let shelved = habit(created: key(5, 1), archived: true)
        func inputs(_ habits: [Habit], today: Date) -> [Math.HabitInput] {
            habits.map { Math.HabitInput(habit: $0, stats: stats($0, today: today)) }
        }
        let sunday = inputs([daily, days, shelved], today: key(6, 7))
        XCTAssertEqual(Math.perfectDays(of: sunday, week: thisWeek), [key(6, 1), key(6, 2), key(6, 3), key(6, 6), key(6, 7)],
                       "Tuesday, Saturday and Sunday rest the Mon/Wed/Fri; Thursday and Friday miss one; the archived habit is left out")
        XCTAssertEqual(Math.perfectDayCount(of: sunday, week: thisWeek), 5)
        // Only the days through today: on Friday, Friday is not perfect yet (the Mon/Wed/Fri is open).
        XCTAssertEqual(Math.perfectDays(of: inputs([daily, days], today: key(6, 5)), week: thisWeek),
                       [key(6, 1), key(6, 2), key(6, 3)])
        // A times-per-week habit is due until its week is met, day by day: 2 a week, Monday and
        // Wednesday, so Tuesday was open.
        let tpw = habit(.timesPerWeek, timesPerWeek: 2, created: key(5, 1))
        checkIn(tpw, on: [key(6, 1), key(6, 3)])
        XCTAssertEqual(Math.perfectDays(of: inputs([daily, days, tpw], today: key(6, 7)), week: thisWeek),
                       [key(6, 1), key(6, 3), key(6, 6), key(6, 7)])
        // Nothing due is never perfect: a week of rest days only, a week before every start, a
        // week after today, no habit.
        let weekends = habit(.specificDays, activeDays: 0b100_0001, created: key(5, 1))
        XCTAssertEqual(Math.perfectDayCount(of: inputs([weekends], today: key(6, 5)), week: thisWeek), 0)
        XCTAssertEqual(Math.perfectDayCount(of: inputs([daily, days], today: key(6, 7)), week: week(of: key(4, 6))), 0)
        XCTAssertEqual(Math.perfectDayCount(of: inputs([daily, days], today: key(6, 7)), week: thisWeek.next), 0)
        XCTAssertEqual(Math.perfectDayCount(of: [], week: thisWeek), 0)
        // Each perfect day is DailyProgress's.
        for day in thisWeek.days {
            let progress = DailyProgress(of: [daily, days].map { stats($0, today: key(6, 7)) }, on: day)
            XCTAssertEqual(progress.isPerfect, Math.perfectDays(of: sunday, week: thisWeek).contains(day))
        }
    }

    // MARK: - 1.5.0: navigation bounds (D6)

    func testTheNavigationBounds() {
        let first = habit(created: key(5, 20))
        let second = habit(created: key(6, 3))
        let shelved = habit(created: key(4, 1), archived: true)
        let inputs = [first, second, shelved].map { Math.HabitInput(habit: $0, stats: stats($0, today: key(6, 11))) }
        for calendar in zones {
            let zone = calendar.timeZone.identifier
            let bounds = Math.weekBounds(of: inputs, now: at(6, 11, 9, 0, in: calendar), calendar: calendar)
            XCTAssertEqual(bounds.lowerBound.monday, key(5, 18), "\(zone): the week of Wednesday 20 May")
            XCTAssertEqual(bounds.upperBound.monday, key(6, 8), "\(zone): this week")
            XCTAssertTrue(bounds.contains(week(of: key(5, 25))), zone)
            XCTAssertFalse(bounds.contains(week(of: key(5, 11))), "\(zone): the archived habit's weeks are not reached")
            XCTAssertFalse(bounds.contains(week(of: key(6, 15))), "\(zone): never after this week")
        }
        // A check-in backdated before the creation day moves the first week with the start.
        checkIn(first, on: [key(5, 15)])
        let backdated = [first].map { Math.HabitInput(habit: $0, stats: stats($0, today: key(6, 11))) }
        XCTAssertEqual(Math.weekBounds(of: backdated, now: at(6, 11, 9, 0, in: utc), calendar: utc).lowerBound.monday,
                       key(5, 11))
        // No habit, or a start after this week: this week alone.
        let now = at(6, 11, 9, 0, in: local)
        XCTAssertEqual(Math.weekBounds(of: [], now: now, calendar: local), week(of: key(6, 8))...week(of: key(6, 8)))
        XCTAssertEqual(Math.weekBounds(earliestStart: key(7, 1), now: now, calendar: local),
                       week(of: key(6, 8))...week(of: key(6, 8)))
        // Sunday 16:00 PST is exactly UTC midnight of Monday: this week is still the Sunday's.
        XCTAssertEqual(Math.weekBounds(earliestStart: key(10, 1), now: at(11, 8, 16, 0, in: la), calendar: la).upperBound.monday,
                       key(11, 2))
    }
}

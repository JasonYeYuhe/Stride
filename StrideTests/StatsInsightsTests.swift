import XCTest
import SwiftData
import Foundation

/// What the Pro cards may say (`StatsInsights`, `HabitStats.countedRate` and `weekdayTallies`):
/// Insights' strongest and toughest weekday and its momentum, the 8-week Trend's weeks, and
/// Weekly Review's numbers. Each case below is a user doing well whom 1.4.1 (23) told something
/// wrong or discouraging (churn investigation, 2026-10-22):
/// - a user who never misses got "Toughest on Sunday", and a "Strongest" day picked from a
///   Dictionary's per-process order;
/// - on Monday before the check-in, the week so far read 0% and "Down vs last week (100% → 0%)",
///   in Insights and in Weekly Review alike;
/// - a habit created three weeks ago drew five grey bars marked 0 in the Trend, as if missed.
///
/// The review of that fix (bab8acf, 2026-10-22) added three: "3 times a week" on track read as down
/// until its Sunday check-in; Weekly Review's change subtracted means over different habits; and
/// VoiceOver said "Not started" for this week of a habit with months of history.
///
/// Dates are fixed UTC day-keys (2026-06-01 is a Monday), as in StatsMathTests, so none of this
/// depends on the day or the time zone the tests run in.
@MainActor
final class StatsInsightsTests: XCTestCase {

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

    private func day(_ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func days(_ first: Date, through last: Date) -> [Date] {
        var out: [Date] = [], d = first
        while d <= last { out.append(d); d = utc.date(byAdding: .day, value: 1, to: d)! }
        return out
    }

    private func habit(_ schedule: HabitSchedule = .daily, timesPerWeek: Int = 7, activeDays: Int = 127,
                       created: Date) -> Habit {
        let h = Habit(name: "Habit")
        h.schedule = schedule
        h.timesPerWeek = timesPerWeek
        h.activeDaysMask = activeDays
        h.createdAt = created
        context.insert(h)
        return h
    }

    private func checkIn(_ h: Habit, on dates: [Date]) {
        for d in dates { h.records.append(HabitRecord(date: d)) }
    }

    private func stats(_ h: Habit, today: Date) -> HabitStats {
        HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context), calendar: utc, today: today)
    }

    private func extremes(_ s: HabitStats) -> StatsInsights.WeekdayExtremes {
        StatsInsights.weekdayExtremes(s.weekdayTallies, schedule: s.schedule, activeDaysMask: s.activeDaysMask)
    }

    private func tally(_ done: Int, of due: Int) -> StatsInsights.WeekdayTally {
        StatsInsights.WeekdayTally(done: done, due: due)
    }

    /// Daily tallies, Sunday (1) first.
    private func week(_ tallies: [StatsInsights.WeekdayTally]) -> [Int: StatsInsights.WeekdayTally] {
        Dictionary(uniqueKeysWithValues: tallies.enumerated().map { ($0.offset + 1, $0.element) })
    }

    private let none = StatsInsights.WeekdayExtremes()
    private let monWedFriMask = (1 << 1) | (1 << 3) | (1 << 5)   // bit 0 = Sunday

    // MARK: - Strongest and toughest weekday

    /// Every weekday alike — all done, half done, none done — has no strongest and no toughest
    /// day. 1.4.1 (23) said "Toughest on Sunday" (the first of equal minimums, Sunday first) and a
    /// "Strongest" day from a Dictionary's order, which changes between launches.
    func testEveryWeekdayAlikeHasNeitherDay() {
        for t in [tally(10, of: 10), tally(5, of: 10), tally(0, of: 10)] {
            XCTAssertEqual(StatsInsights.weekdayExtremes(week(Array(repeating: t, count: 7)), schedule: .daily,
                                                         activeDaysMask: 127), none, "\(t)")
        }
    }

    /// Monday and Tuesday share the top: no strongest day. Saturday is alone at the bottom.
    func testTwoWeekdaysTiedForTheTopHaveNoStrongestDay() {
        let tallies = week([tally(8, of: 10), tally(10, of: 10), tally(10, of: 10), tally(8, of: 10),
                            tally(8, of: 10), tally(8, of: 10), tally(5, of: 10)])
        XCTAssertEqual(StatsInsights.weekdayExtremes(tallies, schedule: .daily, activeDaysMask: 127),
                       StatsInsights.WeekdayExtremes(strongest: nil, toughest: 7))
    }

    /// The bottom equal to the top — two weekdays at the same rate from different counts (3 of 4,
    /// 6 of 8) — is neither day: the rates are compared exactly, not as rounded fractions.
    func testTheMinimumEqualToTheMaximumIsNeitherDay() {
        let mask = (1 << 1) | (1 << 3)   // Mon, Wed
        XCTAssertEqual(StatsInsights.weekdayExtremes([2: tally(3, of: 4), 4: tally(6, of: 8)], schedule: .specificDays,
                                                     activeDaysMask: mask), none)
    }

    /// One weekday alone at the top and one alone at the bottom: both named.
    func testAWeekdayAloneAtTheTopOrBottomIsNamed() {
        let tallies = week([tally(2, of: 9), tally(9, of: 10), tally(5, of: 10), tally(5, of: 10),
                            tally(5, of: 10), tally(5, of: 10), tally(5, of: 9)])
        XCTAssertEqual(StatsInsights.weekdayExtremes(tallies, schedule: .daily, activeDaysMask: 127),
                       StatsInsights.WeekdayExtremes(strongest: 2, toughest: 1))
    }

    /// Rates, not counts: one more Monday than any other day (the span started on a Monday and
    /// ends on one), all done. Counts would make Monday the strongest day.
    func testMoreOfOneWeekdayDoneIsNotAStrongerDay() {
        var tallies = week(Array(repeating: tally(10, of: 10), count: 7))
        tallies[2] = tally(11, of: 11)
        XCTAssertEqual(StatsInsights.weekdayExtremes(tallies, schedule: .daily, activeDaysMask: 127), none)
    }

    /// Times per week has no weekday schedule — HabitStats.isScheduled calls every day of it due —
    /// so no day of it is strong or tough, whatever was done when; and it is never tallied.
    func testTimesPerWeekHasNoWeekdayInsight() {
        let skewed = week([tally(0, of: 10), tally(10, of: 10), tally(5, of: 10), tally(5, of: 10),
                           tally(5, of: 10), tally(5, of: 10), tally(5, of: 10)])
        XCTAssertEqual(StatsInsights.weekdayExtremes(skewed, schedule: .timesPerWeek, activeDaysMask: 127), none)

        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(6, 1))
        checkIn(h, on: (0..<4).flatMap { w in [0, 1].map { utc.date(byAdding: .day, value: 7 * w + $0, to: day(6, 1))! } })
        let s = stats(h, today: day(6, 30))
        XCTAssertEqual(s.weekdayTallies, [:])
        XCTAssertEqual(extremes(s), none)
    }

    /// Until every scheduled weekday has come due once, there is nothing to compare: Sunday has
    /// not happened yet, and it is not a weak day.
    func testAWeekdayThatHasNotComeDueSaysNothing() {
        var tallies = week(Array(repeating: tally(1, of: 1), count: 7))
        tallies[3] = tally(0, of: 1)   // Tuesday missed
        tallies[1] = nil                // Sunday not yet due
        XCTAssertEqual(StatsInsights.weekdayExtremes(tallies, schedule: .daily, activeDaysMask: 127), none)
        // One scheduled weekday has nothing to be compared with.
        XCTAssertEqual(StatsInsights.weekdayExtremes([2: tally(4, of: 5)], schedule: .specificDays,
                                                     activeDaysMask: 1 << 1), none)
    }

    /// A user who never misses, on every day of three weeks — today done or not yet: never a
    /// strongest or toughest day. On the Saturdays (after the check-in) and Sundays (before it)
    /// 1.4.1 (23) said "Toughest on Sunday": six of every weekday done, five Sundays.
    func testANeverMissingUserHasNeitherDayOnAnyDay() {
        for today in days(day(6, 1), through: day(6, 21)) {
            for doneToday in [false, true] {
                let h = habit(created: day(6, 1))
                let yesterday = utc.date(byAdding: .day, value: -1, to: today)!
                checkIn(h, on: days(day(6, 1), through: doneToday ? today : yesterday))
                XCTAssertEqual(extremes(stats(h, today: today)), none, "\(today), done today: \(doneToday)")
            }
        }
    }

    /// The tallies count scheduled days from the start through yesterday, and today once it is
    /// done; a check-in on a rest day is not one of them. Mon/Wed/Fri from Mon 06-01: Mon 06-01,
    /// Wed 06-03 and Mon 06-08 done, Fri 06-05 missed, a Tuesday check-in, and today Wed 06-10.
    func testTalliesCountScheduledDaysThroughTheLastCountedDay() {
        let h = habit(.specificDays, activeDays: monWedFriMask, created: day(6, 1))
        checkIn(h, on: [day(6, 1), day(6, 2), day(6, 3), day(6, 8)])
        let before = stats(h, today: day(6, 10))

        XCTAssertEqual(before.weekdayTallies, [2: tally(2, of: 2), 4: tally(1, of: 1), 6: tally(0, of: 1)])
        // Monday and Wednesday share the top; Friday, the one miss, is alone at the bottom.
        XCTAssertEqual(extremes(before), StatsInsights.WeekdayExtremes(strongest: nil, toughest: 6))

        checkIn(h, on: [day(6, 10)])
        XCTAssertEqual(stats(h, today: day(6, 10)).weekdayTallies[4], tally(2, of: 2), "today counts once it is done")
    }

    // MARK: - Momentum and the week so far

    /// Last week all done; Monday, before the check-in. This week has nothing to count yet, so
    /// there is no momentum — 1.4.1 (23) counted today as a miss: "Down vs last week (100% → 0%)".
    func testMondayBeforeTheCheckInHasNoMomentum() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 1), through: day(5, 31)))
        let s = stats(h, today: day(6, 1))

        XCTAssertEqual(s.completionRate(from: day(6, 1), to: day(6, 1)), 0, "what the old momentum read")
        XCTAssertNil(s.thisWeekRate)
        XCTAssertEqual(s.lastWeekRate, 1)
        XCTAssertNil(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate))
    }

    /// The same Monday after the check-in: level with last week, and it reads "Level with last
    /// week" (RELEASE-1.4.2.md D7). Changed on purpose in 1.4.2: until then a level week was
    /// `isUp` and read "Up vs last week (100% → 100%)".
    func testMondayAfterTheCheckInIsLevelWithLastWeek() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 1), through: day(6, 1)))
        let s = stats(h, today: day(6, 1))

        XCTAssertEqual(s.thisWeekRate, 1)
        let momentum = StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate)
        XCTAssertEqual(momentum, StatsInsights.Momentum(was: 100, now: 100))
        XCTAssertEqual(momentum?.direction, .level)
        XCTAssertEqual(momentum?.isUp, false, "level is not up (D7)")
        // Insights waits for 4 counted days before it compares (pre-freeze review A4): one day
        // against a whole week is not a comparison.
        XCTAssertNil(StatsInsights.momentum(for: s))
        XCTAssertFalse(StatsInsights.insightLines(for: s).contains(.momentum(StatsInsights.Momentum(was: 100, now: 100))))
    }

    /// Up and down are strict, in the printed percents: 66.9% against 66.1% is level (both 66%).
    func testMomentumDirectionIsStrictInThePrintedPercents() {
        XCTAssertEqual(StatsInsights.momentum(thisWeek: 0.6, lastWeek: 0.5)?.direction, .up)
        XCTAssertEqual(StatsInsights.momentum(thisWeek: 0.5, lastWeek: 0.6)?.direction, .down)
        XCTAssertEqual(StatsInsights.momentum(thisWeek: 0.669, lastWeek: 0.661)?.direction, .level)
        XCTAssertEqual(StatsInsights.Momentum(was: 50, now: 51).isUp, true)
        XCTAssertEqual(StatsInsights.Momentum(was: 51, now: 50).isUp, false)
    }

    /// Midweek, today not done yet: the week so far ends yesterday. Monday and Tuesday done is
    /// 100%, not 67%; a missed Tuesday is a real 50%, and down.
    func testAnUnfinishedTodayIsNotAMissMidweek() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 25), through: day(6, 2)))
        XCTAssertEqual(stats(h, today: day(6, 3)).thisWeekRate, 1)

        let missed = habit(created: day(5, 1))
        checkIn(missed, on: days(day(5, 25), through: day(6, 1)))
        let s = stats(missed, today: day(6, 3))
        XCTAssertEqual(s.thisWeekRate, 0.5)
        XCTAssertEqual(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate),
                       StatsInsights.Momentum(was: 100, now: 50))
    }

    /// "3 times a week", met last week; Monday before the check-in has nothing to count, and the
    /// check-in alone is on track: nothing is owed yet.
    func testATimesPerWeekMondayWaitsForTheCheckIn() {
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
        checkIn(h, on: [day(5, 25), day(5, 27), day(5, 29)])
        XCTAssertNil(stats(h, today: day(6, 1)).thisWeekRate)

        checkIn(h, on: [day(6, 1)])
        let s = stats(h, today: day(6, 1))
        XCTAssertEqual(s.thisWeekRate ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate),
                       StatsInsights.Momentum(was: 100, now: 100))
    }

    /// "3 times a week" done Wednesday, Friday and Sunday, last week and this: on every day of this
    /// week, before and after the day's check-in, the week so far is never down. bab8acf spread the
    /// goal over the days counted (`weeklyGoalRate`) and read Tuesday 0%, Thursday 77%, Friday
    /// before the check-in 58% and Sunday before it 77%: "Down vs last week" six days of seven.
    func testATimesPerWeekUserOnTrackIsNeverDown() {
        let checkIns = [day(5, 27), day(5, 29), day(5, 31), day(6, 3), day(6, 5), day(6, 7)]
        for today in days(day(6, 1), through: day(6, 7)) {
            for doneToday in [false, true] where !doneToday || checkIns.contains(today) {
                let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
                checkIn(h, on: checkIns.filter { doneToday ? $0 <= today : $0 < today })
                let s = stats(h, today: today)
                let what = "\(today), done today: \(doneToday)"
                XCTAssertEqual(s.lastWeekRate, 1, what)
                if let rate = s.thisWeekRate { XCTAssertEqual(rate, 1, what) }
                // Never down; level (100% → 100%) since D7 reads "Level", no longer `isUp`.
                XCTAssertNotEqual(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate)?.direction,
                                  .down, what)
            }
        }
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
        checkIn(h, on: Array(checkIns.prefix(3)))
        XCTAssertEqual(stats(h, today: day(6, 2)).completionRate(from: day(6, 1), to: day(6, 1)), 0,
                       "what bab8acf read on Tuesday")
    }

    /// The same goal, nothing done this week: owed is only what can no longer be made up. Friday
    /// morning three days are left for three check-ins, so nothing is owed yet; on Saturday one of
    /// them is missed for good, and a Saturday check-in covers one of the two owed by Sunday.
    func testATimesPerWeekWeekOwesOnlyWhatCanNoLongerBeMadeUp() {
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
        checkIn(h, on: [day(5, 27), day(5, 29), day(5, 31)])
        XCTAssertNil(stats(h, today: day(6, 5)).thisWeekRate)

        let saturday = stats(h, today: day(6, 6))
        XCTAssertEqual(saturday.thisWeekRate, 0)
        XCTAssertEqual(StatsInsights.momentum(thisWeek: saturday.thisWeekRate, lastWeek: saturday.lastWeekRate),
                       StatsInsights.Momentum(was: 100, now: 0))

        checkIn(h, on: [day(6, 6)])
        XCTAssertEqual(stats(h, today: day(6, 6)).thisWeekRate ?? 0, 0.5, accuracy: 0.0001)
    }

    /// Counted to its Sunday, this week's rate is the one it keeps as last week (`weeklyGoalRate`):
    /// two of three. A habit created on Thursday owes its share of the goal from then, 3 × 4 ÷ 7,
    /// as `weeklyGoalRate` counts that week: nothing owed on Saturday morning, and one Sunday
    /// check-in is 7/12.
    func testATimesPerWeekWeekCountedToItsSundayKeepsItsRate() {
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
        checkIn(h, on: [day(6, 6), day(6, 7)])
        let sunday = stats(h, today: day(6, 7))
        XCTAssertEqual(sunday.thisWeekRate ?? 0, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(sunday.thisWeekRate, stats(h, today: day(6, 8)).lastWeekRate)

        let new = habit(.timesPerWeek, timesPerWeek: 3, created: day(6, 4))
        XCTAssertNil(stats(new, today: day(6, 6)).thisWeekRate, "Saturday: two days left for its share")
        checkIn(new, on: [day(6, 7)])
        let created = stats(new, today: day(6, 7))
        XCTAssertEqual(created.thisWeekRate ?? 0, 7.0 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(created.thisWeekRate, stats(new, today: day(6, 8)).lastWeekRate)
    }

    /// A habit created this Wednesday did not exist last week: no momentum. 1.4.1 (23) said "Up vs
    /// last week (0% → 100%)".
    func testAHabitNewThisWeekHasNoMomentum() {
        let h = habit(created: day(6, 3))
        checkIn(h, on: [day(6, 3)])
        let s = stats(h, today: day(6, 4))

        XCTAssertEqual(s.thisWeekRate, 1)
        XCTAssertNil(s.lastWeekRate)
        XCTAssertNil(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate))
        XCTAssertNil(StatsInsights.momentum(thisWeek: 0, lastWeek: 0), "both 0%: nothing to say, as before")
    }

    // MARK: - 8-week Trend

    /// Created Thursday 07-02, today Wednesday 07-22, the eight weeks from Monday 06-01. The four
    /// weeks before the habit existed have nothing to count — 1.4.1 (23) drew each as a grey bar
    /// marked 0. Its first week counts from its creation day; a week it missed is still 0%, not
    /// "not started"; and this week waits for today.
    func testTheTrendShowsTheWeeksBeforeAHabitAsNotStarted() {
        let h = habit(created: day(7, 2))
        checkIn(h, on: days(day(7, 2), through: day(7, 12)) + days(day(7, 20), through: day(7, 21)))
        let s = stats(h, today: day(7, 22))
        let mondays = (0..<8).map { utc.date(byAdding: .day, value: 7 * $0, to: day(6, 1))! }

        XCTAssertEqual(mondays.map { s.countedRate(ofWeekStarting: $0) }, [nil, nil, nil, nil, 1, 1, 0, 1])
        XCTAssertEqual(mondays.map { s.endsBeforeStart(weekStarting: $0) },
                       [true, true, true, true, false, false, false, false], "only these are \"Not started\"")
        XCTAssertEqual(s.completionRate(from: day(6, 1), to: day(6, 7)), 0, "what the old Trend drew")
    }

    /// Monday 07-20 before the check-in: this week has nothing to count yet, but the habit has run
    /// since 07-02, so the week is not one before its start (bab8acf spoke "Not started" for it).
    func testThisWeekWithNothingCountedIsNotBeforeTheStart() {
        let h = habit(created: day(7, 2))
        checkIn(h, on: days(day(7, 2), through: day(7, 19)))
        let s = stats(h, today: day(7, 20))

        XCTAssertNil(s.countedRate(ofWeekStarting: day(7, 20)))
        XCTAssertFalse(s.endsBeforeStart(weekStarting: day(7, 20)))
        XCTAssertTrue(s.endsBeforeStart(weekStarting: day(6, 22)), "06-22 to 06-28")
        XCTAssertFalse(s.endsBeforeStart(weekStarting: day(6, 29)), "the week it was created in")
    }

    /// Mon/Wed only, created on a Thursday: nothing of that week was due, so it has nothing to
    /// count, though the habit existed in it; the next week counts.
    func testACreationWeekWithNothingDueHasNothingToCount() {
        let h = habit(.specificDays, activeDays: (1 << 1) | (1 << 3), created: day(6, 4))
        checkIn(h, on: [day(6, 8), day(6, 10)])
        let s = stats(h, today: day(6, 12))

        XCTAssertNil(s.countedRate(ofWeekStarting: day(6, 1)))
        XCTAssertFalse(s.endsBeforeStart(weekStarting: day(6, 1)))
        XCTAssertEqual(s.countedRate(ofWeekStarting: day(6, 8)), 1)
    }

    /// "5 times a week" created on a Wednesday owes 5 × 5 ÷ 7 that week, so one check-in is
    /// 0.27999999999999997 and two 0.5599999999999999. The Trend prints the week as the review's
    /// row does (`StatsInsights.percent`): 28 and 56, where its bare `Int(rate * 100)` printed 27
    /// and 55 beside the review's 28 and 56 (second review round, S3).
    func testATimesPerWeekCreationWeekPrintsItsWholePercent() {
        let one = habit(.timesPerWeek, timesPerWeek: 5, created: day(6, 3))
        checkIn(one, on: [day(6, 3)])
        let two = habit(.timesPerWeek, timesPerWeek: 5, created: day(6, 3))
        checkIn(two, on: [day(6, 3), day(6, 4)])

        let rates = [one, two].map { stats($0, today: day(6, 9)).countedRate(ofWeekStarting: day(6, 1)) }
        XCTAssertEqual(rates.map { $0.map { Int($0 * 100) } }, [27, 55], "the float the bare print truncated")
        XCTAssertEqual(rates.map { $0.map(StatsInsights.percent) }, [28, 56])
    }

    /// Today's ring, its card and the widgets print done of due (RELEASE-1.5.2.md S3.1). A bare
    /// `Int(rate * 100)` printed 57 for 29 of 50.
    func testEveryDoneOfDuePrintsItsWholePercent() {
        XCTAssertEqual(Int(29.0 / 50.0 * 100), 57, "the float the bare print truncated")
        for due in 1...100 {
            for done in 0...due {
                XCTAssertEqual(StatsInsights.percent(Double(done) / Double(due)), done * 100 / due, "\(done) of \(due)")
            }
        }
    }

    // MARK: - D7: Pro is right in its first week (RELEASE-1.4.2.md)
    //
    // Insights' D7 rules: the weekday line's 12-week window, minimums and gap; the record line;
    // the order and the cap; why the card has nothing to say; Strength's tiles for a young habit;
    // the PRO chip's contrast. Run in Tokyo and Los Angeles (TZ=…): the stats are UTC day-keys,
    // and the one instant-based case keys its instants in the zone the tests run in.

    private typealias Extremes = StatsInsights.WeekdayExtremes
    private typealias Gap = StatsInsights.RecordGap

    /// The weekday line's rule over `tallies` (daily unless given): D7's minimums.
    private func line(_ tallies: [Int: StatsInsights.WeekdayTally], schedule: HabitSchedule = .daily,
                      mask: Int = 127) -> Extremes {
        StatsInsights.weekdayExtremes(tallies, schedule: schedule, activeDaysMask: mask,
                                      minimumDue: StatsInsights.weekdayMinimumDue,
                                      minimumGap: StatsInsights.weekdayMinimumGap)
    }

    /// The named day is at least 15 points from every other scheduled weekday: exactly 15
    /// passes, 14 fails, for the strongest and the toughest, compared exactly (unlike
    /// denominators, and a fraction that is near 15 only once rounded).
    func testTheWeekdayLineNeedsAGapOfFifteenPoints() {
        XCTAssertEqual(StatsInsights.weekdayMinimumGap, 15)
        // Monday 100%, every other day 85%: exactly 15 above the runner-up.
        var t = week(Array(repeating: tally(17, of: 20), count: 7))
        t[2] = tally(20, of: 20)
        XCTAssertEqual(line(t), Extremes(strongest: 2, toughest: nil))
        // 100% against 86%: 14.
        t = week(Array(repeating: tally(43, of: 50), count: 7))
        t[2] = tally(50, of: 50)
        XCTAssertEqual(line(t), none)
        XCTAssertEqual(StatsInsights.weekdayExtremes(t, schedule: .daily, activeDaysMask: 127).strongest, 2,
                       "without the gap it would be named")
        // Friday 70% against 85%: exactly 15 below the next-lowest; 71% is 14.
        t = week(Array(repeating: tally(85, of: 100), count: 7))
        t[6] = tally(70, of: 100)
        XCTAssertEqual(line(t), Extremes(strongest: nil, toughest: 6))
        t[6] = tally(71, of: 100)
        XCTAssertEqual(line(t), none)
        // Unlike denominators, exactly 15: 12 of 12 against 17 of 20.
        t = week(Array(repeating: tally(17, of: 20), count: 7))
        t[2] = tally(12, of: 12)
        XCTAssertEqual(line(t).strongest, 2)
        // 7 of 7 against 6 of 7 is 14.29 points: not 15.
        t = week(Array(repeating: tally(6, of: 7), count: 7))
        t[2] = tally(7, of: 7)
        XCTAssertEqual(line(t), none)
        // Against every other day, not the average: Monday 100%, Tuesday 90%, the rest 50%.
        t = week(Array(repeating: tally(10, of: 20), count: 7))
        t[2] = tally(20, of: 20)
        t[3] = tally(18, of: 20)
        XCTAssertNil(line(t).strongest, "10 points above the runner-up")
    }

    /// Every scheduled weekday due at least 4 times in the window, or no weekday line: 3 fails.
    /// For specific days only the scheduled weekdays count.
    func testTheWeekdayLineNeedsFourDueOfEveryScheduledWeekday() {
        XCTAssertEqual(StatsInsights.weekdayMinimumDue, 4)
        var t = week(Array(repeating: tally(4, of: 4), count: 7))
        t[3] = tally(0, of: 4)
        XCTAssertEqual(line(t), Extremes(strongest: nil, toughest: 3))
        t[1] = tally(3, of: 3)   // Sunday due only 3 times
        XCTAssertEqual(line(t), none)

        let mwf = [2: tally(4, of: 4), 4: tally(4, of: 4), 6: tally(1, of: 4)]
        XCTAssertEqual(line(mwf, schedule: .specificDays, mask: monWedFriMask), Extremes(strongest: nil, toughest: 6))
        var short = mwf
        short[4] = tally(3, of: 3)
        XCTAssertEqual(line(short, schedule: .specificDays, mask: monWedFriMask), none)
        XCTAssertEqual(line(week(Array(repeating: tally(0, of: 12), count: 7)), schedule: .timesPerWeek), none)
    }

    /// The same rule from a habit's own days: daily from Monday 06-01, every Tuesday missed, on
    /// Sunday 06-28. Before the check-in the window holds three Sundays: no weekday line. After
    /// it, four of every weekday: "Toughest on Tuesday". The card then has exactly D7's three
    /// lines in D7's order: 1 day from the record of 6, level with last week, Tuesday.
    func testThreeOrFourDueOccurrencesFromAHabitsDays() {
        let h = habit(created: day(6, 1))
        let tuesdays = [day(6, 2), day(6, 9), day(6, 16), day(6, 23)]
        checkIn(h, on: days(day(6, 1), through: day(6, 27)).filter { !tuesdays.contains($0) })
        let before = stats(h, today: day(6, 28))
        XCTAssertEqual(before.recentWeekdayTallies[1], tally(3, of: 3))
        XCTAssertEqual(StatsInsights.recentWeekdayExtremes(of: before), none)
        XCTAssertEqual(StatsInsights.insightLines(for: before),
                       [.record(Gap(away: 2, record: 6), inWeeks: false), .momentum(StatsInsights.Momentum(was: 85, now: 83))])

        checkIn(h, on: [day(6, 28)])
        let after = stats(h, today: day(6, 28))
        XCTAssertEqual(after.recentWeekdayTallies[1], tally(4, of: 4))
        XCTAssertEqual(StatsInsights.recentWeekdayExtremes(of: after), Extremes(strongest: nil, toughest: 3))
        XCTAssertEqual(StatsInsights.insightLines(for: after),
                       [.record(Gap(away: 1, record: 6), inWeeks: false),
                        .momentum(StatsInsights.Momentum(was: 85, now: 85)), .toughest(3)])
        XCTAssertNil(StatsInsights.emptyState(for: after))
    }

    /// Only the last 12 weeks: daily since Monday 01-05, on Monday 06-15 (counted through Sunday
    /// 06-14, so the window is 03-23 to 06-14). One habit missed every Tuesday until 03-15, the
    /// other did only Fridays until then; both have done every day since 03-16. All time, Tuesday
    /// is the toughest and Friday the strongest, by far more than 15 points; in the window every
    /// weekday is 100%, so neither habit has a weekday line.
    func testTheWeekdayLineIgnoresAPatternOlderThanTwelveWeeks() {
        let recent = days(day(3, 16), through: day(6, 14))
        let old = days(day(1, 5), through: day(3, 15))
        let weekday = { (d: Date) in HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: d)) }
        let weak = habit(created: day(1, 5))
        checkIn(weak, on: old.filter { weekday($0) != 3 } + recent)
        let strong = habit(created: day(1, 5))
        checkIn(strong, on: old.filter { weekday($0) == 6 } + recent)

        for (h, allTime) in [(weak, Extremes(strongest: nil, toughest: 3)), (strong, Extremes(strongest: 6, toughest: nil))] {
            let s = stats(h, today: day(6, 15))
            XCTAssertEqual(line(s.weekdayTallies), allTime, "the all-time tally would say so")
            XCTAssertEqual(Set(s.recentWeekdayTallies.values.map { "\($0.done)/\($0.due)" }), ["12/12"])
            XCTAssertEqual(StatsInsights.recentWeekdayExtremes(of: s), none)
            XCTAssertFalse(StatsInsights.insightLines(for: s).contains { line in
                switch line {
                case .strongest, .toughest: return true
                case .record, .momentum: return false
                }
            })
        }
    }

    /// Only while the run is open, is not the record, and is 1…7 away.
    func testTheRecordLinesRule() {
        XCTAssertEqual(StatsInsights.recordLineReach, 7)
        XCTAssertNil(StatsInsights.recordGap(current: 0, best: 5), "no open run")
        XCTAssertNil(StatsInsights.recordGap(current: 5, best: 5), "the run is the record")
        XCTAssertEqual(StatsInsights.recordGap(current: 19, best: 20), Gap(away: 1, record: 20))
        XCTAssertEqual(StatsInsights.recordGap(current: 13, best: 20), Gap(away: 7, record: 20))
        XCTAssertNil(StatsInsights.recordGap(current: 12, best: 20), "8 away")
    }

    private func recordLine(_ s: HabitStats) -> StatsInsights.InsightLine? {
        StatsInsights.insightLines(for: s).first { if case .record = $0 { return true } else { return false } }
    }

    /// Daily from Friday 05-01: a 10-day record (05-01 to 05-10), 05-11 missed, then a new run.
    func testTheRecordLineFromADailyHabit() {
        let seven = habit(created: day(5, 1))
        checkIn(seven, on: days(day(5, 1), through: day(5, 10)) + days(day(5, 12), through: day(5, 14)))
        let open = stats(seven, today: day(5, 15))   // today not done yet: the run of 3 is open
        XCTAssertEqual(open.currentStreak(), 3)
        XCTAssertEqual(open.bestStreak, 10)
        XCTAssertEqual(recordLine(open), .record(Gap(away: 7, record: 10), inWeeks: false))
        XCTAssertEqual(StatsInsights.insightLines(for: open).first, recordLine(open), "the record line comes first")

        let closed = stats(seven, today: day(5, 16))   // 05-15 missed: the run ended
        XCTAssertEqual(closed.currentStreak(), 0)
        XCTAssertNil(recordLine(closed))

        let eight = habit(created: day(5, 1))
        checkIn(eight, on: days(day(5, 1), through: day(5, 10)) + days(day(5, 12), through: day(5, 13)))
        XCTAssertNil(recordLine(stats(eight, today: day(5, 14))), "2 of 10: 8 away")

        let equal = habit(created: day(5, 1))
        checkIn(equal, on: days(day(5, 1), through: day(5, 10)) + days(day(5, 12), through: day(5, 21)))
        let level = stats(equal, today: day(5, 22))
        XCTAssertEqual(level.currentStreak(), level.bestStreak)
        XCTAssertNil(recordLine(level), "a run equal to the record is the record")
    }

    /// Times-per-week counts weeks: 3 a week from Monday 03-02, met five weeks running, the week
    /// of 04-06 missed, met the weeks of 04-13 and 04-20; on Wednesday 04-29 with nothing yet
    /// this week (not a miss yet) the run is 2 weeks, 3 from the record of 5.
    func testTheRecordLineCountsWeeksForTimesPerWeek() {
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(3, 2))
        let mondays = [day(3, 2), day(3, 9), day(3, 16), day(3, 23), day(3, 30), day(4, 13), day(4, 20)]
        checkIn(h, on: mondays.flatMap { m in [0, 2, 4].map { utc.date(byAdding: .day, value: $0, to: m)! } })
        let s = stats(h, today: day(4, 29))
        XCTAssertEqual(s.currentStreak(), 2)
        XCTAssertEqual(s.bestStreak, 5)
        XCTAssertEqual(recordLine(s), .record(Gap(away: 3, record: 5), inWeeks: true))
    }

    /// Record, momentum, then the weekday line (strongest before toughest); never more than 3.
    func testAtMostThreeLinesInOrder() {
        XCTAssertEqual(StatsInsights.maximumInsightLines, 3)
        let gap = Gap(away: 2, record: 9)
        let up = StatsInsights.Momentum(was: 50, now: 80)
        let both = Extremes(strongest: 2, toughest: 6)
        XCTAssertEqual(StatsInsights.insightLines(record: gap, inWeeks: false, momentum: up, weekdays: both),
                       [.record(gap, inWeeks: false), .momentum(up), .strongest(2)], "the toughest day is the fourth")
        XCTAssertEqual(StatsInsights.insightLines(record: nil, inWeeks: false, momentum: up, weekdays: both),
                       [.momentum(up), .strongest(2), .toughest(6)])
        XCTAssertEqual(StatsInsights.insightLines(record: gap, inWeeks: true, momentum: nil, weekdays: both),
                       [.record(gap, inWeeks: true), .strongest(2), .toughest(6)])
        XCTAssertEqual(StatsInsights.insightLines(record: gap, inWeeks: false, momentum: up,
                                                  weekdays: Extremes(strongest: nil, toughest: 6)),
                       [.record(gap, inWeeks: false), .momentum(up), .toughest(6)])
        XCTAssertEqual(StatsInsights.insightLines(record: nil, inWeeks: false, momentum: nil, weekdays: none), [])
    }

    /// The first full Monday-to-Sunday week on or after the start, ended. Started on a Monday,
    /// that is its own first week, read from the next Monday; on a Sunday, the week after; on a
    /// Tuesday, the following Monday's week, 13 days later.
    func testTheFirstFullWeekEdges() {
        let monday = HabitStats.dayNumber(ofKey: day(6, 1))
        XCTAssertFalse(StatsInsights.hasHadFullWeek(startDay: monday, today: monday), "its first day")
        XCTAssertFalse(StatsInsights.hasHadFullWeek(startDay: monday, today: monday + 6), "its Sunday")
        XCTAssertTrue(StatsInsights.hasHadFullWeek(startDay: monday, today: monday + 7), "the next Monday")
        XCTAssertFalse(StatsInsights.hasHadFullWeek(startDay: monday - 1, today: monday + 6), "a Sunday start")
        XCTAssertTrue(StatsInsights.hasHadFullWeek(startDay: monday - 1, today: monday + 7))
        XCTAssertFalse(StatsInsights.hasHadFullWeek(startDay: monday + 1, today: monday + 13), "a Tuesday start")
        XCTAssertTrue(StatsInsights.hasHadFullWeek(startDay: monday + 1, today: monday + 14))
    }

    /// A habit started Wednesday 06-03 with nothing to say reads "after your first full week"
    /// until its first full week (06-08 to 06-14) ends. Then, Monday 06-15 to Thursday 06-18
    /// before the check-in, with fewer than 4 days of the week counted, "nothing to compare yet
    /// this week" (pre-freeze review A4: momentum waits for 4 counted days); from Friday, with
    /// this week counted (0%), "not enough recent check-ins". A Monday start and a backdated start
    /// count from their start day. The empty state never replaces a real line: the same start
    /// with every day done has momentum from its fourth counted day.
    func testInsightsWaitForTheFirstFullWeek() {
        let h = habit(created: day(6, 3))
        let cases: [(Date, StatsInsights.EmptyState)] = [
            (day(6, 3), .beforeFirstFullWeek), (day(6, 7), .beforeFirstFullWeek), (day(6, 8), .beforeFirstFullWeek),
            (day(6, 14), .beforeFirstFullWeek), (day(6, 15), .nothingToCompareYetThisWeek),
            (day(6, 16), .nothingToCompareYetThisWeek), (day(6, 18), .nothingToCompareYetThisWeek),
            (day(6, 19), .notEnoughRecentCheckIns), (day(7, 3), .notEnoughRecentCheckIns),
        ]
        for (today, expected) in cases {
            let s = stats(h, today: today)
            XCTAssertEqual(StatsInsights.insightLines(for: s), [], "\(today)")
            XCTAssertEqual(StatsInsights.emptyState(for: s), expected, "\(today)")
        }

        let monday = habit(created: day(6, 1))
        XCTAssertEqual(StatsInsights.emptyState(for: stats(monday, today: day(6, 7))), .beforeFirstFullWeek)
        XCTAssertEqual(StatsInsights.emptyState(for: stats(monday, today: day(6, 8))), .nothingToCompareYetThisWeek)
        XCTAssertEqual(StatsInsights.emptyState(for: stats(monday, today: day(6, 9))), .nothingToCompareYetThisWeek)
        XCTAssertEqual(StatsInsights.emptyState(for: stats(monday, today: day(6, 12))), .notEnoughRecentCheckIns)

        // Created 06-10 with a check-in on Monday 06-01: it started on 06-01.
        let backdated = habit(created: day(6, 10))
        checkIn(backdated, on: [day(6, 1)])
        let early = stats(backdated, today: day(6, 8))
        XCTAssertEqual(early.startDay, day(6, 1))
        XCTAssertEqual(StatsInsights.emptyState(for: early), .nothingToCompareYetThisWeek, "past its first full week")

        let active = habit(created: day(6, 3))
        checkIn(active, on: days(day(6, 3), through: day(6, 11)))
        let s = stats(active, today: day(6, 12))
        XCTAssertEqual(StatsInsights.insightLines(for: s), [.momentum(StatsInsights.Momentum(was: 100, now: 100))])
        XCTAssertNil(StatsInsights.emptyState(for: s))
    }

    /// `today` as an instant, keyed in the zone the tests run in: Sunday 06-07 23:59 local is
    /// still the first week of a Monday 06-01 start; Monday 06-08 00:01 local is past it.
    func testTheFirstFullWeekKeysTodayInTheUsersZone() {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        let sundayNight = local.date(from: DateComponents(year: 2026, month: 6, day: 7, hour: 23, minute: 59))!
        let mondayMorning = local.date(from: DateComponents(year: 2026, month: 6, day: 8, hour: 0, minute: 1))!
        for rate in [nil, 0, 0.5] as [Double?] {
            XCTAssertEqual(StatsInsights.emptyState(startDay: day(6, 1), today: sundayNight, calendar: local,
                                                    thisWeekRate: rate), .beforeFirstFullWeek)
        }
        XCTAssertEqual(StatsInsights.emptyState(startDay: day(6, 1), today: mondayMorning, calendar: local,
                                                thisWeekRate: nil), .nothingToCompareYetThisWeek)
        XCTAssertEqual(StatsInsights.emptyState(startDay: day(6, 1), today: mondayMorning, calendar: local,
                                                thisWeekRate: 0), .notEnoughRecentCheckIns)
    }

    /// The three empty states, pure: before the first full week whatever this week holds; after
    /// it, "nothing to compare yet this week" while this week has nothing counted, and "not
    /// enough recent check-ins" once it has (0% or more).
    func testTheThreeEmptyStates() {
        let start = day(6, 3)   // a Wednesday: the first full week is 06-08 to 06-14
        func state(_ today: Date, _ rate: Double?) -> StatsInsights.EmptyState {
            StatsInsights.emptyState(startDay: start, today: today, calendar: utc, thisWeekRate: rate)
        }
        for rate in [nil, 0, 1] as [Double?] {
            XCTAssertEqual(state(day(6, 14), rate), .beforeFirstFullWeek, "\(String(describing: rate))")
        }
        XCTAssertEqual(state(day(6, 15), nil), .nothingToCompareYetThisWeek)
        XCTAssertEqual(state(day(6, 20), nil), .nothingToCompareYetThisWeek, "a weekend habit on Saturday")
        XCTAssertEqual(state(day(6, 15), 0), .notEnoughRecentCheckIns)
        XCTAssertEqual(state(day(6, 17), 1), .notEnoughRecentCheckIns)
        // Counted but not comparable yet (A4): nothing to compare yet, after the first full week only.
        XCTAssertEqual(StatsInsights.emptyState(startDay: start, today: day(6, 17), calendar: utc, thisWeekRate: 1,
                                                thisWeekComparable: false), .nothingToCompareYetThisWeek)
        XCTAssertEqual(StatsInsights.emptyState(startDay: start, today: day(6, 14), calendar: utc, thisWeekRate: 1,
                                                thisWeekComparable: false), .beforeFirstFullWeek)
    }

    /// A user who never misses is never told they don't check in enough (W5 review). With no
    /// record to chase and no weak day, momentum is their only line, and it is nil whenever this
    /// week has nothing counted yet:
    /// - daily, on Monday 06-15 before the check-in;
    /// - Saturday–Sunday only, Monday to Friday (and Saturday before the check-in);
    /// - 3 times a week (Mon/Wed/Fri), on Monday before the check-in.
    /// Each reads "Nothing to compare yet this week"; so does the daily habit after Monday's
    /// check-in (1 counted day, pre-freeze review A4).
    func testAUserWhoNeverMissesHasNothingToCompareYetThisWeek() {
        let daily = habit(created: day(5, 4))
        checkIn(daily, on: days(day(5, 4), through: day(6, 14)))
        let monday = stats(daily, today: day(6, 15))
        XCTAssertNil(monday.thisWeekRate)
        XCTAssertEqual(StatsInsights.insightLines(for: monday), [])
        XCTAssertEqual(StatsInsights.emptyState(for: monday), .nothingToCompareYetThisWeek)
        checkIn(daily, on: [day(6, 15)])
        XCTAssertEqual(StatsInsights.insightLines(for: stats(daily, today: day(6, 15))), [])
        XCTAssertEqual(StatsInsights.emptyState(for: stats(daily, today: day(6, 15))), .nothingToCompareYetThisWeek)

        let weekend = habit(.specificDays, activeDays: (1 << 0) | (1 << 6), created: day(5, 4))
        checkIn(weekend, on: days(day(5, 4), through: day(6, 14)).filter {
            [1, 7].contains(HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)))
        })
        for today in days(day(6, 15), through: day(6, 20)) {
            let s = stats(weekend, today: today)
            XCTAssertEqual(StatsInsights.insightLines(for: s), [], "\(today)")
            XCTAssertEqual(StatsInsights.emptyState(for: s), .nothingToCompareYetThisWeek, "\(today)")
        }

        let thrice = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 4))
        checkIn(thrice, on: days(day(5, 4), through: day(6, 14)).filter {
            [2, 4, 6].contains(HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)))
        })
        let early = stats(thrice, today: day(6, 15))
        XCTAssertEqual(StatsInsights.insightLines(for: early), [])
        XCTAssertEqual(StatsInsights.emptyState(for: early), .nothingToCompareYetThisWeek)
    }

    /// An old habit gone quiet: daily from Monday 03-02, done every day through Sunday 05-17,
    /// nothing since; on Friday 06-05 (4 counted days: on Wednesday it has nothing to compare
    /// yet, A4). Last week and this week so far are both 0%, so there is
    /// no momentum; the window's weekdays are 75–83%, under the gap; no open run. It reads "Not
    /// enough recent check-ins to compare", never "after your first full week".
    func testAnOldHabitWithTwoZeroWeeksHasNotEnoughRecentCheckIns() {
        let h = habit(created: day(3, 2))
        checkIn(h, on: days(day(3, 2), through: day(5, 17)))
        let s = stats(h, today: day(6, 5))
        XCTAssertEqual(s.lastWeekRate, 0)
        XCTAssertEqual(s.thisWeekRate, 0)
        XCTAssertEqual(StatsInsights.emptyState(for: stats(h, today: day(6, 3))), .nothingToCompareYetThisWeek)
        XCTAssertEqual(s.countedRate(ofWeekStarting: day(5, 18)), 0)
        XCTAssertNil(StatsInsights.momentum(thisWeek: s.thisWeekRate, lastWeek: s.lastWeekRate))
        XCTAssertEqual(StatsInsights.insightLines(for: s), [])
        XCTAssertEqual(StatsInsights.emptyState(for: s), .notEnoughRecentCheckIns)
    }

    /// One "Since start" up to 30 days; 30-Day Change and Since start to 90, unless they are the
    /// same number; then 30 and 90.
    func testAYoungHabitsStrengthTiles() {
        func tiles(_ age: Int, _ thirty: Int = 5, _ since: Int = 40) -> [StatsInsights.StrengthChange] {
            StatsInsights.strengthChanges(ageInDays: age, thirtyDayChange: thirty, sinceStartChange: since,
                                          ninetyDayChange: 12)
        }
        XCTAssertEqual(tiles(0), [.sinceStart])
        XCTAssertEqual(tiles(30), [.sinceStart])
        XCTAssertEqual(tiles(31), [.thirtyDays, .sinceStart])
        XCTAssertEqual(tiles(90), [.thirtyDays, .sinceStart])
        XCTAssertEqual(tiles(91), [.thirtyDays, .ninetyDays])
        XCTAssertEqual(tiles(45, 40, 40), [.sinceStart], "two equal tiles are one")
        XCTAssertEqual(tiles(91, 40, 40), [.thirtyDays, .ninetyDays], "past 90 the 90-day change replaces Since start")

        // Daily from 05-01, every day done through 05-30. On 05-31 (30 days old) before the
        // check-in, a 30-day change would reach the day before the start and equal Since start:
        // one tile. From 06-01 (31 days) its window starts at the start day: two different tiles.
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 1), through: day(5, 30)))
        let thirty = stats(h, today: day(5, 31))
        XCTAssertEqual(StatsInsights.ageInDays(startDay: thirty.startDay, today: thirty.today, calendar: utc), 30)
        XCTAssertEqual(StatsInsights.strengthChanges(for: thirty), [.sinceStart])
        XCTAssertEqual(StatsInsights.displayedChange(current: thirty.strength, baseline: thirty.strength - thirty.strengthDelta30),
                       StatsInsights.displayedChangeSinceStart(of: thirty), "why it is one tile")

        let older = stats(h, today: day(6, 1))
        XCTAssertEqual(StatsInsights.strengthChanges(for: older), [.thirtyDays, .sinceStart])
        XCTAssertEqual(StatsInsights.strengthAtStart(of: older), 0, "the walk starts from 0")
        let sinceStart = StatsInsights.displayedChangeSinceStart(of: older)
        XCTAssertEqual(sinceStart, HabitScore.displayValue(older.strength))
        XCTAssertLessThan(StatsInsights.displayedChange(current: older.strength, baseline: older.strength - older.strengthDelta30),
                          sinceStart, "the 30-day window starts after the first day's gain")

        // The start is the start day, not the creation day: created 06-10, backdated to 05-01
        // and done every day since.
        let backdated = habit(created: day(6, 10))
        checkIn(backdated, on: days(day(5, 1), through: day(6, 14)))
        XCTAssertEqual(StatsInsights.strengthChanges(for: stats(backdated, today: day(6, 15))), [.thirtyDays, .sinceStart])
        XCTAssertEqual(StatsInsights.strengthChanges(for: stats(habit(created: day(1, 5)), today: day(6, 15))),
                       [.thirtyDays], "past 90 days, never used: +0 and +0 are one tile (A5)")
    }

    /// A dormant start (W5 review): daily from 05-01, nothing until 05-20, every day since; on
    /// 06-15, 45 days old. The 30-day window starts 05-15, when the score was still 0, so the
    /// 30-day change is everything since the start: the same number as Since start, and only
    /// Since start is shown. The same for a specific-days habit created on a rest day whose first
    /// weeks went unused.
    func testADormantStartShowsOneStrengthTile() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 20), through: day(6, 14)))
        let s = stats(h, today: day(6, 15))
        XCTAssertEqual(StatsInsights.ageInDays(startDay: s.startDay, today: s.today, calendar: utc), 45)
        let thirty = StatsInsights.displayedChange(current: s.strength, baseline: s.strength - s.strengthDelta30)
        XCTAssertEqual(thirty, StatsInsights.displayedChangeSinceStart(of: s))
        XCTAssertGreaterThan(thirty, 0)
        XCTAssertEqual(StatsInsights.strengthChanges(for: s), [.sinceStart])

        // Mon/Wed/Fri, created Saturday 05-02 (a rest day), first done Monday 05-18.
        let restDay = habit(.specificDays, activeDays: monWedFriMask, created: day(5, 2))
        checkIn(restDay, on: days(day(5, 18), through: day(6, 14)).filter {
            [2, 4, 6].contains(HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)))
        })
        XCTAssertEqual(StatsInsights.strengthChanges(for: stats(restDay, today: day(6, 15))), [.sinceStart])
    }

    /// White on the chip's fill clears 4.5:1 (WCAG AA body text) with a margin, as drawn: in
    /// 8-bit channels, and still a step lighter in every channel. The same colours in light and
    /// dark. The palette's Green itself would not: about 2.2:1 under white. The first fill sat at
    /// 4.5000006:1 and one 8-bit step lighter read 4.44 (W5 review).
    func testTheProChipReadsAtFourAndAHalfToOneWithAMargin() {
        func eightBit(_ c: ColorContrast.RGB) -> ColorContrast.RGB {
            ColorContrast.RGB(red: (c.red * 255).rounded() / 255, green: (c.green * 255).rounded() / 255,
                              blue: (c.blue * 255).rounded() / 255)
        }
        func lighter(_ c: ColorContrast.RGB) -> ColorContrast.RGB {
            ColorContrast.RGB(red: min(255, c.red * 255 + 1) / 255, green: min(255, c.green * 255 + 1) / 255,
                              blue: min(255, c.blue * 255 + 1) / 255)
        }
        let fill = eightBit(StatsInsights.proChipFill)
        XCTAssertEqual(StatsInsights.proChipText, .white)
        XCTAssertEqual(eightBit(StatsInsights.proChipText), .white)
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(.white, fill), 4.6)
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(.white, eightBit(lighter(fill))), ColorContrast.textMinimum)
        // Where it comes from: the palette's Green darkened to 4.6:1, rounded to 8 bits.
        XCTAssertEqual(eightBit(ColorContrast.readable(.fallback, on: .white, minimum: 4.6)), fill)
        XCTAssertLessThan(ColorContrast.ratio(.white, .fallback), ColorContrast.textMinimum)
    }

    /// By Weekday (free) draws all-time completion counts; the weekday line must not contradict
    /// it (W5 review). Daily from Monday 01-05, on Monday 06-15 (window 03-23 to 06-14): every
    /// Monday missed before the window and none inside it; every other weekday missed twice in
    /// the window's first two weeks and never before. In the window Monday is 100% against 83%,
    /// clear of the gap, but its all-time count is the lowest bar: no "Strongest on Monday".
    func testTheWeekdayLineNeverContradictsTheByWeekdayBars() {
        let h = habit(created: day(1, 5))
        let weekday = { (d: Date) in HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: d)) }
        checkIn(h, on: days(day(1, 5), through: day(6, 14)).filter { d in
            if weekday(d) == 2 { return d >= day(3, 23) }
            return !(d >= day(3, 24) && d <= day(4, 5))
        })
        let s = stats(h, today: day(6, 15))
        XCTAssertEqual(s.recentWeekdayTallies[2], tally(12, of: 12))
        XCTAssertEqual(s.recentWeekdayTallies[3], tally(10, of: 12))
        XCTAssertEqual(line(s.recentWeekdayTallies), Extremes(strongest: 2, toughest: nil), "the window alone names Monday")
        let counts = s.completionsPerWeekday
        XCTAssertEqual(counts[2], 12)
        XCTAssertTrue((1...7).filter { $0 != 2 }.allSatisfy { (counts[$0] ?? 0) > 12 }, "Monday's bar is the lowest: \(counts)")
        XCTAssertEqual(StatsInsights.recentWeekdayExtremes(of: s), none)
        XCTAssertFalse(StatsInsights.insightLines(for: s).contains(.strongest(2)))
    }

    /// The agreement rule, pure: the strongest strictly above every other bar, the toughest
    /// strictly below every other (pre-freeze review A1: a tie is not enough, and a rest day with
    /// check-ins is a bar; `testTheNamedWeekdayIsAloneAmongTheBarsByWeekdayDraws`).
    func testTheWeekdayLineAgreesWithTheAllTimeCounts() {
        let named = Extremes(strongest: 2, toughest: 6)
        let mwf = [2, 4, 6]
        func agree(_ counts: [Int: Int]) -> Extremes {
            StatsInsights.agreeingWithAllTimeCounts(named, counts: counts, weekdays: mwf)
        }
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10]), named)
        XCTAssertEqual(agree([2: 20, 4: 20, 6: 10]), Extremes(strongest: nil, toughest: 6), "a tie for the highest is not enough")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 15]), Extremes(strongest: 2, toughest: nil), "a tie for the lowest is not enough")
        XCTAssertEqual(agree([2: 19, 4: 20, 6: 10]), Extremes(strongest: nil, toughest: 6))
        XCTAssertEqual(agree([2: 20, 4: 9, 6: 10]), Extremes(strongest: 2, toughest: nil))
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10, 1: 50, 7: 0]), Extremes(strongest: nil, toughest: 6),
                       "a rest day's 50 check-ins are the tallest bar")
        XCTAssertEqual(StatsInsights.scheduledWeekdays(schedule: .specificDays, activeDaysMask: monWedFriMask), mwf)
        XCTAssertEqual(StatsInsights.scheduledWeekdays(schedule: .timesPerWeek, activeDaysMask: 127), [])
    }

    // MARK: - Pre-freeze review (2026-11-14): sentences a user can disprove

    /// A1: the named day is alone at the top (or bottom) of the bars By Weekday draws, which are
    /// every weekday's all-time count, a rest day's check-ins included. Seven equal bars name no
    /// day; a tie names none; a rest day drawn taller than the "strongest" day, or a rest day with
    /// check-ins drawn shorter than the "toughest" one, contradicts it. A rest day with no
    /// check-in is drawn as an empty stub, not a bar, and does not.
    func testTheNamedWeekdayIsAloneAmongTheBarsByWeekdayDraws() {
        let named = Extremes(strongest: 2, toughest: 6)
        let mwf = [2, 4, 6]
        func agree(_ counts: [Int: Int], _ weekdays: [Int] = [2, 4, 6]) -> Extremes {
            StatsInsights.agreeingWithAllTimeCounts(named, counts: counts, weekdays: weekdays)
        }
        let daily = Array(1...7)
        XCTAssertEqual(agree(Dictionary(uniqueKeysWithValues: daily.map { ($0, 12) }), daily), none,
                       "seven equal bars: no day stands out")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10], mwf), named)
        XCTAssertEqual(agree([2: 20, 4: 20, 6: 10]), Extremes(strongest: nil, toughest: 6), "tied for the top bar")
        XCTAssertEqual(agree([2: 20, 4: 10, 6: 10]), Extremes(strongest: 2, toughest: nil), "tied for the bottom bar")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10, 7: 25]), Extremes(strongest: nil, toughest: 6),
                       "a rest day's check-ins draw a taller bar")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10, 7: 20]), Extremes(strongest: nil, toughest: 6),
                       "a rest day's bar as tall")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10, 1: 3]), Extremes(strongest: 2, toughest: nil),
                       "a rest day with check-ins draws a shorter bar")
        XCTAssertEqual(agree([2: 20, 4: 15, 6: 10, 1: 0, 7: 0]), named, "an empty rest day is no bar")
    }

    /// A1 from a habit's own days: daily from Friday 05-01, every day done through Monday 06-01,
    /// Tuesday 06-02 missed, on Wednesday 06-03 before the check-in. In the window Tuesday is 4 of 5
    /// against 100 % everywhere else, but its all-time bar (4) is as tall as Wednesday's and
    /// Thursday's (4 each): "Toughest on Tuesday" over three equal bars is not said.
    func testAToughestDayTiedOnTheBarsIsNotNamed() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 1), through: day(6, 1)))
        let s = stats(h, today: day(6, 3))
        XCTAssertEqual(line(s.recentWeekdayTallies).toughest, 3, "the window alone names Tuesday")
        XCTAssertEqual(s.completionsPerWeekday[3], 4)
        XCTAssertEqual(s.completionsPerWeekday[4], 4)
        XCTAssertEqual(s.completionsPerWeekday[5], 4)
        XCTAssertEqual(StatsInsights.recentWeekdayExtremes(of: s), none)
    }

    /// A4: momentum follows the review's comparability rule (`WeeklyReviewMath.countsChange`).
    /// This week so far needs 4 counted days, so a daily habit with Tuesday missed reads nothing on
    /// Wednesday (2 counted days: "Down (100% → 50%)" would be a half-week against a whole one),
    /// and "Down" from Friday, 4 days counted.
    func testMomentumWaitsForFourCountedDays() {
        let h = habit(created: day(5, 1))
        checkIn(h, on: days(day(5, 1), through: day(6, 1)))
        let wednesday = stats(h, today: day(6, 3))
        XCTAssertEqual(wednesday.thisWeekRate, 0.5)
        XCTAssertNil(StatsInsights.momentum(for: wednesday))
        XCTAssertFalse(StatsInsights.insightLines(for: wednesday).contains { line in
            if case .momentum = line { return true } else { return false }
        })

        checkIn(h, on: [day(6, 3), day(6, 4)])
        let friday = stats(h, today: day(6, 5))
        XCTAssertEqual(StatsInsights.momentum(for: friday), StatsInsights.Momentum(was: 100, now: 75))
        // StatsRenderTests' "missed a Tuesday" user: Down, and Tuesday alone at the bottom of the
        // bars (4 against 5 everywhere else).
        XCTAssertEqual(StatsInsights.insightLines(for: friday),
                       [.momentum(StatsInsights.Momentum(was: 100, now: 75)), .toughest(3)])
    }

    /// A4: a times-per-week habit has no momentum while its week is in progress. One check-in on
    /// Thursday reads 100 % (nothing owed yet of 3 a week), and Insights said "Up vs last week
    /// (66% → 100%)" (W6 fixed the same claim in the review).
    func testATimesPerWeekHabitHasNoMomentumMidWeek() {
        let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
        checkIn(h, on: [day(6, 2), day(6, 4), day(6, 11)])
        let thursday = stats(h, today: day(6, 11))
        XCTAssertEqual(thursday.thisWeekRate, 1)
        XCTAssertEqual(thursday.lastWeekRate.map(StatsInsights.percent), 66)
        XCTAssertNil(StatsInsights.momentum(for: thursday))
        XCTAssertFalse(StatsInsights.insightLines(for: thursday).contains { line in
            if case .momentum = line { return true } else { return false }
        })
        for today in days(day(6, 8), through: day(6, 14)) {
            XCTAssertNil(StatsInsights.momentum(for: stats(h, today: today)), "\(today)")
        }
    }

    /// A4's follow-up: a times-per-week habit compares once its week has met its goal, whose rate
    /// is then 100 % and final. 3 a week, 2 of 3 last week (66 %); this week Monday and Tuesday
    /// done. Wednesday noon, 2 of 3: no momentum. After Wednesday's check-in, 3 of 3: "Up vs last
    /// week (66% → 100%)", and the review compares it too (most improved, +34). A week that is
    /// over is compared met or not: the review of that week on the next Monday, 2 of 3 against
    /// 2 of 3. Built in Tokyo and Los Angeles, `today` a local noon.
    func testATimesPerWeekHabitComparesOnceItsGoalIsMet() {
        for zone in ["Asia/Tokyo", "America/Los_Angeles"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone)!
            func noon(_ m: Int, _ d: Int) -> Date {
                calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))!
            }
            func localStats(_ h: Habit, _ today: Date) -> HabitStats {
                HabitStats(habit: h, liveRecordIDs: HabitStats.liveRecordIDs(of: [h], in: context),
                           calendar: calendar, today: today)
            }
            let h = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
            checkIn(h, on: [day(6, 2), day(6, 4), day(6, 8), day(6, 9)])
            let thisWeek = WeeklyReviewMath.WeekRange(containingDay: HabitStats.dayNumber(ofKey: day(6, 8)))

            let twoOfThree = localStats(h, noon(6, 10))
            XCTAssertEqual(twoOfThree.today, day(6, 10), zone)
            XCTAssertNil(StatsInsights.momentum(for: twoOfThree), "\(zone): 2 of 3 on Wednesday")
            XCTAssertFalse(WeeklyReviewMath.countsChange(twoOfThree, week: thisWeek), zone)

            checkIn(h, on: [day(6, 10)])
            let met = localStats(h, noon(6, 10))
            XCTAssertEqual(StatsInsights.momentum(for: met), StatsInsights.Momentum(was: 66, now: 100), zone)
            XCTAssertTrue(StatsInsights.insightLines(for: met).contains(.momentum(StatsInsights.Momentum(was: 66, now: 100))), zone)
            let review = WeeklyReviewMath.review(of: [WeeklyReviewMath.HabitInput(stats: met)], week: thisWeek)
            XCTAssertEqual(review.rows.map(\.changePoints), [34], zone)
            XCTAssertEqual(review.changePoints, 34, zone)
            XCTAssertEqual(review.mostImproved, 0, zone)

            // Over, goal not met: 2 of 3 (66 %) after 2 of 3, compared on the next Monday.
            let unmet = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 1))
            checkIn(unmet, on: [day(6, 2), day(6, 4), day(6, 8), day(6, 9)])
            let monday = localStats(unmet, noon(6, 15))
            XCTAssertTrue(WeeklyReviewMath.countsChange(monday, week: thisWeek), "\(zone): the week is over")
            XCTAssertEqual(WeeklyReviewMath.review(of: [WeeklyReviewMath.HabitInput(stats: monday)], week: thisWeek)
                .changePoints, 0, zone)
            XCTAssertNil(StatsInsights.momentum(for: localStats(unmet, noon(6, 14))), "\(zone): Sunday, still 2 of 3")
        }
    }

    /// A4's empty state: a user who never misses, past the first full week, with this week counted
    /// but not yet comparable (Tuesday after the check-in, 2 days), reads "Nothing to compare yet
    /// this week", never "Not enough recent check-ins"; from Thursday after the check-in, the level
    /// week. A times-per-week user, the same until the week is over.
    func testANeverMissingUserEarlyInTheWeekHasNothingToCompareYet() {
        let daily = habit(created: day(5, 4))
        checkIn(daily, on: days(day(5, 4), through: day(6, 16)))
        let tuesday = stats(daily, today: day(6, 16))
        XCTAssertEqual(tuesday.thisWeekRate, 1)
        XCTAssertEqual(StatsInsights.insightLines(for: tuesday), [])
        XCTAssertEqual(StatsInsights.emptyState(for: tuesday), .nothingToCompareYetThisWeek)

        checkIn(daily, on: [day(6, 17), day(6, 18)])
        let thursday = stats(daily, today: day(6, 18))
        XCTAssertEqual(StatsInsights.insightLines(for: thursday), [.momentum(StatsInsights.Momentum(was: 100, now: 100))])

        let thrice = habit(.timesPerWeek, timesPerWeek: 3, created: day(5, 4))
        checkIn(thrice, on: days(day(5, 4), through: day(6, 17)).filter {
            [2, 4, 6].contains(HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)))
        })
        let wednesday = stats(thrice, today: day(6, 17))
        XCTAssertEqual(wednesday.thisWeekRate, 1)
        XCTAssertEqual(StatsInsights.insightLines(for: wednesday), [])
        XCTAssertEqual(StatsInsights.emptyState(for: wednesday), .nothingToCompareYetThisWeek)
    }

    /// A5: past 90 days, a 30-Day and a 90-Day Change that are the same number are one tile, the
    /// 30-day one (it says when the change happened): daily from 01-05, unused until 05-25, every
    /// day since; on 06-15 the score was 0 both 30 and 90 days ago, so both changes are everything
    /// gained since 05-25. Two different numbers keep both tiles.
    func testEqualThirtyAndNinetyDayChangesAreOneTile() {
        let h = habit(created: day(1, 5))
        checkIn(h, on: days(day(5, 25), through: day(6, 14)))
        let s = stats(h, today: day(6, 15))
        let thirty = StatsInsights.displayedChange(current: s.strength, baseline: s.strength - s.strengthDelta30)
        let ninety = StatsInsights.displayedChange(current: s.strength, baseline: s.strength - s.strengthDelta90)
        XCTAssertGreaterThan(thirty, 0)
        XCTAssertEqual(thirty, ninety)
        XCTAssertEqual(StatsInsights.strengthChanges(for: s), [.thirtyDays])
        XCTAssertEqual(StatsInsights.strengthChanges(ageInDays: 91, thirtyDayChange: 5, sinceStartChange: 40,
                                                     ninetyDayChange: 5), [.thirtyDays])
        XCTAssertEqual(StatsInsights.strengthChanges(ageInDays: 91, thirtyDayChange: 5, sinceStartChange: 40,
                                                     ninetyDayChange: 12), [.thirtyDays, .ninetyDays])
        XCTAssertEqual(StatsInsights.strengthChanges(for: stats(habit(created: day(1, 5)), today: day(6, 15))),
                       [.thirtyDays], "never used: 0 and 0")
        // StatsRenderTests' two-tile case: every day but Sundays until 05-31, then every day; on 07-20.
        let steady = habit(created: day(1, 5))
        checkIn(steady, on: days(day(1, 5), through: day(7, 19)).filter {
            $0 > day(5, 31) || HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)) != 1
        })
        let both = stats(steady, today: day(7, 20))
        XCTAssertNotEqual(StatsInsights.displayedChange(current: both.strength, baseline: both.strength - both.strengthDelta30),
                          StatsInsights.displayedChange(current: both.strength, baseline: both.strength - both.strengthDelta90))
        XCTAssertEqual(StatsInsights.strengthChanges(for: both), [.thirtyDays, .ninetyDays])
    }
}

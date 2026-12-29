import XCTest
import SwiftData

/// RELEASE-1.4.2.md D14 and W8: `-demo -demoPro` seeds `DemoData.Scenario.pro`, and every Pro surface
/// the sweep and the store screenshots capture must have something true to show on whatever weekday
/// they are taken. Each check runs on all seven days of one week, in the zone the test runner is in
/// (CI and the gates run Tokyo and Los Angeles, `TEST_RUNNER_TZ`).
final class DemoDataProScenarioTests: XCTestCase {

    private struct Seeded {
        let container: ModelContainer
        let habits: [Habit]
        let groups: [HabitGroup]
        let now: Date
        let calendar = Calendar.current

        func habit(_ name: String) -> Habit { habits.first { $0.name == name }! }

        /// Built for the review's day (`WeeklyReviewMath.today`), as the app builds them.
        func stats(_ name: String) -> HabitStats {
            habit(name).makeStats(today: WeeklyReviewMath.today(now: now, calendar: calendar), calendar: calendar)
        }

        var weekday: Int { (calendar.component(.weekday, from: now) + 5) % 7 }
    }

    /// 12:00 local on Monday 16 November 2026, plus `offset` days.
    private static func noon(_ offset: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 16 + offset, hour: 12))!
    }

    @MainActor
    private static func seed(_ offset: Int) throws -> Seeded {
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let now = noon(offset)
        DemoData.populate(container: container, scenario: .pro, now: now)
        let context = container.mainContext
        let habits = try context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.sortOrder)]))
        let groups = try context.fetch(FetchDescriptor<HabitGroup>(sortBy: [SortDescriptor(\.sortOrder)]))
        return Seeded(container: container, habits: habits, groups: groups, now: now)
    }

    func testTheSwitchesPickTheScenario() {
        XCTAssertEqual(DemoData.Scenario.fromLaunchArguments(["-demo"]), .standard)
        XCTAssertEqual(DemoData.Scenario.fromLaunchArguments(["-demo", "-demoPro"]), .pro)
        XCTAssertEqual(DemoData.Scenario.fromLaunchArguments(["-demo", "-demoScenario", "pro"]), .pro)
        XCTAssertEqual(DemoData.Scenario.fromLaunchArguments(["-demo", "-demoPro", "-demoScenario", "details"]), .details)
    }

    @MainActor
    func testTwoGroupsAndSixHabitsInOrder() throws {
        let seeded = try Self.seed(0)
        XCTAssertEqual(seeded.groups.map(\.name), ["Health", "Mind"])
        XCTAssertEqual(seeded.habits.map(\.name),
                       ["Morning Run", "Drink Water", "Swim", "Read 30 min", "Yoga", "Journal"])
        XCTAssertTrue(seeded.habits.allSatisfy { $0.groupId != nil })
        XCTAssertEqual(seeded.habit("Yoga").schedule, .timesPerWeek)
        XCTAssertEqual(seeded.habit("Swim").schedule, .timesPerWeek)
    }

    /// Statistics' habit: the record line, momentum up, toughest on Sunday; both long Strength tiles.
    /// Momentum waits for this week's fourth counted day (pre-freeze review A4), so Monday to
    /// Wednesday the card has the record line and Sunday only.
    @MainActor
    func testMorningRunHasItsInsightLinesEveryDay() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let stats = seeded.stats("Morning Run")
            let lines = StatsInsights.insightLines(for: stats)
            let expected = seeded.weekday >= 3 ? 3 : 2
            XCTAssertEqual(lines.count, expected, "day \(offset): \(lines)")
            guard lines.count == expected else { continue }
            if case .record(let gap, let inWeeks) = lines[0] {
                XCTAssertEqual(gap.record, 14, "day \(offset)")
                XCTAssertFalse(inWeeks)
            } else {
                XCTFail("day \(offset): first line \(lines[0])")
            }
            if expected == 3 {
                if case .momentum(let momentum) = lines[1] {
                    XCTAssertEqual(momentum.direction, .up, "day \(offset)")
                } else {
                    XCTFail("day \(offset): second line \(lines[1])")
                }
            }
            XCTAssertEqual(lines.last, .toughest(1), "day \(offset): toughest on Sunday")
            XCTAssertEqual(StatsInsights.strengthChanges(for: stats), [.thirtyDays, .ninetyDays], "day \(offset)")
        }
    }

    /// D7 on a habit started 10 days ago.
    @MainActor
    func testDrinkWaterIsTenDaysOld() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let stats = seeded.stats("Drink Water")
            XCTAssertEqual(StatsInsights.ageInDays(startDay: stats.startDay, today: stats.today, calendar: seeded.calendar),
                           10, "day \(offset)")
            XCTAssertEqual(StatsInsights.strengthChanges(for: stats), [.sinceStart], "day \(offset)")
        }
    }

    /// Last week's review: a rate, Read as most improved, Journal as slipped, by group; Journal's
    /// notes. The Today card needs only last week's rate (InlinePromptsTests pin the rest).
    @MainActor
    func testLastWeeksReviewHasBothHighlights() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let inputs = seeded.habits.map {
                WeeklyReviewMath.HabitInput(habit: $0, stats: seeded.stats($0.name))
            }
            let lastWeek = InlinePrompts.lastWeek(now: seeded.now, calendar: seeded.calendar)
            let review = WeeklyReviewMath.review(of: inputs, week: lastWeek, groupOrder: seeded.groups.map(\.id))
            XCTAssertNotNil(review.overall, "day \(offset)")
            XCTAssertTrue(review.isFinished)
            XCTAssertEqual(review.mostImproved.map { seeded.habits[$0].name }, "Read 30 min", "day \(offset)")
            XCTAssertEqual(review.slipped.map { seeded.habits[$0].name }, "Journal", "day \(offset)")
            XCTAssertEqual(review.sections.map(\.groupID), seeded.groups.map(\.id))
            let notes = seeded.habit("Journal").records.filter { lastWeek.contains($0.date) }.compactMap(\.note)
            XCTAssertEqual(notes.count, 3, "day \(offset)")
            if seeded.weekday <= 1 {
                XCTAssertNotNil(InlinePrompts.card(now: seeded.now, calendar: seeded.calendar, isPro: true,
                                                   lastWeekRate: review.overall, state: .init()),
                                "day \(offset): the Monday/Tuesday card")
            }
        }
    }

    /// The 3-times-a-week habit is at risk once every day left is needed and the goal is still
    /// within reach (RELEASE-1.5.0.md D7, 2026-11-27): Friday to Sunday, checked in on each day
    /// from Friday before today, so the sweep finds it at risk on any of the three.
    @MainActor
    func testYogaIsAtRiskFromFriday() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let goal = WeeklyReviewMath.weekGoal(of: seeded.stats("Yoga"), now: seeded.now, calendar: seeded.calendar)
            XCTAssertEqual(goal?.done, max(0, seeded.weekday - 4), "day \(offset)")
            XCTAssertEqual(goal?.isReachable, true, "day \(offset)")
            XCTAssertEqual(goal?.isAtRisk, seeded.weekday >= 4, "day \(offset)")
        }
    }

    /// RELEASE-1.5.0.md V5: Today's missed-yesterday card has one habit to count (Journal) on any
    /// weekday, so `-inlineCard missed` draws it with "1".
    @MainActor
    func testYesterdayLeftOneHabitOpen() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let today = WeeklyReviewMath.today(now: seeded.now, calendar: seeded.calendar)
            let facts = InlinePrompts.facts(of: seeded.habits.map { seeded.stats($0.name) }, today: today)
            XCTAssertEqual(facts.openYesterday, 1, "day \(offset)")
            XCTAssertTrue(facts.checkedInBeforeToday, "day \(offset)")
        }
    }

    /// V5: Swim meets its 3 times a week on Wednesday; from Thursday Today shows it met, not due,
    /// and never at risk.
    @MainActor
    func testSwimIsMetFromWednesday() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let stats = seeded.stats("Swim")
            let goal = try XCTUnwrap(WeeklyReviewMath.weekGoal(of: stats, now: seeded.now, calendar: seeded.calendar))
            XCTAssertEqual(goal.done, min(3, seeded.weekday + 1), "day \(offset)")
            XCTAssertFalse(goal.isAtRisk, "day \(offset)")
            let state = DailyProgress.state(of: stats, on: WeeklyReviewMath.today(now: seeded.now, calendar: seeded.calendar))
            XCTAssertEqual(state, seeded.weekday <= 2 ? .done : .metForWeek, "day \(offset)")
        }
    }

    /// V5: last week has a perfect day on any weekday (its Saturday), so the review's
    /// "N perfect days" line is never empty in the sweep's captures of last week.
    @MainActor
    func testLastWeekHasAPerfectSaturday() throws {
        for offset in 0..<7 {
            let seeded = try Self.seed(offset)
            let inputs = seeded.habits.map { WeeklyReviewMath.HabitInput(habit: $0, stats: seeded.stats($0.name)) }
            let lastWeek = InlinePrompts.lastWeek(now: seeded.now, calendar: seeded.calendar)
            let perfect = WeeklyReviewMath.perfectDays(of: inputs, week: lastWeek)
            XCTAssertTrue(perfect.contains(HabitStats.key(ofDay: lastWeek.mondayNumber + 5)),
                          "day \(offset): \(perfect)")
        }
    }

    // MARK: - The store's frames (RELEASE-1.5.2.md S2)

    /// Any weekday: 3 of 5 done today, Drink Water 5 of 8 glasses, and the streaks the frames show.
    @MainActor
    func testTheStoreSetHasTwelveWeeksAndThreeOfFiveDone() throws {
        for offset in 0...4 {
            let container = try ModelContainer(for: Schema([Habit.self, HabitRecord.self, HabitGroup.self]),
                                               configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
            let now = Self.noon(offset)
            DemoData.populate(container: container, scenario: .store, now: now)
            let habits = try container.mainContext.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.sortOrder)]))
            let today = WeeklyReviewMath.today(now: now, calendar: .current)
            let stats = habits.map { $0.makeStats(today: today, calendar: .current) }
            XCTAssertEqual(habits.map { habit in habit.records.contains { $0.date == today && $0.value >= habit.targetValue } },
                           [true, true, false, true, false], "weekday \(offset)")
            XCTAssertEqual([0, 1, 2, 4].map { stats[$0].currentStreak() }, [12, 23, 7, 17], "weekday \(offset)")
            XCTAssertTrue(habits.allSatisfy { $0.records.count >= 50 && $0.groupId == nil })
        }
    }

    /// `-demoNames`: nothing on a store frame stays English in the other five languages.
    @MainActor
    func testEveryNameOfTheStoreSetsIsTranslated() throws {
        for language in ["es", "ja", "ko", "zh-Hans", "zh-Hant"] {
            for scenario in [DemoData.Scenario.store, .pro] {
                let container = try ModelContainer(for: Schema([Habit.self, HabitRecord.self, HabitGroup.self]),
                                                   configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
                DemoData.populate(container: container, scenario: scenario, now: Self.noon(3))
                func texts() throws -> [String] {
                    let habits = try container.mainContext.fetch(FetchDescriptor<Habit>())
                    return try container.mainContext.fetch(FetchDescriptor<HabitGroup>()).map(\.name)
                        + habits.map(\.name) + habits.compactMap(\.unit) + habits.flatMap { $0.records.compactMap(\.note) }
                }
                for text in try texts() { XCTAssertNotNil(DemoData.names[text]?[language], "\(language): \(text)") }
                DemoData.translateNames(in: container.mainContext, to: language)
                XCTAssertTrue(Set(try texts()).isDisjoint(with: DemoData.names.keys.filter { $0 != "Yoga" }), language)
            }
        }
    }
}

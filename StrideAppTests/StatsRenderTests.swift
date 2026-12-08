import XCTest
import SwiftData
import SwiftUI
@testable import Stride

/// Statistics reading the cache (RELEASE-1.4.1.md D3, D5, D6, D10), hosted.
///
/// "The same render" (gate 3): a check-in committed through `HabitEntryCommit` — History's and
/// Today's one write path — changes what Statistics reads before anything else runs, because the
/// commit bumps the cache synchronously (D3 trigger 1). Every test here uses a `StatsCache` of
/// its own with NO observers installed, over an in-memory store, handed to the views through
/// `\.statsCache`: nothing but the commit's bump can tell it a record changed, so a stale number
/// fails the test instead of being rescued by a `didSave` a moment later. The rendered tests put
/// the real StatsView in a window of its own on the host app's scene and read it off the
/// accessibility tree (`AccessibilityAutomation`, as ShellTests).
///
/// The in-place case is the one that proves it: a count day raised to its target edits the kept
/// record and adds none, so the cache's fingerprint (record count, the habit's own fields; W2's
/// deviation) cannot see it, and only the bump can.
@MainActor
final class StatsRenderTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var cache: StatsCache!
    private var window: UIWindow?
    private var automation: Bool?
    /// As ShellTests: a hosted view's task can outlive its window, and a context whose container
    /// was released traps.
    private static var retiredContainers: [ModelContainer] = []

    private let calendar = Calendar.current
    private var todayKey: Date { HabitCalendar.dayKey(forInstant: Date(), calendar: calendar) }

    override func setUp() async throws {
        try await super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
        cache = StatsCache()
    }

    override func tearDown() async throws {
        if let window {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            window.windowScene?.windows.first { $0 !== window }?.makeKey()
        }
        window = nil
        if let automation { AccessibilityAutomation.restore(automation) }
        automation = nil
        if let container { Self.retiredContainers.append(container) }
        cache = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// The day-key `offset` days from today.
    private func day(_ offset: Int) -> Date {
        HabitCalendar.utc.date(byAdding: .day, value: offset, to: todayKey)!
    }

    /// A habit created 400 days ago with a record of `value` on each day of `values` (offsets from
    /// today), saved in mainContext.
    @discardableResult
    private func habit(_ name: String, kind: HabitKind = .binary, target: Double = 1,
                       values: [Int: Double]) throws -> Habit {
        let habit = Habit(name: name)
        habit.habitKind = kind
        habit.targetValue = target
        habit.createdAt = SyncTimestamp.floorToMillisecond(Date().addingTimeInterval(-86_400 * 400))
        context.insert(habit)
        habit.records = values.sorted { $0.key < $1.key }.map { HabitRecord(date: day($0.key), value: $0.value) }
        try context.save()
        return habit
    }

    private func days(_ range: ClosedRange<Int>, value: Double = 1) -> [Int: Double] {
        Dictionary(uniqueKeysWithValues: range.map { ($0, value) })
    }

    /// A fixed day-key in 2026, for the cards whose words depend on the day of the week.
    private static func key(_ month: Int, _ day: Int) -> Date {
        HabitCalendar.utc.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    /// `count` day-keys from `first`, `every` days apart.
    private static func keys(from first: Date, count: Int, every step: Int = 1) -> [Date] {
        (0..<count).map { HabitCalendar.utc.date(byAdding: .day, value: $0 * step, to: first)! }
    }

    /// A yes/no habit created on the day-key `created`, checked in on each of `checkedIn`, saved.
    private func habit(_ name: String, created: Date, checkedIn: [Date]) throws -> Habit {
        let habit = Habit(name: name)
        habit.createdAt = created
        context.insert(habit)
        habit.records = checkedIn.map { HabitRecord(date: $0) }
        try context.save()
        return habit
    }

    /// `habit`'s stats as of the day-key `today`, in UTC: a card's words on a fixed day.
    private func stats(_ habit: Habit, today: Date) -> HabitStats {
        HabitStats(habit: habit, live: HabitStats.liveRecords(of: habit), calendar: HabitCalendar.utc, today: today)
    }

    /// The app's commit over this test's store and cache: no tombstones, effects or Sentry reach
    /// the host app.
    private var commitEnvironment: HabitEntryCommit.Environment {
        let cache = self.cache!
        return HabitEntryCommit.Environment(
            save: { try $0.save() }, trackDeletedEntry: { _ in },
            effects: CheckInEffects(reloadWidgets: {}, updateBadge: { _ in }, cancelSnooze: { _ in },
                                    withdrawDelivered: { _ in }, submitRefresh: {}),
            bumpStats: { cache.bump(habitID: $0) }, reportSaveFailure: { _ in },
            now: { Date() }, calendar: { Calendar.current })
    }

    /// What the store holds for `habit`, through a context of its own.
    private func fresh(_ habit: Habit) throws -> HabitStats {
        let id = habit.id
        let other = ModelContext(container)
        let stored = try XCTUnwrap(other.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })).first)
        return HabitStats(habit: stored, live: HabitStats.liveRecords(of: stored), calendar: calendar, today: Date())
    }

    // MARK: - The cached numbers

    /// Gate 3's shape: a day 20 days back ticked through the commit, then read at once — no
    /// `await`, no notification, the cache's observers never installed. The cell, the streak, the
    /// best streak, the rate and the strength have all moved, and they equal the store.
    func testACommitChangesTheCachedNumbersBeforeTheNextRead() throws {
        let read = try habit("Read 30 Minutes", values: days(-30...(-22)).merging(days(-20...(-1))) { a, _ in a })
        let before = cache.stats(for: read)
        XCTAssertFalse(before.isCompleted(on: day(-21)))
        XCTAssertEqual(before.currentStreak(), 20)
        XCTAssertEqual(before.bestStreak, 20)
        let rateBefore = try XCTUnwrap(before.countedRate(days: 30))
        let strengthBefore = before.strength

        let target = day(-21), context = self.context!
        let outcome = HabitEntryCommit.commit(habitID: read.id, day: target, in: context,
                                              environment: commitEnvironment) { undo in
            HabitCheckIn.setChecked(true, on: target, of: read, in: context, undo: undo)
        }
        guard case .committed = outcome else { return XCTFail("committed: \(outcome)") }

        let after = cache.stats(for: read)
        XCTAssertTrue(after.isCompleted(on: target), "the cell")
        XCTAssertEqual(after.currentStreak(), 30, "the streak")
        XCTAssertEqual(after.bestStreak, 30, "the best streak")
        XCTAssertGreaterThan(try XCTUnwrap(after.countedRate(days: 30)), rateBefore, "the rate")
        XCTAssertGreaterThan(after.strength, strengthBefore, "the strength")

        let stored = try fresh(read)
        XCTAssertEqual(after.completedDayKeys, stored.completedDayKeys)
        XCTAssertEqual(after.strength, stored.strength)
        XCTAssertEqual(after.countedRate(days: 30), stored.countedRate(days: 30))
    }

    /// The in-place edit: a count day at 3 of 8 raised to 8 keeps its one record, so the record
    /// count does not move. The read right after the commit still has the day complete — only the
    /// bump can have said so.
    func testAnInPlaceEditReachesTheCacheThroughTheCommitsBump() throws {
        let water = try habit("Water", kind: .count, target: 8, values: days(-10...(-1), value: 8).merging([-11: 3]) { a, _ in a })
        let before = cache.stats(for: water)
        XCTAssertFalse(before.isCompleted(on: day(-11)))
        XCTAssertEqual(before.loggedValue(on: day(-11)), 3)
        XCTAssertEqual(before.currentStreak(), 10)
        let generation = cache.generation
        let records = water.records.count

        let target = day(-11), context = self.context!
        let outcome = HabitEntryCommit.commit(habitID: water.id, day: target, in: context,
                                              environment: commitEnvironment) { undo in
            HabitCheckIn.setValue(8, on: target, of: water, in: context, undo: undo)
        }
        guard case .committed = outcome else { return XCTFail("committed: \(outcome)") }
        XCTAssertEqual(water.records.count, records, "edited in place: the fingerprint's record count did not move")
        XCTAssertGreaterThan(cache.generation, generation, "bumped before the commit returned")

        let after = cache.stats(for: water)
        XCTAssertTrue(after.isCompleted(on: target))
        XCTAssertEqual(after.loggedValue(on: target), 8)
        XCTAssertEqual(after.currentStreak(), 11)
        XCTAssertEqual(after.bestStreak, 11)
        XCTAssertEqual(after.strength, try fresh(water).strength)
    }

    // MARK: - Through the real view

    /// StatsView in a window, the same in-place edit: before it, the heatmap's one element says 10
    /// of 84 days and a 10-day streak, the tiles 10 and the strength before; after the commit, with
    /// nothing else run, the next render says 11, 11 and the new strength.
    func testTheRenderAfterACommitShowsTheNewNumbers() async throws {
        let water = try habit("Water", kind: .count, target: 8, values: days(-10...(-1), value: 8).merging([-11: 3]) { a, _ in a })
        let shell = ShellState(launchArguments: [])
        let window = try host(StatsView(shell: shell))
        let strengthBefore = HabitScore.displayValue(try fresh(water).strength)

        try await waitUntil("the heatmap and the tiles before the edit") {
            self.gridValue(in: window) == self.summary(completed: 10, streak: 10)
                && self.numbers(startingWith: appLocalized("Current Streak"), in: window).contains(10)
                && self.numbers(startingWith: appLocalized("Strength"), in: window).contains(strengthBefore)
        }

        let target = day(-11), context = self.context!
        let outcome = HabitEntryCommit.commit(habitID: water.id, day: target, in: context,
                                              environment: commitEnvironment) { undo in
            HabitCheckIn.setValue(8, on: target, of: water, in: context, undo: undo)
        }
        guard case .committed = outcome else { return XCTFail("committed: \(outcome)") }
        let strengthAfter = HabitScore.displayValue(try fresh(water).strength)
        XCTAssertNotEqual(strengthAfter, strengthBefore, "the edit moves the strength shown")

        try await waitUntil("the heatmap and the tiles after the edit") {
            self.gridValue(in: window) == self.summary(completed: 11, streak: 11)
                && self.numbers(startingWith: appLocalized("Current Streak"), in: window).contains(11)
                && self.numbers(startingWith: appLocalized("Best Streak"), in: window).contains(11)
                && self.numbers(startingWith: appLocalized("Strength"), in: window).contains(strengthAfter)
        }
    }

    /// RELEASE-1.5.0.md D1 on Statistics (found in V5's captures): the Today tile is
    /// `DailyProgress`'s done of due, Today's card's numbers, so a habit resting today is in neither
    /// count. Until 1.5.0 it was done of every habit: "1/2" here beside Today's "1/1".
    func testTheTodayTileCountsOnlyWhatIsDueToday() async throws {
        try habit("Run", values: days(-3...0))
        let piano = try habit("Piano", values: days(-3...(-1)))
        let weekday = HabitCalendar.utc.component(.weekday, from: todayKey)
        piano.schedule = .specificDays
        piano.activeDaysMask = 0b111_1111 & ~(1 << (weekday - 1))
        try context.save()
        let window = try host(StatsView(shell: ShellState(launchArguments: [])))
        let spoken = appLocalized("\(1) of \(1) habits completed")
        try await waitUntil("the Today tile says 1 of 1") {
            !self.elements(in: window, where: { ($0.accessibilityValue ?? "") == spoken }).isEmpty
        }
    }

    /// The heatmap is ONE element (D5) with an "Edit history" action, and VoiceOver's double-tap
    /// does the same: each opens History on today, through the shell. So does the detail card's
    /// visible Edit history button (D6), which carries the sim kit's identifier. No cell is an
    /// element of its own any more.
    func testTheGridsActionsAndTheEditHistoryButtonOpenHistoryOnToday() async throws {
        let read = try habit("Read", values: days(-5...(-1)))
        let shell = ShellState(launchArguments: [])
        let window = try host(StatsView(shell: shell))

        var grid: NSObject?
        try await waitUntil("the heatmap's element") {
            grid = self.gridElement(in: window)
            return grid != nil
        }
        let element = try XCTUnwrap(grid)
        XCTAssertEqual(element.accessibilityValue, summary(completed: 5, streak: 5))
        XCTAssertEqual(element.accessibilityHint, appLocalized("Opens History"))

        func expectHistoryOnToday(_ how: String, file: StaticString = #filePath, line: UInt = #line) {
            guard case .history(let habitID, let day)? = shell.request else {
                return XCTFail("\(how): no History request, got \(String(describing: shell.request))", file: file, line: line)
            }
            XCTAssertEqual(habitID, read.id, how, file: file, line: line)
            XCTAssertTrue(calendar.isDateInToday(day), "\(how): on today", file: file, line: line)
            shell.request = nil
        }

        let actions = element.accessibilityCustomActions ?? []
        let edit = try XCTUnwrap(actions.first { $0.name == appLocalized("Edit history") },
                                 "an Edit history action among \(actions.map(\.name))")
        if let handler = edit.actionHandler {
            XCTAssertTrue(handler(edit))
        } else {
            let target = try XCTUnwrap(edit.target as? NSObject, "the action's target")
            _ = target.perform(edit.selector, with: edit)
        }
        expectHistoryOnToday("the Edit history action")

        XCTAssertTrue(element.accessibilityActivate(), "VoiceOver's double-tap")
        expectHistoryOnToday("the double-tap")

        let button = try XCTUnwrap(elements(in: window) {
            $0.accessibilityLabel == appLocalized("Edit history") && $0.accessibilityTraits.contains(.button)
        }.first, "the detail card's Edit history button")
        XCTAssertEqual(identifier(of: button), HabitDetailStatsCard.editHistoryIdentifier)
        XCTAssertTrue(button.accessibilityActivate(), "the button's tap")
        expectHistoryOnToday("the Edit history button")

        // The 84 cells were each an element ("Wednesday, October 15, completed"); today's is gone.
        let dateLabel = Date().formatted(.dateTime.weekday(.wide).month().day().locale(appLocale))
        let cellLabels: Set = [appLocalized("\(dateLabel), completed"), appLocalized("\(dateLabel), not completed")]
        XCTAssertEqual(elements(in: window) { cellLabels.contains($0.accessibilityLabel ?? "") }.count, 0)
    }

    // MARK: - The Pro cards' words (2026-10-22)

    /// The 8-week Trend as VoiceOver reads it, over fixed days (2026-06-01 is a Monday): a habit
    /// created Thursday 07-02, done through 07-05, missed the week of 07-06, done 07-13 to 07-19,
    /// on Monday 07-20 before the check-in. The four weeks before it existed are "Not started",
    /// its weeks their percents (the missed one 0%), and this week, nothing counted yet, its date
    /// alone. TrendCard's own wiring: StatsInsightsTests pin `countedRate` and `endsBeforeStart`,
    /// and stay green if the card goes back to `completionRate(from:to:)` (pre-start weeks 0%) or
    /// to "Not started" for every week without a rate (this week too, review of bab8acf).
    func testTheTrendReadsOnlyTheWeeksBeforeAHabitAsNotStarted() async throws {
        let created = Self.key(7, 2)
        let walk = try habit("Walk", created: created,
                             checkedIn: Self.keys(from: created, count: 4) + Self.keys(from: Self.key(7, 13), count: 7))
        let window = try host(TrendCard(habit: walk, stats: stats(walk, today: Self.key(7, 20))))

        let spoken = StatsWeeks.spoken
        let labels = Self.keys(from: Self.key(6, 1), count: 8, every: 7).map { appLocalized("Week of \($0.formatted(spoken))") }
        let notStarted = appLocalized("Not started")
        var values: [String] = []
        try await waitUntil("the Trend's eight weeks") {
            let weeks = labels.compactMap { label in self.elements(in: window) { $0.accessibilityLabel == label }.first }
            values = weeks.map { $0.accessibilityValue ?? "" }
            return weeks.count == labels.count
        }
        XCTAssertEqual(values, [notStarted, notStarted, notStarted, notStarted, "100%", "0%", "100%", ""])
    }

    /// Insights for a user who never misses, on Monday 06-01 before the check-in: no strongest or
    /// toughest day, no momentum, and the run is the record, so the card has no line. a146384 said
    /// "Toughest on Sunday", a Strongest day from a Dictionary's order and "Down vs last week
    /// (100% → 0%)" here. Since D7 (RELEASE-1.4.2.md) the card no longer hides: under its header it
    /// says "Nothing to compare yet this week" — this week has nothing counted before the
    /// check-in. W5's first cut said "Not enough recent check-ins to compare" to this perfect user
    /// (W5 review). The same user on Friday 06-05 with Tuesday missed is told so: Down,
    /// 100% → 75%, and Toughest on Tuesday (4 of 5 Tuesdays in the window against 100% everywhere
    /// else, and Tuesday's all-time count, 4, alone at the bottom of the By Weekday bars). On
    /// Wednesday 06-03 it said "Down (100% → 50%)" after two days, and "Toughest on Tuesday" over
    /// three equal bars (pre-freeze review A1 and A4).
    ///
    /// Weekly Review is hosted in WeeklyReviewRenderTests, on a fixed clock over its own cache; its
    /// numbers are `WeeklyReviewMath.review`, which WeeklyReviewMathTests pin host-less.
    func testInsightsSayNothingToAUserWhoNeverMisses() async throws {
        let created = Self.key(5, 1)
        let may = Self.keys(from: created, count: 31)
        let never = try habit("Read", created: created, checkedIn: may)
        let marker = "test.insights.marker"
        func card(_ habit: Habit, today: Date) -> some View {
            VStack {
                Text(verbatim: marker)
                InsightsCard(habit: habit, stats: stats(habit, today: today))
            }
        }
        let window = try host(card(never, today: Self.key(6, 1)))
        var labels: [String] = []
        let nothingYet = appLocalized("Nothing to compare yet this week")
        try await waitUntil("the card's render") {
            labels = self.elements(in: window) { _ in true }.compactMap(\.accessibilityLabel)
            return labels.contains(marker) && labels.contains(nothingYet)
        }
        XCTAssertEqual(labels, [marker, appLocalized("Insights"), nothingYet], "no line: the card says why")
        XCTAssertFalse(labels.contains(appLocalized("Not enough recent check-ins to compare")))

        let missed = try habit("Run", created: created,
                               checkedIn: may + [Self.key(6, 1), Self.key(6, 3), Self.key(6, 4)])
        window.rootViewController = hostingController(card(missed, today: Self.key(6, 5)))
        let toughest = appLocalized("Toughest on \(appCalendar.weekdaySymbols[2])")
        let down = appLocalized("Down vs last week (\("100%") → \("75%"))")
        try await waitUntil("Toughest on Tuesday") {
            labels = self.elements(in: window) { _ in true }.compactMap(\.accessibilityLabel)
            return labels.contains(toughest)
        }
        XCTAssertEqual(Set(labels), [marker, appLocalized("Insights"), toughest, down])
    }

    // MARK: - D7: Pro is right in its first week (RELEASE-1.4.2.md, W5)

    /// StrengthCard for a habit created Thursday 07-02 and done every day since, on Monday 07-20:
    /// the four weeks that ended before it existed draw no bar and read "Not started" (1.4.1 drew
    /// grey bars marked 0 and read them as 0); its own weeks read their scores.
    func testStrengthDrawsNoBarsBeforeTheStart() async throws {
        let created = Self.key(7, 2)
        let walk = try habit("Walk", created: created, checkedIn: Self.keys(from: created, count: 18))
        let walkStats = stats(walk, today: Self.key(7, 20))
        let window = try host(StrengthCard(habit: walk, stats: walkStats))

        let spoken = StatsWeeks.spoken
        let labels = Self.keys(from: Self.key(6, 1), count: 8, every: 7).map { appLocalized("Week of \($0.formatted(spoken))") }
        let notStarted = appLocalized("Not started")
        var values: [String] = []
        try await waitUntil("Strength's eight weeks") {
            let weeks = labels.compactMap { label in self.elements(in: window) { $0.accessibilityLabel == label }.first }
            values = weeks.map { $0.accessibilityValue ?? "" }
            return weeks.count == labels.count
        }
        XCTAssertEqual(Array(values.prefix(4)), Array(repeating: notStarted, count: 4))
        XCTAssertEqual(values.dropFirst(4).map { numbers(in: $0) },
                       walkStats.weeklyStrength.dropFirst(4).map { [HabitScore.displayValue($0)] })
        XCTAssertTrue(walkStats.weeklyStrength.dropFirst(4).allSatisfy { $0 > 0 })
    }

    /// The change tiles by the habit's age on Monday 07-20 (D7): 18 days old, one "Since start";
    /// 80 days and done every day, "30-Day Change" and "Since start", two different numbers; 80
    /// days but used only since 07-06, one "Since start" — its 30-day window starts where the
    /// score was still 0, so the two would be the same number (W5 review); 196 days but used only
    /// since 07-06, one "30-Day Change": the score was 0 both 30 and 90 days ago, so the 30- and
    /// 90-day changes are the same number (pre-freeze review A5); 196 days and done every day, the
    /// 30- and 90-day changes. Since start is the score itself (the walk starts from 0), signed.
    func testAYoungHabitShowsSinceStartTiles() async throws {
        let thirty = appLocalized("30-Day Change"), ninety = appLocalized("90-Day Change")
        let since = appLocalized("Since start")
        let today = Self.key(7, 20)
        let lately = Self.keys(from: Self.key(7, 6), count: 14)
        let cases: [(name: String, created: Date, checkedIn: [Date], expected: [String])] = [
            ("18 days", Self.key(7, 2), lately, [since]),
            ("80 days, every day", Self.key(5, 1), Self.keys(from: Self.key(5, 1), count: 80), [thirty, since]),
            ("80 days, used lately", Self.key(5, 1), lately, [since]),
            ("196 days, used lately", Self.key(1, 5), lately, [thirty]),
            ("196 days, every day but Sundays until 05-31", Self.key(1, 5),
             Self.keys(from: Self.key(1, 5), count: 196).filter {
                 $0 > Self.key(5, 31) || HabitStats.weekday(ofDay: HabitStats.dayNumber(ofKey: $0)) != 1
             }, [thirty, ninety]),
        ]
        let window = try host(Text(verbatim: "test.tiles.marker"))
        for item in cases {
            let h = try habit(item.name, created: item.created, checkedIn: item.checkedIn)
            let s = stats(h, today: today)
            window.rootViewController = hostingController(StrengthCard(habit: h, stats: s))
            var shown: [String] = []
            try await waitUntil("\(item.name): the tiles") {
                shown = [thirty, ninety, since].filter { title in
                    !self.elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(title) }.isEmpty
                }
                return shown == item.expected
            }
            XCTAssertEqual(shown, item.expected, item.name)
            if item.expected.contains(since) {
                let tile = elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(since) }.first
                let spoken = [tile?.accessibilityLabel, tile?.accessibilityValue].compactMap { $0 }.joined(separator: " ")
                XCTAssertEqual(numbers(in: spoken), [StatsInsights.displayedChangeSinceStart(of: s)], "\(item.name): \(spoken)")
                XCTAssertEqual(StatsInsights.displayedChangeSinceStart(of: s), HabitScore.displayValue(s.strength))
            }
            // One tile, or two different values (W5 review; past 90 days, A5).
            let values = shown.map { title -> [Int] in
                let tile = elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(title) }.first
                let spoken = [tile?.accessibilityLabel, tile?.accessibilityValue].compactMap { $0 }.joined(separator: " ")
                // "30-Day Change, +5": the number after the title's own digits.
                return Array(numbers(in: spoken).dropFirst(numbers(in: title).count))
            }
            XCTAssertTrue(values.count == 1 || Set(values).count == values.count, "\(item.name): \(shown) \(values)")
        }
    }

    /// Insights with nothing to say draws its header and why (D7): a habit created Wednesday
    /// 07-15 with no check-in waits for its first full week (07-20 to 07-26); on Monday 07-27,
    /// with nothing of the week counted, has "Nothing to compare yet this week", and so until this
    /// week has 4 counted days (pre-freeze review A4); from Friday 07-31 (this week 0%, last week
    /// 0%), "Not enough recent check-ins to compare".
    func testInsightsEmptyStatesRender() async throws {
        let fresh = try habit("Stretch", created: Self.key(7, 15), checkedIn: [])
        let header = appLocalized("Insights")
        let cases: [(today: Date, text: String)] = [
            (Self.key(7, 20), appLocalized("Insights appear after your first full week")),
            (Self.key(7, 27), appLocalized("Nothing to compare yet this week")),
            (Self.key(7, 28), appLocalized("Nothing to compare yet this week")),
            (Self.key(7, 31), appLocalized("Not enough recent check-ins to compare")),
        ]
        let window = try host(Text(verbatim: "test.empty.marker"))
        for item in cases {
            let s = stats(fresh, today: item.today)
            XCTAssertTrue(InsightsCard.lines(for: s).isEmpty)
            window.rootViewController = hostingController(InsightsCard(habit: fresh, stats: s))
            var labels: [String] = []
            try await waitUntil("the empty state \(item.text)") {
                labels = self.elements(in: window) { _ in true }.compactMap(\.accessibilityLabel)
                return labels.contains(item.text)
            }
            XCTAssertEqual(labels, [header, item.text])
        }
    }

    /// The record line as drawn (D7): daily from Friday 05-01, a 10-day record, 05-11 missed, then
    /// 05-12 to 05-14 done; on 05-15 before the check-in the card's first line is "7 days from
    /// your record of 10", through the stringsdict plural key "%lld days from your record of
    /// %lld" (its weeks twin for times-per-week), resolved, never shown as the raw key.
    func testTheRecordLineRendersThroughItsPluralKey() async throws {
        let created = Self.key(5, 1)
        let run = try habit("Run", created: created,
                            checkedIn: Self.keys(from: created, count: 10) + Self.keys(from: Self.key(5, 12), count: 3))
        let s = stats(run, today: Self.key(5, 15))
        let lines = InsightsCard.lines(for: s)
        let key = lines.first.flatMap { Mirror(reflecting: $0.text).children.first { $0.label == "key" }?.value as? String }
        XCTAssertEqual(key, "%lld days from your record of %lld")
        let away = 7, best = 10
        let expected = appLocalized("\(away) days from your record of \(best)")
        XCTAssertFalse(expected.contains("%"), expected)
        XCTAssertFalse(appLocalized("\(away) weeks from your record of \(best)").contains("%"))

        let window = try host(InsightsCard(habit: run, stats: s))
        var labels: [String] = []
        try await waitUntil("the record line") {
            labels = self.elements(in: window) { _ in true }.compactMap(\.accessibilityLabel)
            return labels.contains(expected)
        }
        XCTAssertEqual(labels.dropFirst().first, expected, "the record line comes first: \(labels)")
        XCTAssertLessThanOrEqual(labels.count, 1 + StatsInsights.maximumInsightLines)
    }

    /// The PRO chip on the four Pro cards' headers is decoration: nothing VoiceOver reaches says
    /// "PRO", each header is still a header with its own title, and Strength's stays one element
    /// with its score ("Strength, 74").
    func testTheProChipIsNotInTheAccessibilityTree() async throws {
        let created = Self.key(5, 1)
        let read = try habit("Read", created: created, checkedIn: Self.keys(from: created, count: 60))
        let s = stats(read, today: Self.key(7, 20))
        let pro = appLocalized("PRO")
        let strength = appLocalized("Strength")
        let cards: [(title: String, view: AnyView)] = [
            (appLocalized("Insights"), AnyView(InsightsCard(habit: read, stats: s))),
            (appLocalized("8-Week Trend"), AnyView(TrendCard(habit: read, stats: s))),
            (strength, AnyView(StrengthCard(habit: read, stats: s))),
            (appLocalized("Your Top 5 Streaks"), AnyView(BestStreaksCard(habit: read, stats: s))),
        ]
        let window = try host(Text(verbatim: "test.chip.marker"))
        for card in cards {
            window.rootViewController = hostingController(card.view)
            var all: [NSObject] = []
            var headers: [NSObject] = []
            try await waitUntil("\(card.title)'s header") {
                all = self.elements(in: window) { _ in true }
                headers = all.filter { ($0.accessibilityLabel ?? "").hasPrefix(card.title) && $0.accessibilityTraits.contains(.header) }
                return !headers.isEmpty
            }
            let spoken = all.flatMap { [$0.accessibilityLabel, $0.accessibilityValue].compactMap { $0 } }
            XCTAssertFalse(spoken.contains { $0.contains(pro) }, "\(card.title): \(spoken)")
            XCTAssertEqual(headers.count, 1, card.title)
            let label = headers.first?.accessibilityLabel ?? ""
            if card.title == strength {
                XCTAssertEqual(numbers(in: label), [HabitScore.displayValue(s.strength)], "one heading with its score: \(label)")
            } else {
                XCTAssertEqual(label, card.title)
            }
        }
    }

    // MARK: - The detail card's header (W3-1, W3-A11Y-1)

    /// What a line never breaks inside: the words, with the punctuation that touches them. A name
    /// written without spaces still splits, at its dictionary words.
    func testTheNamesUnbreakableRunsAreItsWordsWithTheirPunctuation() {
        let runs = DetailCardHeaderLayout.unbreakableRuns(of:)
        XCTAssertEqual(runs("Read 30 Minutes"), ["Read", "30", "Minutes"])
        XCTAssertEqual(runs("Leer 30 minutos"), ["Leer", "30", "minutos"])
        XCTAssertEqual(runs("Meditación"), ["Meditación"])
        XCTAssertEqual(runs("Read (30 min)"), ["Read", "(30", "min)"])
        XCTAssertEqual(runs("Don't snack, 100%"), ["Don't", "snack,", "100%"])
        XCTAssertEqual(runs("🏃‍♂️"), ["🏃‍♂️"], "no word at all: the name is one run")
        XCTAssertEqual(runs(""), [""])
        let japanese = "毎朝ストレッチを10分する"
        let split = runs(japanese)
        XCTAssertGreaterThan(split.count, 1, "\(split)")
        XCTAssertTrue(split.allSatisfy { japanese.contains($0) && $0.count < japanese.count }, "\(split)")
    }

    /// The header at the widths and sizes the review measured. Whatever it picks, the name is
    /// never narrower than its widest word (a word broken inside), it is read once, and the
    /// buttons stay inside the card at their full width. The buttons sit beside the name while
    /// its widest word fits there, and go under it when not. The card is 343 pt on a 375 pt iPhone
    /// (StatsView's padding), 370 pt on a 402 pt one, and 288 pt in a 320 pt compact iPad window.
    ///
    /// Run against the header before the fix (buttons beside the name below the accessibility
    /// sizes), the first three cases and the 288 pt one failed: "Meditación" got 52 pt of the
    /// 132 it needs, "Leer 30 minutos" 54 of 95 and "Read 30 Minutes" 66 of 95.
    func testTheHeaderNeverBreaksAWordOfTheName() async throws {
        enum Expect { case oneRow, stacked, either }
        struct Case {
            let name: String, size: DynamicTypeSize, language: String, card: CGFloat, expect: Expect
            var wraps = false
        }
        let cases = [
            // The review's scenarios (W3-1, W3-A11Y-1).
            Case(name: "Meditación", size: .xxxLarge, language: "es", card: 343, expect: .stacked),
            Case(name: "Leer 30 minutos", size: .xxxLarge, language: "es", card: 343, expect: .stacked),
            Case(name: "Read 30 Minutes", size: .xxxLarge, language: "en", card: 343, expect: .either),
            Case(name: "Meditate", size: .xLarge, language: "en", card: 343, expect: .either),
            Case(name: "Meditación", size: .large, language: "es", card: 343, expect: .either),
            // The default layout where it fits, a long name wrapping at its spaces beside the
            // buttons rather than pushed under them.
            Case(name: "Meditate", size: .large, language: "en", card: 370, expect: .oneRow),
            Case(name: "Drink a glass of water before breakfast", size: .large, language: "en",
                 card: 370, expect: .oneRow, wraps: true),
            // Narrow: the two buttons on their row still fit inside the card.
            Case(name: "Meditación", size: .xxxLarge, language: "es", card: 288, expect: .stacked),
            Case(name: "Meditate", size: .accessibility3, language: "en", card: 343, expect: .stacked),
        ]

        let subject = try habit("Header", values: days(-3...(-1)))
        subject.emoji = "\u{1F9D8}"
        let shell = ShellState(launchArguments: [])
        var window: UIWindow?
        for test in cases {
            subject.name = test.name
            let locale = Locale(identifier: test.language)
            let editLabel = try XCTUnwrap(localized("Edit history", language: test.language))
            // Above the card, the same button at its full width, to measure the card's against —
            // with the same tap area, which its accessibility frame is.
            let reference = Button {} label: {
                Label(editLabel, systemImage: "calendar").font(.subheadline.weight(.medium))
                    .tapTargetOutset(vertical: HabitDetailStatsCard.editHistoryTapOutset)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier(Self.referenceIdentifier)
            let card = VStack(alignment: .leading, spacing: 0) {
                reference
                HabitDetailStatsCard(habit: subject, stats: cache.stats(for: subject), shell: shell)
                    .frame(width: test.card)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dynamicTypeSize(test.size)
            .environment(\.locale, locale)
            if let window {
                window.rootViewController = hostingController(card)
            } else {
                window = try host(card)
            }
            let shown = try XCTUnwrap(window)
            let what = "\"\(test.name)\" at \(test.size), \(test.language), \(Int(test.card)) pt"

            var found: (name: [NSObject], edit: NSObject, share: NSObject, reference: NSObject)?
            try await waitUntil("the header of \(what)") {
                let names = self.elements(in: shown) { $0.accessibilityLabel == test.name }
                let buttons = self.elements(in: shown) { $0.accessibilityTraits.contains(.button) }
                let identified = { (id: String) in buttons.first { self.identifier(of: $0) == id } }
                guard let edit = identified(HabitDetailStatsCard.editHistoryIdentifier),
                      edit.accessibilityLabel == editLabel,
                      let reference = identified(Self.referenceIdentifier),
                      let share = buttons.first(where: { $0 !== edit && $0 !== reference }),
                      !names.isEmpty, names.allSatisfy({ !$0.accessibilityFrame.isEmpty })
                else { return false }
                found = (names, edit, share, reference)
                return true
            }
            try await Task.sleep(for: .milliseconds(150))
            let elements = try XCTUnwrap(found)
            XCTAssertEqual(elements.name.count, 1, "\(what): the name is read once (the probe is hidden)")
            let name = elements.name[0].accessibilityFrame
            // The buttons as drawn: their accessibility frames are their tap areas, which reach
            // past the labels (`tapTargetOutset`, gate 8).
            let edit = elements.edit.accessibilityFrame.insetBy(dx: 0, dy: HabitDetailStatsCard.editHistoryTapOutset)
            let share = elements.share.accessibilityFrame.insetBy(dx: HabitDetailStatsCard.shareTapOutset.width,
                                                                  dy: HabitDetailStatsCard.shareTapOutset.height)
            // …and those areas are at least 44 pt (Share 44 × 44) at every size the cases take.
            XCTAssertGreaterThanOrEqual(elements.edit.accessibilityFrame.height, 43.5, "\(what): Edit history's tap area")
            XCTAssertGreaterThanOrEqual(elements.share.accessibilityFrame.height, 43.5, "\(what): Share's tap area")
            XCTAssertGreaterThanOrEqual(elements.share.accessibilityFrame.width, 43.5, "\(what): Share's tap area")

            let font = Font.title3.bold()
            let widest = DetailCardHeaderLayout.unbreakableRuns(of: test.name)
                .map { idealSize(of: Text(verbatim: $0).font(font), at: test.size, locale: locale).width }.max() ?? 0
            XCTAssertGreaterThanOrEqual(name.width + 1, widest, "\(what): a word of the name broke inside (\(name))")

            // The card starts at the window's leading edge; its padding is 16 pt each side.
            for (label, frame) in [("name", name), ("Edit history", edit), ("Share", share)] {
                XCTAssertGreaterThanOrEqual(frame.minX, 15.5, "\(what): \(label) inside the card (\(frame))")
                XCTAssertLessThanOrEqual(frame.maxX, test.card - 15.5, "\(what): \(label) inside the card (\(frame))")
            }
            // Never "Edit hi…": as wide as the reference. Only on a row of its own at the
            // accessibility sizes may it wrap, when the card is narrower than the two buttons.
            if test.expect != .stacked || !test.size.isAccessibilitySize {
                XCTAssertEqual(edit.width, elements.reference.accessibilityFrame.width, accuracy: 0.5,
                               "\(what): Edit history at its full width")
            }

            let stacked = edit.minY >= name.maxY - 0.5 && share.minY >= name.maxY - 0.5
            let beside = edit.minX >= name.maxX - 0.5 && edit.midY > name.minY && edit.midY < name.maxY
            switch test.expect {
            case .stacked: XCTAssertTrue(stacked, "\(what): the buttons under the name (name \(name), edit \(edit))")
            case .oneRow: XCTAssertTrue(beside, "\(what): the buttons beside the name (name \(name), edit \(edit))")
            case .either: XCTAssertTrue(stacked || beside, "\(what): name \(name), edit \(edit)")
            }
            if test.wraps {
                let line = idealSize(of: Text(verbatim: test.name).font(font), at: test.size, locale: locale).height
                XCTAssertGreaterThan(name.height, line * 1.5, "\(what): the name wraps at its spaces")
            }
        }
    }

    // MARK: - The cards' pure parts

    /// The change beside the score is the difference of the two scores as drawn, never the
    /// rounded difference: "74" over "+4" when it read 70 thirty days ago, although the raw change
    /// is 4.8 points.
    func testTheStrengthChangeIsTheDifferenceOfTheDrawnScores() {
        XCTAssertEqual(StrengthCard.displayedChange(current: 0.744, delta: 0.048), 4)
        XCTAssertEqual(StrengthCard.displayedChange(current: 0.74, delta: 0.05), 5)
        XCTAssertEqual(StrengthCard.displayedChange(current: 0.5, delta: -0.1), -10)
        XCTAssertEqual(StrengthCard.displayedChange(current: 0.3, delta: 0), 0)
        XCTAssertEqual(StrengthCard.displayedChange(current: 1, delta: 1), 100, "a habit younger than the window")
    }

    /// A run's dates: in UTC (a day-key is its day's UTC midnight; the Americas would draw the day
    /// before), one date for a one-day run, and the year only when the run is not all in this
    /// year.
    func testARunsDatesAreItsOwnDaysWithTheYearOnlyWhenNeeded() {
        let utc = HabitCalendar.utc
        func key(_ y: Int, _ m: Int, _ d: Int) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d))! }
        func run(_ start: Date, _ end: Date) -> HabitStats.StreakRange {
            HabitStats.StreakRange(start: start, end: end, length: 1, isCurrent: false)
        }
        let en = Locale(identifier: "en_US"), today = key(2026, 10, 15)

        let september = BestStreaksCard.dates(of: run(key(2026, 9, 1), key(2026, 9, 12)), today: today, locale: en)
        XCTAssertTrue(september.contains("Sep") && september.contains("1") && september.contains("12"), september)
        XCTAssertFalse(september.contains("2026"), september)
        XCTAssertFalse(september.contains("Aug") || september.contains("31"), "never the day before: \(september)")

        XCTAssertEqual(BestStreaksCard.dates(of: run(key(2026, 9, 1), key(2026, 9, 1)), today: today, locale: en), "Sep 1")

        let lastYear = BestStreaksCard.dates(of: run(key(2025, 12, 28), key(2026, 1, 3)), today: today, locale: en)
        XCTAssertTrue(lastYear.contains("2025") && lastYear.contains("Dec") && lastYear.contains("Jan"), lastYear)

        let ja = BestStreaksCard.dates(of: run(key(2026, 9, 1), key(2026, 9, 12)), today: today,
                                       locale: Locale(identifier: "ja_JP"))
        XCTAssertTrue(ja.contains("9月1日"), ja)
    }

    /// The 8-week cards' weeks: 8 Mondays a week apart, oldest first, the last one this week's —
    /// the weeks `HabitStats.weeklyStrength` buckets.
    func testTheEightWeeksEndWithThisWeeksMonday() throws {
        let mondays = StatsWeeks.mondays(endingWithWeekOf: todayKey)
        XCTAssertEqual(mondays.count, 8)
        for monday in mondays { XCTAssertEqual(HabitCalendar.utc.component(.weekday, from: monday), 2) }
        for (a, b) in zip(mondays, mondays.dropFirst()) { XCTAssertEqual(b.timeIntervalSince(a), 7 * 86_400) }
        let last = try XCTUnwrap(mondays.last)
        XCTAssertLessThanOrEqual(last, todayKey)
        XCTAssertLessThan(todayKey.timeIntervalSince(last), 7 * 86_400)
        XCTAssertEqual(StatsWeeks.label.string(from: HabitCalendar.utc.date(from: DateComponents(year: 2026, month: 9, day: 28))!),
                       "9/28", "the bar label, in UTC")
    }

    // MARK: - Hosting

    /// `view` over this test's store and cache, in the picked language's locale, in a window of
    /// its own on the host app's scene, with the accessibility tree built.
    private func host(_ view: some View) throws -> UIWindow {
        automation = try XCTUnwrap(AccessibilityAutomation.enable(), "the accessibility runtime's automation switch")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = hostingController(view)
        window.makeKeyAndVisible()
        self.window = window
        return window
    }

    /// `view` over this test's store and cache, in the picked language's locale unless it sets
    /// its own: for a window `host` made, to show another view in.
    private func hostingController(_ view: some View) -> UIViewController {
        UIHostingController(rootView: AnyView(
            view
                .modelContainer(container)
                .environment(\.statsCache, cache)
                .environment(\.locale, LanguageManager.shared.locale ?? .current)))
    }

    /// The header test's full-width Edit history button, outside the card.
    private static let referenceIdentifier = "test.referenceEditHistory"

    /// `view` at its ideal size (a text on one line) at `size`, as SwiftUI lays it out.
    private func idealSize(of view: some View, at size: DynamicTypeSize, locale: Locale) -> CGSize {
        let measured = UIHostingController(rootView: view.fixedSize().dynamicTypeSize(size).environment(\.locale, locale))
        return measured.sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    /// `key` in the app's catalog for `language` (the source string for English).
    private func localized(_ key: String, language: String) -> String? {
        guard language != "en" else { return key }
        return Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))?
            .localizedString(forKey: key, value: nil, table: nil)
    }

    /// The heatmap's VoiceOver value, as the app words it for a day-unit habit.
    private func summary(completed: Int, streak: Int) -> String {
        let total = HeatmapLayout.dayCount
        return appLocalized("\(completed) of \(total) days completed, \(streak) day streak")
    }

    /// The heatmap's one element: labelled Activity, with a value (the card's header shares the
    /// label and has none).
    private func gridElement(in window: UIWindow) -> NSObject? {
        elements(in: window) {
            $0.accessibilityLabel == appLocalized("Activity") && !($0.accessibilityValue ?? "").isEmpty
        }.first
    }

    private func gridValue(in window: UIWindow) -> String? { gridElement(in: window)?.accessibilityValue }

    /// The whole numbers spoken by the first element whose label starts with `prefix` (a tile:
    /// "Current Streak, 10, days").
    private func numbers(startingWith prefix: String, in window: UIWindow) -> [Int] {
        guard let element = elements(in: window, where: { ($0.accessibilityLabel ?? "").hasPrefix(prefix) }).first
        else { return [] }
        let spoken = [element.accessibilityLabel, element.accessibilityValue].compactMap { $0 }.joined(separator: " ")
        return spoken.split { !$0.isNumber }.compactMap { Int($0) }
    }

    /// An element's accessibility identifier, which SwiftUI's elements answer without adopting
    /// UIAccessibilityIdentification in their type.
    private func identifier(of element: NSObject) -> String? {
        if let identified = element as? UIAccessibilityIdentification { return identified.accessibilityIdentifier }
        let selector = NSSelectorFromString("accessibilityIdentifier")
        guard element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue() as? String
    }

    /// The distinct accessibility elements under `root` that `matches`, in tree order.
    private func elements(in root: NSObject, where matches: (NSObject) -> Bool) -> [NSObject] {
        var seen = Set<ObjectIdentifier>()
        var found: [NSObject] = []
        collect(in: root, where: matches, seen: &seen, found: &found, depth: 0)
        return found
    }

    private func collect(in root: NSObject, where matches: (NSObject) -> Bool,
                         seen: inout Set<ObjectIdentifier>, found: inout [NSObject], depth: Int) {
        guard depth < 80 else { return }
        if root.isAccessibilityElement, matches(root), seen.insert(ObjectIdentifier(root)).inserted {
            found.append(root)
        }
        if root.accessibilityElementsHidden { return }
        var children: [NSObject] = (root.accessibilityElements as? [NSObject]) ?? []
        let count = root.accessibilityElementCount()
        if children.isEmpty, count != NSNotFound, count > 0 {
            children = (0..<count).compactMap { root.accessibilityElement(at: $0) as? NSObject }
        }
        if let view = root as? UIView {
            guard !view.isHidden else { return }
            children += view.subviews
        }
        for child in children {
            collect(in: child, where: matches, seen: &seen, found: &found, depth: depth + 1)
        }
    }

    /// Lets SwiftUI and UIKit run until `condition` holds, or fails after five seconds.
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("timed out waiting: \(what)")
                throw XCTSkip("timed out")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

// MARK: - D12: the locked card's preview (RELEASE-1.4.2.md, W4)

extension StatsRenderTests {

    /// The locked Advanced Analytics card, as Statistics draws it for a free user over `stats`.
    private func lockedCard(_ stats: HabitStats) -> some View {
        ProLockedCard(
            title: "Advanced Analytics",
            message: "Insights, the 8-week trend, the strength chart, your top 5 streaks and an Overview of all your habits",
            preview: stats
        ) {}
    }

    /// The whole numbers in `text`, in order.
    private func numbers(in text: String) -> [Int] {
        text.split { !$0.isNumber }.compactMap { Int($0) }
    }

    /// "Stride Pro has N insights about this habit" counts exactly the lines InsightsCard draws
    /// for the same stats — through InsightsCard's own `lines(for:)`, so the two cannot drift —
    /// and is not shown when it would say 0.
    ///
    /// Also a guard on what the card speaks (one element: the Button merges its children): no
    /// number but the message's own and the count. Today the preview draws only shapes, which are
    /// no element and add nothing to the label, so this cannot catch a hidden preview being made
    /// visible; it fails when any spoken number — a score or a date added to the preview or
    /// anywhere in the card without hiding it — reaches the label. The preview's own claim (no
    /// readable value) is `testThePreviewDrawsLevelsNotScores`.
    ///
    /// The users of `testInsightsSayNothingToAUserWhoNeverMisses`: one who never misses (no
    /// line), and one who missed a Tuesday, on Friday (Toughest on Tuesday, Down vs last week: 2 lines).
    func testTheLockedCardCountsInsightsCardsLines() async throws {
        let created = Self.key(5, 1)
        let may = Self.keys(from: created, count: 31)
        let neverHabit = try habit("Read", created: created, checkedIn: may)
        let missedHabit = try habit("Run", created: created,
                                    checkedIn: may + [Self.key(6, 1), Self.key(6, 3), Self.key(6, 4)])
        let cases: [(name: String, habit: Habit, stats: HabitStats, lines: Int)] = [
            ("never misses", neverHabit, stats(neverHabit, today: Self.key(6, 1)), 0),
            ("missed a Tuesday", missedHabit, stats(missedHabit, today: Self.key(6, 5)), 2),
        ]
        let title = appLocalized("Advanced Analytics")
        let message = appLocalized("Insights, the 8-week trend, the strength chart, your top 5 streaks and an Overview of all your habits")
        let insightsHeader = appLocalized("Insights")
        // D7's empty states are drawn by the card, never counted as lines (W5).
        let emptyStates = [appLocalized("Insights appear after your first full week"),
                           appLocalized("Nothing to compare yet this week"),
                           appLocalized("Not enough recent check-ins to compare")]
        let marker = "test.lockedCard.marker"
        let window = try host(Text(verbatim: marker))

        for item in cases {
            let name = item.name, expected = item.lines
            XCTAssertEqual(InsightsCard.lines(for: item.stats).count, expected, "\(name): InsightsCard's lines")
            XCTAssertEqual(ProLockedCard.insightCount(item.stats), expected, "\(name): the locked card's count")
            XCTAssertTrue(item.stats.weeklyStrength.contains { $0 > 0 }, "\(name): a preview with a shape to hide")

            // What InsightsCard draws: its rows under the header.
            window.rootViewController = hostingController(VStack {
                Text(verbatim: marker)
                InsightsCard(habit: item.habit, stats: item.stats)
            })
            var rows: [String] = []
            var shownEmpty: [String] = []
            try await waitUntil("\(name): InsightsCard's render") {
                let labels = self.elements(in: window) { _ in true }.compactMap(\.accessibilityLabel)
                rows = labels.filter { $0 != marker && $0 != insightsHeader && !emptyStates.contains($0) }
                shownEmpty = labels.filter { emptyStates.contains($0) }
                return labels.contains(marker) && labels.contains(insightsHeader)
            }
            XCTAssertEqual(rows.count, expected, "\(name): the rows InsightsCard drew: \(rows)")
            XCTAssertEqual(shownEmpty.count, expected == 0 ? 1 : 0, "\(name): one empty state, only with no line")

            // What the locked card says over the same stats.
            window.rootViewController = hostingController(lockedCard(item.stats))
            var label = ""
            try await waitUntil("\(name): the locked card") {
                label = self.elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(title) }
                    .first?.accessibilityLabel ?? ""
                return !label.isEmpty
            }
            let countLine = appLocalized("Stride Pro has \(expected) insights about this habit")
            XCTAssertEqual(label.contains(countLine), expected >= 1,
                           "\(name): the count line only with 1 or more: \(label)")
            XCTAssertEqual(numbers(in: label), numbers(in: message) + (expected >= 1 ? [expected] : []),
                           "\(name): the card speaks only the message's numbers and the count: \(label)")
        }
    }

    /// The preview draws levels, not scores (D12): each week against the series' own highest, in
    /// three steps, so the tallest bar is always full height whatever the score, and weeks a few
    /// points apart look the same. Two habits whose scores differ by a factor draw identical
    /// previews; nothing absolute (the free Strength tile's number) calibrates them.
    func testThePreviewDrawsLevelsNotScores() {
        XCTAssertEqual(StrengthShapePreview.levels([0, 0, 0]), [0, 0, 0], "nothing yet: all flat")
        XCTAssertEqual(StrengthShapePreview.levels([0, 0.1, 0.2, 0.3]), [0, 1, 2, 3])
        XCTAssertEqual(StrengthShapePreview.levels([0, 0.25, 0.5, 0.75]), [0, 1, 2, 3],
                       "scaled to the series' own highest: the same shape as the line above")
        XCTAssertEqual(StrengthShapePreview.levels([0.70, 0.72, 0.74, 0.76]), [3, 3, 3, 3],
                       "weeks a few points apart cannot be told apart")
        XCTAssertEqual(StrengthShapePreview.levels([0.9, 0.3]), StrengthShapePreview.levels([0.6, 0.2]),
                       "no absolute value survives")
        let real = [0.12, 0.3, 0.41, 0.55, 0.62, 0.7, 0.73, 0.8]
        let drawn = StrengthShapePreview.levels(real)
        XCTAssertEqual(drawn.count, real.count)
        XCTAssertTrue(drawn.allSatisfy { (0...StrengthShapePreview.levelCount).contains($0) })
        XCTAssertLessThanOrEqual(Set(drawn).count, StrengthShapePreview.levelCount + 1, "at most 4 heights for 8 weeks")
        XCTAssertEqual(drawn.last, StrengthShapePreview.levelCount, "the highest week is always full height")
    }
}

import XCTest
import SwiftData
import SwiftUI
@testable import Stride

/// Statistics' scopes and the Overview (RELEASE-1.5.1.md D1), hosted: the real StatsView over an
/// in-memory store and a StatsCache of its own with no observers (as StatsRenderTests), in a
/// window of its own on the host app's scene, read off the accessibility tree.
///
/// - the chips: All, then the groups with a live member (by `sortOrder`, then `id`), then the
///   habits; a group that loses its last member falls back to All;
/// - Pro off: the locked card of the feature that holds the Overview, and no Overview number;
/// - the Overview's rate is the mean of the member rates it lists, in raw values (gate 2);
/// - a habit chip draws the habit's cards exactly as before 1.5.1;
/// - one cache read per render, and each habit built once.
@MainActor
final class StatsOverviewRenderTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var cache: StatsCache!
    private var window: UIWindow?
    private var automation: Bool?
    /// As StatsRenderTests: a hosted view's task can outlive its window, and a context whose
    /// container was released traps.
    private static var retiredContainers: [ModelContainer] = []

    private let calendar = Calendar.current
    /// Today as Statistics keys it (`DailyProgress.today`).
    private var todayKey: Date { DailyProgress.today(now: Date(), calendar: calendar) }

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

    // MARK: - The chips

    /// The pure order: groups with a live member only, by `sortOrder`, then `id` (two groups
    /// created offline with the same `max + 1`); and the resolution of each scope.
    func testTheChipGroupsAndTheScopesResolution() {
        let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
        let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
        let empty = UUID()
        let groups = [(id: b, sortOrder: 1.0), (id: empty, sortOrder: 0.0), (id: c, sortOrder: 0.5), (id: a, sortOrder: 1.0)]
        XCTAssertEqual(StatsScope.chipGroupIDs(groups: groups, memberGroupIDs: [a, b, c]), [c, a, b],
                       "by sortOrder, then id; the group with no live member has no chip")

        let first = UUID(), second = UUID()
        let habits = [first, second]
        XCTAssertEqual(StatsScope.resolve(nil, habitIDs: habits, groupChipIDs: [a]), .habit(first), "no pick: the first habit")
        XCTAssertEqual(StatsScope.resolve(.habit(second), habitIDs: habits, groupChipIDs: [a]), .habit(second))
        XCTAssertEqual(StatsScope.resolve(.habit(UUID()), habitIDs: habits, groupChipIDs: [a]), .habit(first),
                       "a habit that is gone: the first, as before 1.5.1")
        XCTAssertEqual(StatsScope.resolve(.all, habitIDs: habits, groupChipIDs: []), .all)
        XCTAssertEqual(StatsScope.resolve(.group(a), habitIDs: habits, groupChipIDs: [a]), .group(a))
        XCTAssertEqual(StatsScope.resolve(.group(empty), habitIDs: habits, groupChipIDs: [a]), .all,
                       "a group with no chip falls back to All")
        XCTAssertNil(StatsScope.resolve(.all, habitIDs: [], groupChipIDs: []), "no habit: the empty state")
    }

    /// Rendered: All, then Body and Mind (Mind's `sortOrder` first), not Empty (no member) and not
    /// Shelf (its only member archived), then the habits in their order. Each chip is a button;
    /// the pick says "selected" and carries the selected trait. With no group, All and the habits.
    func testTheChipsAreAllThenGroupsWithALiveMemberThenHabits() async throws {
        let body = group("Body", sortOrder: 2)
        let mind = group("Mind", sortOrder: 1)
        _ = group("Empty", sortOrder: 0)
        let shelf = group("Shelf", sortOrder: 3)
        try habit("Jog", order: 0, group: body, days: 0...10)
        try habit("Yoga", order: 1, group: mind, days: 0...10)
        try habit("Nap", order: 2, group: nil, days: 0...10)
        let old = try habit("Old", order: 3, group: shelf, days: 0...10)
        old.isArchived = true
        try context.save()

        let shell = ShellState(launchArguments: [])
        shell.statsScope = .group(mind.id)
        let window = try host(StatsView(shell: shell, isPro: true))
        // Groups by `sortOrder`: Empty (0) has no live member, Mind (1), Body (2), Shelf (3) only an
        // archived one.
        let expected = [appLocalized("All"), appLocalized("\("Mind"), selected"), "Body", "Jog", "Yoga", "Nap"]
        var chips: [NSObject] = []
        try await waitUntil("the chips in order") {
            chips = self.chips(expected, in: window)
            return chips.compactMap(\.accessibilityLabel) == expected
        }
        XCTAssertTrue(chips.allSatisfy { $0.accessibilityTraits.contains(.button) }, "each chip is a button")
        XCTAssertEqual(chips.map { $0.accessibilityTraits.contains(.selected) }, [false, true, false, false, false, false],
                       "only the pick carries the selected trait")
        XCTAssertTrue(elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix("Empty") || $0.accessibilityLabel == "Shelf" }
            .isEmpty, "no chip for a group without a live member")

        // Ungrouped: All and the habits only.
        for habit in try context.fetch(FetchDescriptor<Habit>()) { habit.groupId = nil }
        try context.save()
        let ungrouped = [appLocalized("\(appLocalized("All")), selected"), "Jog", "Yoga", "Nap"]
        try await waitUntil("All and the habits, All picked (Mind lost its member)") {
            self.chips(ungrouped, in: window).compactMap(\.accessibilityLabel) == ungrouped
                && self.elements(in: window) { $0.accessibilityLabel == "Body" }.isEmpty
        }
    }

    /// D1: a group whose last member leaves falls back to All — the All chip is the pick and All's
    /// Overview is drawn — and a tap on a group chip picks it.
    func testAGroupThatLosesItsLastMemberFallsBackToAll() async throws {
        let body = group("Body", sortOrder: 0)
        let jog = try habit("Jog", order: 0, group: body, days: 0...10)
        try habit("Nap", order: 1, group: nil, days: 0...5)
        let shell = ShellState(launchArguments: [])
        let window = try host(StatsView(shell: shell, isPro: true))

        let bodyChip = try await firstElement(identified: StatsScopeChip.groupIdentifier(body.id), in: window)
        XCTAssertTrue(bodyChip.accessibilityActivate(), "the group chip's activation")
        XCTAssertEqual(shell.statsScope, .group(body.id))
        try await waitUntil("Body's Overview, one member") {
            self.label(of: StatsScopeChip.groupIdentifier(body.id), in: window) == appLocalized("\("Body"), selected")
                && self.memberRows(in: window).count == 1
        }

        jog.groupId = nil
        try context.save()
        try await waitUntil("All picked, its Overview over both habits") {
            self.label(of: StatsScopeChip.allIdentifier, in: window) == appLocalized("\(appLocalized("All")), selected")
                && self.memberRows(in: window).count == 2
        }
        XCTAssertNil(identifiedElement(StatsScopeChip.groupIdentifier(body.id), in: window), "Body has no chip")
    }

    // MARK: - The gates

    /// Pro off (free or lapsed): All shows Advanced Analytics' locked card, a group Habit Groups'
    /// (D1, Q2), each speaking no number but its message's, and no Overview number anywhere. The
    /// free OverallStatsCard stays. The group card's tap opens the paywall for `.groups`.
    func testProOffShowsTheLockAndNoNumbers() async throws {
        let body = group("Body", sortOrder: 0)
        try habit("Jog", order: 0, group: body, days: -40...0)
        try habit("Nap", order: 1, group: body, days: -40...(-2))
        let shell = ShellState(launchArguments: [])
        shell.statsScope = .all
        let window = try host(StatsView(shell: shell, isPro: false))

        let analytics = appLocalized("Advanced Analytics")
        let analyticsMessage = appLocalized("Insights, the 8-week trend, the strength chart, your top 5 streaks and an Overview of all your habits")
        var card: NSObject?
        try await waitUntil("All's locked card") {
            card = self.elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(analytics) }.first
            return card != nil
        }
        let allLabel = card?.accessibilityLabel ?? ""
        XCTAssertEqual(numbers(in: allLabel), numbers(in: analyticsMessage),
                       "only the message's numbers: no rate, strength or insight count: \(allLabel)")
        assertNoOverview(in: window)
        XCTAssertFalse(elements(in: window) { $0.accessibilityLabel == appLocalized("30-day average") }.isEmpty,
                       "the free OverallStatsCard stays")

        shell.statsScope = .group(body.id)
        let groups = appLocalized("Habit Groups")
        try await waitUntil("the group's locked card") {
            card = self.elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(groups) }.first
            return card != nil
        }
        let groupLabel = card?.accessibilityLabel ?? ""
        XCTAssertEqual(numbers(in: groupLabel), [], "no number on Habit Groups' card: \(groupLabel)")
        assertNoOverview(in: window)

        XCTAssertTrue(try XCTUnwrap(card).accessibilityActivate(), "the locked card's tap")
        XCTAssertEqual(shell.request, .paywall(trigger: .groups, resume: nil), "Habit Groups' paywall, resuming nothing")
    }

    // MARK: - The numbers (gate 2)

    /// The Overview's rate is the mean of the member rates it lists, in raw values; the printed
    /// rate and each printed row are those values truncated (`StatsInsights.percent`), rows
    /// strongest first. A row's tap selects that habit's chip.
    func testTheOverviewsRateIsTheMeanOfTheMemberRatesItLists() async throws {
        let every = try habit("Jog", order: 0, group: nil, days: -45...0)
        let alternate = try habit("Yoga", order: 1, group: nil, days: Array(stride(from: -45, through: 0, by: 2)))
        let young = try habit("Nap", order: 2, group: nil, days: -6...(-2), createdDaysAgo: 8)
        let habits = [every, alternate, young]
        if context.hasChanges { try context.save() }
        let before = try storeSnapshot()
        let shell = ShellState(launchArguments: [])
        shell.statsScope = .all
        let window = try host(StatsView(shell: shell, isPro: true))

        // The same entries the view reads, as of the same day-key.
        let stats = cache.stats(for: habits, today: todayKey, calendar: calendar)
        guard case .overview(let overview) = OverviewMath.overview(of: OverviewCard.members(of: habits, stats: stats),
                                                                     today: todayKey)
        else { return XCTFail("an Overview") }
        let rates = overview.ranking.compactMap(\.rate)
        XCTAssertEqual(rates.count, 3)
        XCTAssertEqual(overview.rate, rates.reduce(0, +) / Double(rates.count), accuracy: 1e-12,
                       "gate 2: the rate is the mean of the listed rates, raw")

        let ratePrinted = OverviewCard.percentText(overview.rate)
        try await waitUntil("the printed rate and the rows") {
            self.spoken(self.identifiedElement(OverviewCard.rateIdentifier, in: window)).contains(ratePrinted)
                && self.memberRows(in: window).count == 3
        }
        // Q10: the free card's "30d Avg" just above is the same number, by the same rule.
        let average = try XCTUnwrap(elements(in: window) { ($0.accessibilityLabel ?? "") == appLocalized("30-day average") }.first)
        XCTAssertEqual(average.accessibilityValue, ratePrinted, "30d Avg = the Overview's 30-Day Rate")
        // Data safety 5 (Gemini N8): the Overview writes nothing.
        XCTAssertFalse(context.hasChanges, "nothing pending")
        XCTAssertEqual(try storeSnapshot(), before, "row counts and every updatedAt unchanged")
        let rows = memberRows(in: window)
        XCTAssertEqual(rows.compactMap { identifier(of: $0) }, overview.ranking.map { OverviewCard.memberIdentifier($0.id) },
                       "strongest first")
        for (row, member) in zip(rows, overview.ranking) {
            let strength = HabitScore.displayValue(member.strength)
            let percent = StatsInsights.percent(try XCTUnwrap(member.rate))
            XCTAssertEqual(row.accessibilityValue, appLocalized("Strength \(strength), 30-day rate \(percent)%"))
        }

        let last = try XCTUnwrap(overview.ranking.last)
        XCTAssertTrue(try XCTUnwrap(rows.last).accessibilityActivate(), "a row's tap")
        XCTAssertEqual(shell.statsScope, .habit(last.id), "selects that habit's chip")
        try await waitUntil("that habit's detail") { self.memberRows(in: window).isEmpty && self.hasEditHistory(in: window) }
        // Q10: the detail it opens prints the row's rate.
        let tile = elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(appLocalized("30-Day Rate")) }
        XCTAssertEqual(tile.count, 1, "the detail's 30-Day Rate tile")
        XCTAssertTrue(spoken(tile.first).contains(OverviewCard.percentText(try XCTUnwrap(last.rate))),
                      "\(spoken(tile.first)) prints the row's rate")
    }

    /// The change is truncated as the percents are, but never below a whole point the subtraction
    /// only just missed: 60 % after 40 % reads +20, not +19 (Gemini N7).
    func testTheRateChangeReadsTheWholePointsItIs() {
        XCTAssertEqual(OverviewCard.ratePoints(0.6 - 0.4), 20)
        XCTAssertEqual(OverviewCard.ratePoints(0.4 - 0.5), -10)
        XCTAssertEqual(OverviewCard.ratePoints(0.2 - 0.7), -50)
        XCTAssertEqual(OverviewCard.ratePoints(0.059), 5, "5.9 points read +5, as 62.9 % reads 62 %")
        XCTAssertEqual(OverviewCard.ratePoints(-0.059), -5)
        XCTAssertEqual(OverviewCard.ratePoints(0), 0)
    }

    // MARK: - A habit: unchanged

    /// D1: with a habit's chip picked, Statistics draws what it drew before 1.5.1 — the habit's
    /// detail card (Edit history), Pro's cards or Advanced Analytics' locked card with the
    /// habit's insight count, the weekday chart and the heatmap — and no Overview.
    func testAHabitChipShowsTodaysDetailUnchanged() async throws {
        let body = group("Body", sortOrder: 0)
        try habit("Jog", order: 0, group: body, days: -20...0)
        let yoga = try habit("Yoga", order: 1, group: body, days: -20...(-1))
        for isPro in [true, false] {
            let shell = ShellState(launchArguments: [])
            shell.statsHabitID = yoga.id
            let window = try host(StatsView(shell: shell, isPro: isPro))
            try await waitUntil("Yoga's detail, Pro \(isPro)") {
                self.elements(in: window) { $0.accessibilityLabel == appLocalized("\("Yoga"), selected") }.count == 1
                    && self.hasEditHistory(in: window)
                    && !self.elements(in: window) { $0.accessibilityLabel == appLocalized("Activity") }.isEmpty
            }
            if isPro {
                XCTAssertFalse(elements(in: window) { $0.accessibilityLabel == appLocalized("Insights") }.isEmpty, "Insights")
                XCTAssertFalse(elements(in: window) { $0.accessibilityLabel == appLocalized("8-Week Trend") }.isEmpty, "Trend")
            } else {
                let analytics = appLocalized("Advanced Analytics")
                XCTAssertFalse(elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(analytics) }.isEmpty,
                               "Advanced Analytics' locked card")
            }
            assertNoOverview(in: window)
            XCTAssertEqual(shell.statsScope, .habit(yoga.id))
            closeWindow()
        }
    }

    // MARK: - One read per render

    /// D1's "one read": every render of Statistics' content reads the cache once (OverallStatsCard,
    /// the Overview and a habit's cards take what that read returned), and after a clear-all the
    /// first render builds each habit once — however often the chips then move. StatsCache counts
    /// rebuilds, not reads, so the reads are counted where StatsView makes its one
    /// (`StatsView.cacheReads`, `contentRenders`).
    func testOneCacheReadPerStatisticsRender() async throws {
        let body = group("Body", sortOrder: 0)
        let jog = try habit("Jog", order: 0, group: body, days: -30...0)
        try habit("Yoga", order: 1, group: body, days: -30...(-1))
        try habit("Nap", order: 2, group: nil, days: -10...0)
        cache.invalidateAll()
        let rebuilds = cache.rebuildCount
        StatsView.contentRenders = 0
        StatsView.cacheReads = 0

        let shell = ShellState(launchArguments: [])
        shell.statsScope = .all
        let window = try host(StatsView(shell: shell, isPro: true))
        try await waitUntil("All's Overview") { self.memberRows(in: window).count == 3 }
        XCTAssertEqual(cache.rebuildCount - rebuilds, 3, "each habit built once for the card above and the Overview")

        shell.statsScope = .group(body.id)
        try await waitUntil("Body's Overview") { self.memberRows(in: window).count == 2 }
        shell.statsScope = .habit(jog.id)
        try await waitUntil("Jog's detail") { self.hasEditHistory(in: window) }

        XCTAssertGreaterThan(StatsView.contentRenders, 0)
        XCTAssertEqual(StatsView.cacheReads, StatsView.contentRenders, "one cache read per render")
        XCTAssertEqual(cache.rebuildCount - rebuilds, 3, "no scope builds a habit again")
    }

    // MARK: - Helpers

    /// The day-key `offset` days from today.
    /// Every row's updatedAt by its identity, and the row counts (Data safety 5).
    private struct StoreSnapshot: Equatable {
        let counts: [Int]
        let stamps: [PersistentIdentifier: Date?]
    }

    private func storeSnapshot() throws -> StoreSnapshot {
        let habits = try context.fetch(FetchDescriptor<Habit>())
        let records = try context.fetch(FetchDescriptor<HabitRecord>())
        let groups = try context.fetch(FetchDescriptor<HabitGroup>())
        var stamps: [PersistentIdentifier: Date?] = [:]
        for h in habits { stamps[h.persistentModelID] = h.updatedAt }
        for r in records { stamps[r.persistentModelID] = r.updatedAt }
        for g in groups { stamps[g.persistentModelID] = g.updatedAt }
        return StoreSnapshot(counts: [habits.count, records.count, groups.count], stamps: stamps)
    }

    private func day(_ offset: Int) -> Date {
        HabitCalendar.utc.date(byAdding: .day, value: offset, to: todayKey)!
    }

    @discardableResult
    private func group(_ name: String, sortOrder: Double) -> HabitGroup {
        let group = HabitGroup(name: name, colorHex: "#007AFF", sortOrder: sortOrder)
        context.insert(group)
        return group
    }

    /// A yes/no habit at `order`, in `group`, checked in on each day of `days` (offsets from today),
    /// created `createdDaysAgo` days ago, saved.
    @discardableResult
    private func habit(_ name: String, order: Double, group: HabitGroup?, days: some Sequence<Int>,
                       createdDaysAgo: Int = 400) throws -> Habit {
        let habit = Habit(name: name)
        habit.sortOrder = order
        habit.groupId = group?.id
        habit.createdAt = SyncTimestamp.floorToMillisecond(Date().addingTimeInterval(-86_400 * Double(createdDaysAgo)))
        context.insert(habit)
        habit.records = days.map { HabitRecord(date: day($0)) }
        try context.save()
        return habit
    }

    /// `view` over this test's store and cache, in the picked language's locale, in a window of
    /// its own on the host app's scene (replacing any earlier one), with the accessibility tree built.
    private func host(_ view: some View) throws -> UIWindow {
        closeWindow()
        if automation == nil {
            automation = try XCTUnwrap(AccessibilityAutomation.enable(), "the accessibility runtime's automation switch")
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: AnyView(
            view
                .modelContainer(container)
                .environment(\.statsCache, cache)
                .environment(\.locale, LanguageManager.shared.locale ?? .current)))
        window.makeKeyAndVisible()
        self.window = window
        return window
    }

    private func closeWindow() {
        guard let window else { return }
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        window.windowScene?.windows.first { $0 !== window }?.makeKey()
        self.window = nil
    }

    /// The first elements, in tree order, whose labels are among `labels`: the chip row comes
    /// before every card that could repeat a name.
    private func chips(_ labels: [String], in window: UIWindow) -> [NSObject] {
        let wanted = Set(labels)
        return Array(elements(in: window) { wanted.contains($0.accessibilityLabel ?? "") }.prefix(labels.count))
    }

    /// The Overview's member rows, in tree order.
    private func memberRows(in window: UIWindow) -> [NSObject] {
        let prefix = OverviewCard.memberIdentifier(UUID()).dropLast(36)
        return elements(in: window) { self.identifier(of: $0)?.hasPrefix(prefix) ?? false }
    }

    private func hasEditHistory(in window: UIWindow) -> Bool {
        identifiedElement(HabitDetailStatsCard.editHistoryIdentifier, in: window) != nil
    }

    /// No Overview: no header, no number, no row.
    private func assertNoOverview(in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(identifiedElement(OverviewCard.rateIdentifier, in: window), "no rate", file: file, line: line)
        XCTAssertNil(identifiedElement(OverviewCard.strengthIdentifier, in: window), "no strength", file: file, line: line)
        XCTAssertNil(identifiedElement(OverviewCard.emptyIdentifier, in: window), file: file, line: line)
        XCTAssertTrue(memberRows(in: window).isEmpty, "no member row", file: file, line: line)
        XCTAssertTrue(elements(in: window) { $0.accessibilityLabel == appLocalized("Overview") }.isEmpty,
                      "no Overview header", file: file, line: line)
    }

    private func identifiedElement(_ id: String, in root: NSObject) -> NSObject? {
        elements(in: root) { self.identifier(of: $0) == id }.first
    }

    private func label(of id: String, in root: NSObject) -> String? {
        identifiedElement(id, in: root)?.accessibilityLabel
    }

    private func firstElement(identified id: String, in root: NSObject) async throws -> NSObject {
        var found: NSObject?
        try await waitUntil("the element \(id)") {
            found = self.identifiedElement(id, in: root)
            return found != nil
        }
        return try XCTUnwrap(found)
    }

    /// An element's label and value, as VoiceOver speaks them.
    private func spoken(_ element: NSObject?) -> String {
        [element?.accessibilityLabel, element?.accessibilityValue].compactMap { $0 }.joined(separator: " ")
    }

    /// The whole numbers in `text`, in order.
    private func numbers(in text: String) -> [Int] {
        text.split { !$0.isNumber }.compactMap { Int($0) }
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

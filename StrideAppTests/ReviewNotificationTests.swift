import XCTest
import SwiftData
import UserNotifications
@testable import Stride

/// The Monday review notification end to end inside the app (RELEASE-1.5.1.md D4; reviews R1–R4,
/// R9; data safety 4 and 6): the request through `NotificationService` over a `RecordingCenter`
/// (never the host app's center), the switch in a throwaway suite (never `.standard`), the tap
/// through `ReviewTapDelivery` over a shell and an inbox of the test's own, and the handler's two
/// new answers. The pure rule, the budget and the inbox's expiry are StrideTests'
/// (ReviewNotificationRuleTests, ShellInboxTests); StoreKit's own outcomes are StoreKitStatusTests'.
@MainActor
final class ReviewNotificationTests: XCTestCase {

    private var center: RecordingCenter!
    private var scratch: ScratchDefaults!
    private var service: NotificationService!
    private var container: ModelContainer!
    private var context: ModelContext!
    /// The store's one habit before a test adds its own: reminder off, so it has no request, but
    /// the review request needs a habit (D4).
    private var habit: Habit!

    private let reviewID = "stride.review.weekly"

    override func setUp() {
        super.setUp()
        center = RecordingCenter()
        scratch = ScratchDefaults("review")
        service = NotificationService(center: center, defaults: scratch.defaults)
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = ModelContext(container)
        habit = Habit(name: "Run")
        context.insert(habit)
        try! context.save()
    }

    override func tearDown() {
        NotificationService.testOverride = nil
        scratch.remove()
        service = nil
        habit = nil
        center = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func setSwitch(_ on: Bool) {
        scratch.defaults.set(on, forKey: NotificationService.reviewSwitchKey)
    }

    private func seedReview() {
        center.add(service.reviewNotificationRequest(), withCompletionHandler: nil)
    }

    /// A specific-days habit with its reminder on at 07:30, on `mask`'s days (bit 0 = Sunday).
    private func insertHabit(days mask: Int) throws -> Habit {
        let habit = Habit(name: "H\(UUID().uuidString.prefix(4))")
        habit.reminderEnabled = true
        habit.reminderHour = 7
        habit.reminderMinute = 30
        habit.schedule = .specificDays
        habit.activeDaysMask = mask
        context.insert(habit)
        try context.save()
        return habit
    }

    /// Nine Sunday–Friday habits and one Sunday–Wednesday: a base plan of exactly 58 requests.
    private func insertExactly58() throws -> [Habit] {
        try (0..<9).map { _ in try insertHabit(days: 0b011_1111) } + [try insertHabit(days: 0b000_1111)]
    }

    private func habitIDs() -> Set<String> {
        Set(center.pending.keys.filter { ReminderPlan.isHabitRequest($0) })
    }

    /// Lets the service's own tasks run until `condition` holds, or fails after five seconds.
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting: \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func key(_ year: Int, _ month: Int, _ day: Int) -> Date {
        HabitCalendar.utc.date(from: DateComponents(year: year, month: month, day: day))!
    }

    // MARK: - The request

    /// On, by a Pro user with notifications allowed: `stride.review.weekly`, Mondays at 09:00,
    /// repeating and floating; generic text; the review category; no badge, nothing personal.
    func testTurningItOnAddsTheMondayRequestWithGenericText() async throws {
        let permission = await service.turnOnReviewNotification(modelContainer: container)

        XCTAssertEqual(permission, .allowed)
        XCTAssertTrue(service.isReviewNotificationOn)
        let request = try XCTUnwrap(center.pending[reviewID])
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.weekday, 2)
        XCTAssertEqual(trigger.dateComponents.hour, 9)
        XCTAssertEqual(trigger.dateComponents.minute, 0)
        XCTAssertNil(trigger.dateComponents.timeZone, "floating, like every other trigger")
        XCTAssertNil(trigger.dateComponents.day)
        let content = request.content
        XCTAssertEqual(content.title, appLocalized("Your Weekly Review is ready"))
        XCTAssertEqual(content.body, appLocalized("See how last week went."))
        XCTAssertEqual(content.categoryIdentifier, NotificationRouter.reviewCategory)
        XCTAssertTrue(content.userInfo.isEmpty, "nothing personal")
        XCTAssertNil(content.badge, "never a badge")
        XCTAssertNotNil(content.sound)
    }

    /// The request exists exactly when the switch is on, notifications deliver, and the refresh
    /// said `.entitled` — through the service, from no request and from one already pending.
    func testTheRequestExistsOnlyWhenOnAuthorizedAndEntitled() async {
        let statuses: [UNAuthorizationStatus] = [.authorized, .provisional, .denied, .notDetermined]
        for isOn in [false, true] {
            for status in statuses {
                for entitled in [false, true] {
                    for seeded in [false, true] {
                        center = RecordingCenter()
                        center.status = status
                        service = NotificationService(center: center, defaults: scratch.defaults)
                        setSwitch(isOn)
                        if seeded { seedReview() }

                        await service.applyReviewRule(entitled: entitled, modelContainer: container)

                        let delivers = status == .authorized || status == .provisional
                        XCTAssertEqual(center.pending[reviewID] != nil, isOn && delivers && entitled,
                                       "on \(isOn), \(status.rawValue), entitled \(entitled), seeded \(seeded)")
                        XCTAssertEqual(service.isReviewNotificationOn, isOn, "the rule never writes the switch")
                    }
                }
            }
        }
    }

    /// A lapse (`.none`) removes it and leaves the switch on; the renewal's `.entitled` brings it
    /// back. Kept, not re-added, while nothing changes.
    func testALapseRemovesItKeepsTheSwitchAndARenewalRestoresIt() async {
        setSwitch(true)
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID])
        let addsBefore = center.writes.filter { $0 == .add(reviewID) }.count

        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertEqual(center.writes.filter { $0 == .add(reviewID) }.count, addsBefore, "kept, not added again")

        await service.applyReviewRule(entitled: false, modelContainer: container)
        XCTAssertNil(center.pending[reviewID], "lapsed: removed")
        XCTAssertTrue(service.isReviewNotificationOn, "the switch stays on")

        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID], "renewed: back")
    }

    /// No habit, no request (D4: its tap would open "No habits yet"). Over a store without an
    /// unarchived habit the rule does not add it; the first habit back, the next full pass (every
    /// save reaches one) adds it with the answer the rule had; the last habit archived, the next
    /// pass removes it. The switch stays on throughout.
    func testNoHabitNoRequestAndTheFirstHabitBringsItBack() async throws {
        setSwitch(true)
        habit.isArchived = true
        try context.save()
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNil(center.pending[reviewID], "no habit: not added")

        habit.isArchived = false
        try context.save()
        service.scheduleAllHabitReminders(modelContainer: container)
        try await waitUntil("added with the first habit") { self.center.pending[self.reviewID] != nil }

        habit.isArchived = true
        try context.save()
        service.scheduleAllHabitReminders(modelContainer: container)
        try await waitUntil("removed with the last habit") { self.center.pending[self.reviewID] == nil }
        XCTAssertTrue(service.isReviewNotificationOn, "the rule never writes the switch")
    }

    /// The last habit gone before any answer in this process (a background launch's sync pull: no
    /// window, so no refresh): the full pass removes the request all the same. Removing it needs
    /// no Pro answer; only adding it does (second review round, S2).
    func testTheLastHabitGoneRemovesItBeforeAnyAnswer() throws {
        setSwitch(true)
        seedReview()
        service.scheduleAllHabitReminders(modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID], "a habit: kept, with no answer yet")

        habit.isArchived = true
        try context.save()
        service.scheduleAllHabitReminders(modelContainer: container)
        XCTAssertNil(center.pending[reviewID], "no habit: removed")
        XCTAssertTrue(service.isReviewNotificationOn, "the switch stays on")
    }

    /// A lapse (`.none`) still waiting on the center when the first habit comes back: the full
    /// pass's re-run carries the lapse, not the Pro answer before it, so no request is added for
    /// a lapsed user (second review round, S1).
    func testARefreshWaitingWhenTheFirstHabitComesBackKeepsItsAnswer() async throws {
        setSwitch(true)
        habit.isArchived = true
        try context.save()
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNil(center.pending[reviewID], "no habit: not added")
        let before = center.writes.count

        center.answersPendingLater = true
        let rule = service!, store = container!
        let lapse = Task { await rule.applyReviewRule(entitled: false, modelContainer: store) }
        try await Task.sleep(for: .milliseconds(50))
        habit.isArchived = false
        try context.save()
        service.scheduleAllHabitReminders(modelContainer: container)
        await lapse.value

        try await waitUntil("the re-run's pass") { self.center.writes[before...].contains(.remove([self.reviewID])) }
        XCTAssertNil(center.pending[reviewID], "lapsed: no request")
        XCTAssertFalse(center.writes[before...].contains(.add(reviewID)))
    }

    /// The rule with no store it can read says nothing about its habits: a missing request is not
    /// added, a pending one stays, and the next full pass that reads the store settles it (third
    /// review round, T1).
    func testAStoreItCannotReadLeavesTheRequestAsItIs() async throws {
        setSwitch(true)
        await service.applyReviewRule(entitled: true, modelContainer: nil)
        XCTAssertNil(center.pending[reviewID], "not known to have a habit: not added")
        service.scheduleAllHabitReminders(modelContainer: container)
        try await waitUntil("added once the store is read") { self.center.pending[self.reviewID] != nil }

        let other = NotificationService(center: center, defaults: scratch.defaults)
        await other.applyReviewRule(entitled: true, modelContainer: nil)
        XCTAssertNotNil(center.pending[reviewID], "pending: kept")
    }

    /// The switch restored on to a new device, where iOS never asked: the refresh adds nothing, and
    /// the permission given anywhere — a habit's reminder here — adds the request then, not at the
    /// next launch (third review round, T2).
    func testAPermissionGivenElsewhereAddsIt() async throws {
        setSwitch(true)
        center.status = .notDetermined
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNil(center.pending[reviewID])

        let permission = await service.ensureReminderPermission(schedulingExistingIn: container)
        XCTAssertEqual(permission, .allowed)
        try await waitUntil("the request") { self.center.pending[self.reviewID] != nil }
    }

    /// `.unverified` changes nothing either way: a pending request stays, a missing one is not
    /// added.
    func testAnUnverifiedRefreshChangesNothing() async {
        setSwitch(true)
        seedReview()
        let writes = center.writes.count
        await service.applyReviewRule(entitled: nil, modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID])
        XCTAssertEqual(center.writes.count, writes)

        center.removePendingNotificationRequests(withIdentifiers: [reviewID])
        let after = center.writes.count
        await service.applyReviewRule(entitled: nil, modelContainer: container)
        XCTAssertNil(center.pending[reviewID])
        XCTAssertEqual(center.writes.count, after)
    }

    /// A cold launch: until the first refresh finishes, no outcome exists — the hook is never
    /// called and the count is 0 — so the cold `isPro == false` can never remove the request
    /// (data safety 4). A StoreService of the test's own, never the host's.
    func testNothingReachesTheHookBeforeTheFirstRefresh() {
        let store = StoreService(listensForTransactions: false)
        var outcomes: [EntitlementRefreshOutcome] = []
        store.onEntitlementsRefreshed = { outcomes.append($0) }
        XCTAssertEqual(store.entitlementsLoaded, 0)
        XCTAssertEqual(outcomes, [])
        store.stopListeningForTransactions()
    }

    /// Data safety 4 with a store that answers late (Gemini N8): the request is pending from the
    /// last run, the launch plans the habits (and plans again, as a foreground does) before the
    /// first entitlements refresh, and the refresh then says "could not tell" before it says Pro.
    /// The request is never removed or added again, and the habits plan with 57 around it the
    /// whole time: a launch never reads "no answer yet" as "not Pro".
    func testAColdLaunchWhoseStoreAnswersLateKeepsIt() async throws {
        let habits = try insertExactly58()
        setSwitch(true)
        seedReview()
        let review = reviewID
        let writes = {
            self.center.writes.filter {
                switch $0 {
                case .add(let id): id == review
                case .remove(let ids): ids.contains(review)
                }
            }
        }
        let reviewWrites = writes()
        let fallback = Set(habits.map { ReminderPlan.legacyIdentifier(for: $0.id) })

        service.scheduleAllHabitReminders(modelContainer: container)
        service.scheduleAllHabitReminders(modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID], "before any answer")
        XCTAssertEqual(habitIDs(), fallback, "the launch plans with 57 while it exists")

        await service.applyReviewRule(entitled: nil, modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID], "unverified")
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID], "entitled")
        XCTAssertEqual(writes(), reviewWrites, "never removed, never added again")
        XCTAssertEqual(habitIDs(), fallback)
        XCTAssertLessThanOrEqual(center.pending.count, 64)
    }

    /// The outcome of one pass: any verified entitlement is Pro; none verified but one failed is
    /// "could not tell"; none at all is "not Pro" (review R4).
    func testTheRefreshOutcomeFromVerifiedAndUnverifiedEntitlements() {
        XCTAssertEqual(EntitlementRefreshOutcome.of(verified: 0, unverified: 0), .none)
        XCTAssertEqual(EntitlementRefreshOutcome.of(verified: 1, unverified: 0), .entitled)
        XCTAssertEqual(EntitlementRefreshOutcome.of(verified: 1, unverified: 2), .entitled)
        XCTAssertEqual(EntitlementRefreshOutcome.of(verified: 0, unverified: 1), .unverified)
    }

    /// Denied at the prompt (or earlier): the switch stays off, no request, and the prompt was
    /// shown only because the user turned it on.
    func testDeniedLeavesItOff() async {
        center.status = .notDetermined
        center.userAllows = false

        let permission = await service.turnOnReviewNotification(modelContainer: container)

        XCTAssertEqual(permission, .denied)
        XCTAssertFalse(service.isReviewNotificationOn)
        XCTAssertNil(center.pending[reviewID])
        XCTAssertEqual(center.events.first, .request)

        center.status = .denied
        let again = await service.turnOnReviewNotification(modelContainer: container)
        XCTAssertEqual(again, .denied)
        XCTAssertFalse(service.isReviewNotificationOn)
    }

    /// Off: stored off and removed, whatever Pro says.
    func testTurningItOffRemovesIt() async {
        await service.turnOnReviewNotification(modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID])

        await service.turnOffReviewNotification(modelContainer: container)

        XCTAssertFalse(service.isReviewNotificationOn)
        XCTAssertNil(center.pending[reviewID])
    }

    /// The category is registered with the habits' (the call replaces the whole set), without
    /// buttons.
    func testTheReviewCategoryIsRegisteredWithoutButtons() throws {
        service.registerCategories()
        let review = try XCTUnwrap(center.category(NotificationRouter.reviewCategory))
        XCTAssertEqual(review.actions, [])
        XCTAssertNotNil(center.category(NotificationRouter.binaryCategory))
        XCTAssertNotNil(center.category(NotificationRouter.countCategory))
    }

    /// A language change re-titles the request while it exists, and never adds it when it does
    /// not. Japanese, whatever the machine's language. The language picker plans over the host
    /// app's own store, which is empty here, and no habit means no request (S2): the picker's
    /// call goes to a service of its own, and this one is told with the test's store.
    func testALanguageChangeRetitlesItOnlyWhenItExists() async throws {
        let manager = LanguageManager.shared
        let saved = manager.selectedLanguage
        let hadStored = UserDefaults.standard.object(forKey: "stride_app_language") != nil
        let picked = RecordingCenter()
        NotificationService.testOverride = NotificationService(center: picked, defaults: scratch.defaults)
        addTeardownBlock { @MainActor in
            manager.selectedLanguage = saved
            if !hadStored { UserDefaults.standard.removeObject(forKey: "stride_app_language") }
            NotificationService.testOverride = nil
        }
        if saved == .japanese { manager.selectedLanguage = .english }

        manager.selectedLanguage = .japanese
        XCTAssertNotNil(picked.category(NotificationRouter.reviewCategory), "the picker tells the service")
        service.languageDidChange(modelContainer: container)
        XCTAssertNil(center.pending[reviewID], "not pending: not added by a language change")

        manager.selectedLanguage = .english
        setSwitch(true)
        await service.applyReviewRule(entitled: true, modelContainer: container)
        XCTAssertEqual(center.pending[reviewID]?.content.title, "Your Weekly Review is ready")

        manager.selectedLanguage = .japanese
        service.languageDidChange(modelContainer: container)
        XCTAssertEqual(center.pending[reviewID]?.content.title, "週間レビューの準備ができました")
        let trigger = try XCTUnwrap(center.trigger(reviewID))
        XCTAssertEqual(trigger.dateComponents.weekday, 2, "still Mondays")
    }

    // MARK: - The budget (review R1, data safety 6)

    /// A base plan of exactly 58: unchanged while the switch is off; with the review request on,
    /// the existing over-budget fallback (each specific-days habit on one daily trigger, none
    /// dropped); off again, the weekday triggers come back.
    func testABasePlanOf58FallsBackOnlyWhileTheReviewExists() async throws {
        let habits = try insertExactly58()
        service.scheduleAllHabitReminders(modelContainer: container)
        XCTAssertEqual(habitIDs().count, 58)
        XCTAssertNil(center.pending[reviewID])

        await service.turnOnReviewNotification(modelContainer: container)
        XCTAssertNotNil(center.pending[reviewID])
        XCTAssertEqual(habitIDs(), Set(habits.map { ReminderPlan.legacyIdentifier(for: $0.id) }),
                       "57 while the review exists: every specific-days habit on its daily trigger")
        XCTAssertLessThanOrEqual(center.pending.count, 64)

        await service.turnOffReviewNotification(modelContainer: container)
        XCTAssertNil(center.pending[reviewID])
        XCTAssertEqual(habitIDs().count, 58, "58 again: the weekday triggers are back")
    }

    /// The switch on but Pro lapsed: the request is gone, so the habits plan with 58 even though
    /// the switch (the pass's first guess) says on.
    func testALapsedSwitchStillOnPlansWith58() async throws {
        _ = try insertExactly58()
        setSwitch(true)
        await service.applyReviewRule(entitled: false, modelContainer: container)
        service.scheduleAllHabitReminders(modelContainer: container)

        XCTAssertNil(center.pending[reviewID])
        XCTAssertEqual(habitIDs().count, 58)
    }

    // MARK: - The tap (reviews R2, R3, R9)

    /// Pro: the review opens on the week before the delivery day's week — Monday 2026-12-07 09:00
    /// in Los Angeles opens the week of Monday 2026-11-30.
    func testATapOpensTheWeekBeforeTheDeliveryForPro() async {
        let la = calendar("America/Los_Angeles")
        let delivered = la.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: delivered))

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { true },
                                                      isPro: { true }, calendar: la)

        XCTAssertEqual(outcome, .opened(week: key(2026, 11, 30)))
        XCTAssertEqual(shell.request, .weeklyReview(week: key(2026, 11, 30)))
        XCTAssertNil(inbox.entry, "taken once")
    }

    /// A banner tapped a week late opens the week it announced, not the week before the tap.
    func testALateTapOpensTheWeekItAnnounced() async {
        let la = calendar("America/Los_Angeles")
        let delivered = la.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))!
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: delivered))

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { true },
                                                      isPro: { true }, calendar: la)

        XCTAssertEqual(outcome, .opened(week: key(2026, 11, 23)))
    }

    /// A cold launch from the tap: the entitlements are not read yet, so the tap waits for the
    /// first refresh, then reads Pro.
    func testATapWaitsForTheFirstRefresh() async {
        final class Store { var loaded = false; var pro = false }
        let store = Store()
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: Date()))
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            store.pro = true
            store.loaded = true
        }
        let began = ContinuousClock.now

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { store.loaded },
                                                      isPro: { store.pro }, poll: .milliseconds(10))

        guard case .opened = outcome else { return XCTFail("\(outcome)") }
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, .milliseconds(290))
    }

    /// A refresh that never comes within the wait: `isPro` is still the cold false, so nothing.
    func testATapWhoseRefreshNeverComesOpensNothing() async {
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: Date()))

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { false },
                                                      isPro: { false }, wait: .milliseconds(200),
                                                      poll: .milliseconds(10))

        XCTAssertEqual(outcome, .notPro)
        XCTAssertNil(shell.request)
        XCTAssertNil(inbox.entry)
    }

    /// Free or lapsed: nothing opens — not the review, and never the paywall (rule 4).
    func testATapOpensNothingForAFreeUser() async {
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: Date()))

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { true },
                                                      isPro: { false })

        XCTAssertEqual(outcome, .notPro)
        XCTAssertNil(shell.request, "no review, no paywall")
        XCTAssertNil(inbox.entry, "dropped, not kept for later")
    }

    /// Ten seconds after the tap nothing opens: the entry has expired.
    func testATapOlderThanTenSecondsOpensNothing() async {
        final class Clock { var now = Date() }
        let clock = Clock()
        let inbox = ShellInbox(clock: { clock.now })
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: Date()))
        clock.now = clock.now.addingTimeInterval(10)

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { true },
                                                      isPro: { true })

        XCTAssertEqual(outcome, .nothing)
        XCTAssertNil(shell.request)
        XCTAssertNil(inbox.entry)
    }

    /// The entry expires while the tap waits for the refresh: the wait ends with it, nothing opens.
    func testATapThatExpiresWhileWaitingOpensNothing() async {
        final class Clock { var now = Date() }
        let clock = Clock()
        let inbox = ShellInbox(clock: { clock.now })
        let shell = ShellState(launchArguments: [])
        inbox.post(.weeklyReview(delivered: Date()))

        let outcome = await ReviewTapDelivery.deliver(
            from: inbox, to: shell,
            entitlementsLoaded: { clock.now = clock.now.addingTimeInterval(4); return false },
            isPro: { true }, poll: .milliseconds(10))

        XCTAssertEqual(outcome, .nothing)
        XCTAssertNil(shell.request)
    }

    /// A sheet is up: `issue` refuses, and the entry is dropped rather than queued (risk 5).
    func testATapWithASheetUpIsDropped() async {
        let inbox = ShellInbox()
        let shell = ShellState(launchArguments: [])
        shell.sheetAppeared(.newHabit)
        inbox.post(.weeklyReview(delivered: Date()))

        let outcome = await ReviewTapDelivery.deliver(from: inbox, to: shell, entitlementsLoaded: { true },
                                                      isPro: { true })

        XCTAssertEqual(outcome, .refused)
        XCTAssertNil(shell.request)
        XCTAssertNil(inbox.entry)
    }

    // MARK: - The handler

    /// The review's tap writes nothing: it goes to the inbox, stamped now.
    func testTheReviewsTapIsHandedToTheInbox() async {
        let inbox = ShellInbox()
        let handler = NotificationActionHandler(environment: .init(
            container: { nil },
            effects: CheckInEffects(reloadWidgets: {}, updateBadge: { _ in }, cancelSnooze: { _ in },
                                    withdrawDelivered: { _ in }, submitRefresh: {}),
            sync: { _ in },
            scheduleSnooze: { _, _ in },
            now: { Date() },
            calendar: { .current },
            inbox: { inbox }))
        let delivered = Date().addingTimeInterval(-60)
        let route = NotificationRouter.route(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                             categoryIdentifier: NotificationRouter.reviewCategory,
                                             userInfo: [:], delivered: delivered)

        let outcome = await handler.perform(route: route, delivered: delivered, responded: Date())

        XCTAssertEqual(outcome, .reviewQueued)
        XCTAssertEqual(inbox.entry?.route, .weeklyReview(delivered: delivered))
    }

    /// Frontmost: the review shows as a banner and in the list; every other notification stays
    /// unshown, as with no `willPresent` at all.
    func testWillPresentShowsOnlyTheReview() {
        XCTAssertEqual(NotificationActionHandler.presentationOptions(forCategory: NotificationRouter.reviewCategory),
                       [.banner, .list])
        for category in [NotificationRouter.binaryCategory, NotificationRouter.countCategory, "", "stride.future"] {
            XCTAssertEqual(NotificationActionHandler.presentationOptions(forCategory: category), [], category)
        }
        let selector = NSSelectorFromString("userNotificationCenter:willPresentNotification:withCompletionHandler:")
        XCTAssertTrue(NotificationActionHandler.shared.responds(to: selector), "the delegate answers it")
    }
}

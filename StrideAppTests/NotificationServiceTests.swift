import XCTest
import SwiftData
import UserNotifications
@testable import Stride

/// Records what NotificationService asks the system to schedule, with the real center's
/// replace-by-identifier semantics, instead of filling the host app's pending store — and plays
/// the user's answer to the permission prompt instead of raising a real one.
/// Only ever touched from one test at a time (the service is @MainActor and awaits each call,
/// and this center calls its completion handlers synchronously), hence the unchecked Sendable —
/// except the badge, which the service sets from a Task off the main actor, so it has a lock.
final class RecordingCenter: NotificationScheduling, @unchecked Sendable {
    enum Event: Equatable { case request, add(String) }

    private(set) var pending: [String: UNNotificationRequest] = [:]
    private(set) var removed: [String] = []
    /// Requests and adds in the order they happened — the fresh-install bug was an add while
    /// the status was still `.notDetermined`, with no request before it.
    private(set) var events: [Event] = []

    /// Every add and removal of pending requests, in order (v2 review, finding 2: a replace adds
    /// before it removes).
    enum Write: Equatable { case add(String), remove([String]) }
    private(set) var writes: [Write] = []

    /// Banners in Notification Center, by identifier (a delivery replaces one with the same id,
    /// as the real center's does).
    private(set) var delivered: [String: DeliveredNotification] = [:]
    private(set) var removedDelivered: [String] = []
    /// The last set registered, and how many times.
    private(set) var categories: Set<UNNotificationCategory> = []
    private(set) var categoryRegistrations = 0

    private let badgeLock = NSLock()
    private var _badgeCounts: [Int] = []
    var badgeCounts: [Int] { badgeLock.withLock { _badgeCounts } }

    /// The status before any prompt; a request moves `.notDetermined` to the user's answer,
    /// as the real center does.
    var status: UNAuthorizationStatus = .authorized
    /// What the user taps if the prompt is shown.
    var userAllows = true

    /// While true, an add is recorded at once but its completion handler waits for
    /// `completeHeldAdds()`, as the real center answers later, from its own queue.
    var holdsAddCompletions = false
    private var heldAddCompletions: [@Sendable (Error?) -> Void] = []
    var hasHeldAdds: Bool { !heldAddCompletions.isEmpty }

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?) {
        events.append(.add(request.identifier))
        writes.append(.add(request.identifier))
        pending[request.identifier] = request
        if holdsAddCompletions, let completionHandler {
            heldAddCompletions.append(completionHandler)
        } else {
            completionHandler?(nil)
        }
    }

    func completeHeldAdds() {
        let held = heldAddCompletions
        heldAddCompletions = []
        for completion in held { completion(nil) }
    }

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        events.append(.request)
        // Like the real center: only a status nobody has decided yet shows a prompt; otherwise
        // the answer is whatever was decided before.
        if status == .notDetermined { status = userAllows ? .authorized : .denied }
        return status == .authorized
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        removed.append(contentsOf: identifiers)
        writes.append(.remove(identifiers))
        for id in identifiers { pending.removeValue(forKey: id) }
    }

    /// While true, the pending list is answered later, from another queue, as the real center
    /// answers — so a caller that returns before the answer, and before what it does with it, is
    /// caught (`rescheduleAllHabitRemindersAndWait`).
    var answersPendingLater = false

    func getPendingNotificationRequests(completionHandler: @escaping @Sendable ([UNNotificationRequest]) -> Void) {
        let requests = Array(pending.values)
        guard answersPendingLater else { return completionHandler(requests) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { completionHandler(requests) }
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        self.categories = categories
        categoryRegistrations += 1
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        removedDelivered.append(contentsOf: identifiers)
        for id in identifiers { delivered.removeValue(forKey: id) }
    }

    func getDeliveredNotifications(completionHandler: @escaping @Sendable ([DeliveredNotification]) -> Void) {
        completionHandler(Array(delivered.values))
    }

    func setBadgeCount(_ newBadgeCount: Int) async throws {
        badgeLock.withLock { _badgeCounts.append(newBadgeCount) }
    }

    /// Something already in the store from an earlier launch.
    func seed(_ identifier: String) {
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9, minute: 0), repeats: true)
        pending[identifier] = UNNotificationRequest(identifier: identifier, content: UNNotificationContent(), trigger: trigger)
    }

    /// A habit's request from an earlier launch with the content the 1.4.0 service gives one: the
    /// category and the habit id. A snooze id gets the snooze's one-shot trigger.
    func seed(_ identifier: String, habitID: UUID, category: String) {
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = category
        content.userInfo = ["habitId": habitID.uuidString]
        let trigger: UNNotificationTrigger = identifier.hasPrefix("stride.habit.snooze.")
            ? UNTimeIntervalNotificationTrigger(timeInterval: 3_600, repeats: false)
            : UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9, minute: 0), repeats: true)
        pending[identifier] = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    /// A banner in Notification Center.
    func deliver(_ identifier: String, at date: Date = Date(), category: String = "", habitID: UUID? = nil) {
        delivered[identifier] = DeliveredNotification(identifier: identifier, date: date,
                                                      categoryIdentifier: category, habitID: habitID)
    }

    func trigger(_ identifier: String) -> UNCalendarNotificationTrigger? {
        pending[identifier]?.trigger as? UNCalendarNotificationTrigger
    }

    func category(_ identifier: String) -> UNNotificationCategory? {
        categories.first { $0.identifier == identifier }
    }

    /// The badge is set from a Task (fire and forget, as on the device): wait for the next one.
    func waitForBadge(after count: Int, timeout: Duration = .seconds(2)) async -> Int? {
        let deadline = ContinuousClock.now + timeout
        while badgeCounts.count <= count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return badgeCounts.count > count ? badgeCounts.last : nil
    }

    /// Some writes come from a Task (the Daily Reminder's restore, finding 1): wait until `done`
    /// holds, or the timeout. Polled on the main actor, where that Task writes.
    @MainActor
    func wait(timeout: Duration = .seconds(2), until done: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !done(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return done()
    }
}

@MainActor
final class NotificationServiceTests: XCTestCase {

    private var center: RecordingCenter!
    private var scratch: ScratchDefaults!
    private var service: NotificationService!
    private var container: ModelContainer!
    /// Kept for the test's length: a habit's `modelContext` — through which a single schedule
    /// finds the rest of its store for the budget — is only as alive as its context.
    private var context: ModelContext!

    override func setUp() {
        super.setUp()
        center = RecordingCenter()
        scratch = ScratchDefaults("notifications")
        service = NotificationService(center: center, defaults: scratch.defaults)
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = ModelContext(container)
    }

    override func tearDown() {
        NotificationService.testOverride = nil
        scratch.remove()
        service = nil
        center = nil
        context = nil
        container = nil
        super.tearDown()
    }

    private func habit(_ name: String, reminder: Bool = true, hour: Int = 7, minute: Int = 30,
                       archived: Bool = false, kind: HabitKind = .binary,
                       days: Set<Int>? = nil) -> Habit {
        let habit = Habit(name: name)
        habit.reminderEnabled = reminder
        habit.reminderHour = hour
        habit.reminderMinute = minute
        habit.isArchived = archived
        habit.habitKind = kind
        if kind == .count { habit.targetValue = 8 }
        if let days {
            habit.schedule = .specificDays
            habit.activeDaysMask = days.reduce(0) { $0 | (1 << $1) }   // bit 0 = Sunday, as AddHabitView
        }
        return habit
    }

    /// Monday, Wednesday, Friday — bits 1, 3, 5 — whose reminders are weekdays 2, 4, 6.
    private let monWedFri: Set<Int> = [1, 3, 5]

    private func reminderID(_ habit: Habit) -> String { "stride.habit.reminder." + habit.id.uuidString }
    private func weekdayID(_ habit: Habit, _ weekday: Int) -> String { reminderID(habit) + ".\(weekday)" }
    private func snoozeID(_ habit: Habit) -> String { "stride.habit.snooze." + habit.id.uuidString }
    /// The overlay's one-shot on weekday `w` next week (1.5.0, D4).
    private func oneShotID(_ habit: Habit, _ weekday: Int) -> String { reminderID(habit) + ".n\(weekday)" }
    /// Every id a habit can have: the legacy daily one, seven weekday ones, seven one-shots, the
    /// snooze.
    private func allIDs(_ habit: Habit) -> Set<String> {
        Set([reminderID(habit)] + (1...7).map { weekdayID(habit, $0) } + (1...7).map { oneShotID(habit, $0) }
            + [snoozeID(habit)])
    }

    /// Noon today on this machine's clock and calendar: every reminder at 20:00 is still ahead,
    /// every one at 07:30 has fired.
    private var noon: Date { Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())! }

    private func weekday(_ date: Date) -> Int { Calendar.current.component(.weekday, from: date) }

    /// The overlay's one-shot components for `date`'s weekday: the same weekday next week.
    private func nextWeek(_ date: Date, hour: Int, minute: Int) -> DateComponents {
        let next = Calendar.current.date(byAdding: .day, value: 7, to: date)!
        let c = Calendar.current.dateComponents([.year, .month, .day], from: next)
        return DateComponents(year: c.year, month: c.month, day: c.day, hour: hour, minute: minute)
    }

    /// A daily-shaped habit's overlay with `date`'s weekday quiet.
    private func overlayIDs(_ habit: Habit, quietOn date: Date) -> Set<String> {
        let w = weekday(date)
        return Set((1...7).filter { $0 != w }.map { weekdayID(habit, $0) } + [oneShotID(habit, w)])
    }

    private func eveningOverlayIDs(quietOn date: Date) -> Set<String> {
        let w = weekday(date)
        return Set((1...7).filter { $0 != w }.map { "stride.daily.evening.\($0)" } + ["stride.daily.evening.n\(w)"])
    }

    private func insert(_ habits: Habit...) throws {
        for habit in habits { context.insert(habit) }
        try context.save()
    }

    // MARK: - Per-habit reminders

    /// A daily habit: one repeating daily trigger at its hour and minute, under the 1.3.x id (so
    /// an installed 1.3.x request is simply replaced). A trigger with any other component (a
    /// weekday, a day) would fire once a week or month. 1.4.0: the banner carries the category
    /// of the habit's kind, the habit id the action handler acts on, and the habit as its thread.
    func testHabitReminderIsADailyRepeatingTriggerAtItsTime() throws {
        let read = habit("Read", hour: 7, minute: 30)

        service.scheduleHabitReminder(for: read)

        let trigger = try XCTUnwrap(center.trigger(reminderID(read)))
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents, DateComponents(hour: 7, minute: 30))
        let content = try XCTUnwrap(center.pending[reminderID(read)]?.content)
        XCTAssertEqual(content.title, "⭐ Read")
        XCTAssertEqual(content.categoryIdentifier, "stride.habit.binary")
        XCTAssertEqual(content.userInfo["habitId"] as? String, read.id.uuidString)
        XCTAssertEqual(content.threadIdentifier, read.id.uuidString)
        XCTAssertEqual(center.pending.count, 1)
    }

    /// Acceptance (3): a Mon/Wed/Fri habit has exactly three pending triggers, one per day, each
    /// weekly at its time — not 1.3.x's daily one, which nagged on the rest days. A count habit's
    /// carry its own category (Add 1).
    func testMonWedFriHabitGetsExactlyThreeWeekdayTriggers() throws {
        let water = habit("Water", hour: 18, minute: 15, kind: .count, days: monWedFri)

        service.scheduleHabitReminder(for: water)

        XCTAssertEqual(Set(center.pending.keys), [weekdayID(water, 2), weekdayID(water, 4), weekdayID(water, 6)])
        for weekday in [2, 4, 6] {
            let request = try XCTUnwrap(center.pending[weekdayID(water, weekday)])
            let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
            XCTAssertTrue(trigger.repeats)
            XCTAssertEqual(trigger.dateComponents, DateComponents(hour: 18, minute: 15, weekday: weekday))
            XCTAssertEqual(request.content.categoryIdentifier, "stride.habit.count")
            XCTAssertEqual(request.content.userInfo["habitId"] as? String, water.id.uuidString)
            XCTAssertEqual(request.content.threadIdentifier, water.id.uuidString)
        }
    }

    /// Daily → specific days → daily: each schedule removes the other shape first, so the old
    /// daily trigger cannot keep firing on rest days, nor the weekday ones after the switch back.
    func testSwitchingBetweenDailyAndSpecificDaysRemovesTheOtherShape() {
        let gym = habit("Gym")
        service.scheduleHabitReminder(for: gym)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(gym)])

        gym.schedule = .specificDays
        gym.activeDaysMask = monWedFri.reduce(0) { $0 | (1 << $1) }
        service.scheduleHabitReminder(for: gym)
        XCTAssertEqual(Set(center.pending.keys), [weekdayID(gym, 2), weekdayID(gym, 4), weekdayID(gym, 6)])

        gym.schedule = .daily
        service.scheduleHabitReminder(for: gym)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(gym)])
    }

    /// A reschedule is not the user ending a snooze: launch, a foreground sync, an edit and a
    /// language change all schedule, and the snooze must outlive them.
    func testSchedulingKeepsThePendingSnooze() {
        let read = habit("Read")
        center.seed(snoozeID(read))

        service.scheduleHabitReminder(for: read)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(read), snoozeID(read)])
    }

    /// Switching a reminder off, or archiving the habit, has to take the old request out — not
    /// just skip adding a new one. The request repeats in the system store until removed.
    func testDisabledOrArchivedHabitLosesItsExistingReminder() {
        let off = habit("Off", reminder: false)
        let archived = habit("Archived", archived: true)
        center.seed(reminderID(off))
        center.seed(weekdayID(archived, 3))
        center.seed(snoozeID(archived))

        service.scheduleHabitReminder(for: off)
        service.scheduleHabitReminder(for: archived)

        XCTAssertTrue(center.pending.isEmpty)
    }

    /// Reminder off, archive, delete: all eight reminder ids and the snooze, pending AND
    /// delivered — a banner left in Notification Center kept offering Mark Done for a habit that
    /// is gone. Another habit's are untouched.
    func testRemoveHabitReminderRemovesEveryVariantPendingAndDelivered() {
        let deleted = habit("Deleted")
        let kept = habit("Kept")
        for id in allIDs(deleted).union(allIDs(kept)) {
            center.seed(id)
            center.deliver(id)
        }

        service.removeHabitReminder(for: deleted.id)

        XCTAssertEqual(Set(center.pending.keys), allIDs(kept))
        XCTAssertEqual(Set(center.delivered.keys), allIDs(kept))
        XCTAssertEqual(Set(center.removed), allIDs(deleted))
        XCTAssertEqual(Set(center.removedDelivered), allIDs(deleted))
        XCTAssertEqual(allIDs(deleted).count, 16)
    }

    /// The launch-time prune: a habit deleted or archived on another device arrives through
    /// sync, which cannot reach this service, so its reminder would fire every day forever for
    /// a habit with no row left to switch it off. Other reminders — the daily evening one — are
    /// not this prune's to touch.
    func testRescheduleAllPrunesOrphansAndKeepsEverythingElse() throws {
        let active = habit("Active", hour: 6, minute: 45)
        let archivedElsewhere = habit("Archived", archived: true)
        let noReminder = habit("Quiet", reminder: false)
        try insert(active, archivedElsewhere, noReminder)

        let deletedElsewhere = "stride.habit.reminder." + UUID().uuidString
        center.seed(deletedElsewhere)
        center.seed(reminderID(archivedElsewhere))
        center.seed("stride.daily.evening")
        // On: a pass removes the evening's ids only while the Daily Reminder is off (finding 4).
        scratch.defaults.set(true, forKey: "reminderEnabled")

        service.rescheduleAllHabitReminders(modelContainer: container)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(active), "stride.daily.evening"])
        XCTAssertEqual(center.trigger(reminderID(active))?.dateComponents, DateComponents(hour: 6, minute: 45))
    }

    /// The background refresh's reschedule (BackgroundSync) returns only once the prune has run:
    /// its process may be suspended as soon as the task is completed, and the real center answers
    /// the pending list later, from its own queue. Returning before that left the prune — and an
    /// orphan's daily reminder — waiting for the next launch.
    func testRescheduleAndWaitReturnsOnlyOnceThePruneHasRun() async throws {
        let read = habit("Read")
        try insert(read)
        let deletedElsewhere = "stride.habit.reminder." + UUID().uuidString
        center.seed(deletedElsewhere)
        center.answersPendingLater = true

        await service.rescheduleAllHabitRemindersAndWait(modelContainer: container)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(read)], "the orphan is already gone")
        XCTAssertTrue(center.removed.contains(deletedElsewhere))
    }

    /// The first 1.4.0 launch over a 1.3.x store: a Mon/Wed/Fri habit's old daily request becomes
    /// its three weekday ones; a daily habit keeps its bare id; a snooze of a reminder-on habit
    /// survives (the 1.3.x prune kept only `prefix + uuid` and would have taken every weekday id and
    /// every snooze); snoozes of a habit whose reminder is off, and of no habit, go.
    func testUpgradeShapedPruneKeepsWeekdaysTheDailyIdAndLiveSnoozes() throws {
        let gym = habit("Gym", days: monWedFri)
        let read = habit("Read")
        let quiet = habit("Quiet", reminder: false)
        try insert(gym, read, quiet)
        center.seed(reminderID(gym))                                  // 1.3.x: daily, rest days too
        center.seed(reminderID(read))
        center.seed(snoozeID(gym))
        center.seed(snoozeID(quiet))
        center.seed("stride.habit.snooze." + UUID().uuidString)
        center.seed("stride.daily.evening")
        // On: a pass removes the evening's ids only while the Daily Reminder is off (finding 4).
        scratch.defaults.set(true, forKey: "reminderEnabled")

        service.rescheduleAllHabitReminders(modelContainer: container)

        XCTAssertEqual(Set(center.pending.keys), [
            weekdayID(gym, 2), weekdayID(gym, 4), weekdayID(gym, 6),
            reminderID(read), snoozeID(gym), "stride.daily.evening",
        ])
    }

    /// The request budget: nine six-day habits are 54 weekday triggers, within 58; the tenth
    /// takes it to 60, and then EVERY specificDays habit falls back to its one daily trigger —
    /// the nine already scheduled too, or they would still crowd iOS's 64 and some reminder would
    /// silently never fire.
    func testTheHabitThatBreaksTheBudgetMovesEverySpecificDaysHabitToDaily() throws {
        let weekdays: Set<Int> = [1, 2, 3, 4, 5, 6]
        let nine = (1...9).map { habit("H\($0)", days: weekdays) }
        for habit in nine { try insert(habit) }
        service.scheduleAllHabitReminders(modelContainer: container)
        XCTAssertEqual(center.pending.count, 54)

        let tenth = habit("H10", days: weekdays)
        try insert(tenth)
        service.scheduleHabitReminder(for: tenth)

        XCTAssertEqual(Set(center.pending.keys), Set((nine + [tenth]).map(reminderID)))
    }

    // MARK: - Categories (RELEASE-1.4.0.md D4)

    /// Mark Done or Add 1 by kind, and Snooze 1 Hour, titled in the in-app language; none of them
    /// opens the app or asks for an unlock — the point is a check-in from the lock screen.
    func testCategoriesCarryTheActionsWithLocalizedTitlesAndNoForegroundOrUnlock() throws {
        service.registerCategories()

        XCTAssertEqual(center.categoryRegistrations, 1)
        // 1.5.1 (D4): and the Monday review's, with no buttons (ReviewNotificationTests).
        XCTAssertEqual(Set(center.categories.map(\.identifier)), ["stride.habit.binary", "stride.habit.count", "stride.review"])
        let binary = try XCTUnwrap(center.category("stride.habit.binary"))
        let count = try XCTUnwrap(center.category("stride.habit.count"))
        XCTAssertEqual(binary.actions.map(\.identifier), ["stride.habit.action.markDone", "stride.habit.action.snooze"])
        XCTAssertEqual(count.actions.map(\.identifier), ["stride.habit.action.addOne", "stride.habit.action.snooze"])
        XCTAssertEqual(binary.actions.map(\.title), [appLocalized("Mark Done"), appLocalized("Snooze 1 Hour")])
        XCTAssertEqual(count.actions.map(\.title), [appLocalized("Add 1"), appLocalized("Snooze 1 Hour")])
        for action in binary.actions + count.actions {
            XCTAssertFalse(action.options.contains(.foreground), action.identifier)
            XCTAssertFalse(action.options.contains(.authenticationRequired), action.identifier)
            XCTAssertFalse(action.options.contains(.destructive), action.identifier)
        }
    }

    /// A language picked in the app re-registers the titles, and re-schedules the reminders whose
    /// text the system holds, through `shared` — this test's service. Japanese, whatever the
    /// machine's language: the titles are the catalog's, not English.
    func testALanguageChangeRegistersTheTitlesAgainInThatLanguage() throws {
        let manager = LanguageManager.shared
        let saved = manager.selectedLanguage
        let hadStored = UserDefaults.standard.object(forKey: "stride_app_language") != nil
        NotificationService.testOverride = service
        addTeardownBlock { @MainActor in
            manager.selectedLanguage = saved
            if !hadStored { UserDefaults.standard.removeObject(forKey: "stride_app_language") }
            NotificationService.testOverride = nil
        }
        if saved == .japanese { manager.selectedLanguage = .english }
        let before = center.categoryRegistrations

        manager.selectedLanguage = .japanese

        XCTAssertEqual(center.categoryRegistrations, before + 1)
        let binary = try XCTUnwrap(center.category("stride.habit.binary"))
        let count = try XCTUnwrap(center.category("stride.habit.count"))
        XCTAssertEqual(binary.actions.map(\.title), ["完了にする", "1時間後に再通知"])
        XCTAssertEqual(count.actions.map(\.title), ["1つ追加", "1時間後に再通知"])

        manager.selectedLanguage = .japanese   // no change, no registration
        XCTAssertEqual(center.categoryRegistrations, before + 1)
    }

    // MARK: - Snooze

    /// Snooze 1 Hour: one shot, an hour out, under the habit's snooze id, with the category, the
    /// habit and the day the reminder was for — what a Mark Done on it credits, even past midnight.
    func testSnoozeIsOneShotInAnHourCarryingTheCategoryHabitAndDay() async throws {
        let water = habit("Water", kind: .count)
        let day = HabitCalendar.utc.date(from: DateComponents(year: 2026, month: 10, day: 12))!

        await service.scheduleSnooze(for: water, day: day)

        let request = try XCTUnwrap(center.pending[snoozeID(water)])
        let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 3_600)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(request.content.categoryIdentifier, "stride.habit.count")
        XCTAssertEqual(request.content.userInfo["habitId"] as? String, water.id.uuidString)
        XCTAssertEqual(request.content.userInfo["day"] as? String, "2026-10-12")
        XCTAssertEqual(request.content.threadIdentifier, water.id.uuidString)
        XCTAssertEqual(center.pending.count, 1)
        // What the router reads back from it.
        XCTAssertEqual(NotificationRouter.route(actionIdentifier: "stride.habit.action.addOne",
                                                categoryIdentifier: request.content.categoryIdentifier,
                                                userInfo: request.content.userInfo),
                       .checkIn(habitID: water.id, day: day))

        service.cancelSnooze(for: water.id)
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// Only for a habit whose reminder is on: the launch prune would remove any other.
    func testNoSnoozeForAHabitWhoseReminderIsOff() async {
        await service.scheduleSnooze(for: habit("Quiet", reminder: false), day: HabitCalendar.dayKey(forInstant: Date()))
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// Snooze returns only once the center has called back for the add. The action handler awaits
    /// it before `didReceive` returns. After that, a background launch made for a lock-screen
    /// Snooze can be suspended, and the banner is already gone: an add still on its way would leave
    /// no reminder at all (W2 fix review).
    func testSnoozeReturnsOnlyOnceTheCenterHasTheRequest() async throws {
        final class Flag { var value = false }
        center.holdsAddCompletions = true
        let read = habit("Read")
        let service = self.service!
        let returned = Flag()

        let snooze = Task { @MainActor in
            await service.scheduleSnooze(for: read, day: HabitCalendar.dayKey(forInstant: Date()))
            returned.value = true
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while !center.hasHeldAdds, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(center.pending[snoozeID(read)], "the add was made")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(returned.value, "returned before the center answered")

        center.completeHeldAdds()
        await snooze.value
        XCTAssertTrue(returned.value)
    }

    // MARK: - A kind change

    /// The habit sheet saved a new kind. A delivered banner and a pending snooze keep the button of
    /// the kind they were scheduled for, and the reschedule that follows changes neither: the
    /// banners are withdrawn and the snooze is cancelled. Not re-added: a pending interval trigger
    /// cannot say when it fires (`habitKindDidChange`). The reminders, and another habit's snooze,
    /// stay.
    func testAKindChangeWithdrawsTheBannersAndCancelsTheSnooze() {
        let water = habit("Water", kind: .count)
        let other = habit("Other")
        center.seed(reminderID(water), habitID: water.id, category: "stride.habit.count")
        center.seed(snoozeID(water), habitID: water.id, category: "stride.habit.count")
        center.seed(snoozeID(other), habitID: other.id, category: "stride.habit.binary")
        center.deliver(reminderID(water), category: "stride.habit.count", habitID: water.id)
        center.deliver(snoozeID(water), category: "stride.habit.count", habitID: water.id)

        water.habitKind = .binary
        service.habitKindDidChange(water.id)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(water), snoozeID(other)])
        XCTAssertTrue(center.delivered.isEmpty)
    }

    /// A kind pulled from another device: the pass after the sync's save cancels a pending snooze
    /// whose button is the other kind's, as it withdraws such a banner, and the snooze of a habit
    /// that is gone. A snooze matching its habit stays. Since 1.5.0 the pass also runs the full
    /// plan (D4), so the reminder of the other kind's category is replaced with its kind now, and
    /// a reminder-on habit with nothing pending gets its request.
    func testRefreshCancelsASnoozeWhoseButtonIsAnotherKinds() throws {
        let water = habit("Water")                              // yes/no now; count when snoozed
        let read = habit("Read")
        let gone = UUID()
        try insert(water, read)
        center.seed(snoozeID(water), habitID: water.id, category: "stride.habit.count")
        center.seed(reminderID(water), habitID: water.id, category: "stride.habit.count")
        center.seed(snoozeID(read), habitID: read.id, category: "stride.habit.binary")
        center.seed("stride.habit.snooze." + gone.uuidString, habitID: gone, category: "stride.habit.binary")
        center.seed("stride.daily.evening")
        // On: a pass removes the evening's ids only while the Daily Reminder is off (finding 4).
        scratch.defaults.set(true, forKey: "reminderEnabled")

        service.refreshAfterDataChange(modelContainer: container)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(water), reminderID(read), snoozeID(read), "stride.daily.evening"])
        XCTAssertEqual(center.pending[reminderID(water)]?.content.categoryIdentifier, "stride.habit.binary")
    }

    // MARK: - Delivered banners and the pass after a data change

    /// Banners delivered before today go; today's stay; the evening reminder is not ours to
    /// withdraw (it has no buttons).
    func testPruneDeliveredBeforeTodayTakesOnlyOlderHabitBanners() {
        let read = habit("Read")
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        center.deliver(weekdayID(read, 2), at: yesterday, category: "stride.habit.binary", habitID: read.id)
        center.deliver(snoozeID(read), at: yesterday, category: "stride.habit.binary", habitID: read.id)
        center.deliver(reminderID(read), at: now, category: "stride.habit.binary", habitID: read.id)
        center.deliver("stride.daily.evening", at: yesterday)

        service.pruneDeliveredBeforeToday(now: now)

        XCTAssertEqual(Set(center.delivered.keys), [reminderID(read), "stride.daily.evening"])
    }

    /// The pass after a data change: the badge counts what is left today; a habit done today
    /// (here by the widget, which this process never saw) loses its snooze and its banners; a
    /// banner whose button is another kind's, or whose habit is gone, is withdrawn; the rest stay.
    /// 1.5.0 (D4): the pass re-plans every reminder, so each habit has its request — at noon the
    /// 07:30 reminders have fired, so the done habit keeps its base shape.
    func testRefreshAfterADataChangeSetsTheBadgeClearsWhatIsDoneAndReplans() async throws {
        let now = noon
        let done = habit("Done")
        let open = habit("Open")
        let water = habit("Water", kind: .count)
        done.records = [HabitRecord(date: now)]
        try insert(done, open, water)
        let gone = UUID()
        for habit in [done, open, water] { center.seed(snoozeID(habit)) }
        center.deliver(reminderID(done), category: "stride.habit.binary", habitID: done.id)
        center.deliver(reminderID(open), category: "stride.habit.binary", habitID: open.id)
        center.deliver(reminderID(water), category: "stride.habit.binary", habitID: water.id)   // became count
        center.deliver("stride.habit.reminder." + gone.uuidString, category: "stride.habit.count", habitID: gone)
        center.deliver("stride.daily.evening")

        service.refreshAfterDataChange(modelContainer: container, now: now)

        XCTAssertEqual(Set(center.pending.keys), [snoozeID(open), snoozeID(water),
                                                  reminderID(done), reminderID(open), reminderID(water)])
        XCTAssertEqual(Set(center.delivered.keys), [reminderID(open), "stride.daily.evening"])
        let badge = await center.waitForBadge(after: 0)
        XCTAssertEqual(badge, 2)
    }

    /// The action handler's badge: set before it returns, through the seam (not the host's).
    func testUpdateBadgeAndWaitSetsTheRemainingCount() async throws {
        let done = habit("Done")
        done.records = [HabitRecord(date: Date())]
        try insert(done, habit("Open"), habit("Archived", archived: true))

        await service.updateBadgeAndWait(modelContainer: container)

        XCTAssertEqual(center.badgeCounts, [1])
    }

    // MARK: - 1.5.0: quiet when done (RELEASE-1.5.0.md D2, D4)

    /// The badge is `DailyProgress.remaining` for today (D1, D2): a habit on its rest day and one
    /// not started yet are not counted; a count habit with a target of 0 is never done, so it is.
    func testTheBadgeCountsOnlyWhatIsDueToday() async throws {
        let now = noon
        let todayBit = weekday(now) - 1
        let resting = habit("Resting", days: Set((0..<7).filter { $0 != todayBit }))
        let tomorrow = habit("Tomorrow")
        tomorrow.createdAt = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let done = habit("Done")
        done.records = [HabitRecord(date: now)]
        let zero = habit("Zero", kind: .count)
        zero.targetValue = 0
        zero.records = [HabitRecord(date: now, value: 3)]
        try insert(resting, tomorrow, done, zero, habit("Open"))

        await service.updateBadgeAndWait(modelContainer: container, now: now)
        XCTAssertEqual(center.badgeCounts, [2], "Open and Zero")
    }

    /// D2's parity fixture, for the surfaces this workstream owns: on Thursday 2026-06-04 a daily
    /// habit, a Mon/Wed/Fri habit (resting), a 3×/week habit met on Wednesday, a count habit with a
    /// target of 0 and a habit created that day. The badge, the Dock's label and the widget's
    /// today entry all say 3 left; the badge on Friday and the widget's midnight entry both say 4
    /// (the Mon/Wed/Fri habit is due again; the met week still is met).
    func testTheBadgeTheDockAndBothWidgetEntriesAgree() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func at(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour))!
        }
        func key(_ day: Int) -> Date { HabitCalendar.utc.date(from: DateComponents(year: 2026, month: 6, day: day))! }
        let thursday = at(4, 12)
        let daily = habit("Daily")
        let mwf = habit("MWF", days: monWedFri)
        let run = habit("Run")
        run.schedule = .timesPerWeek
        run.timesPerWeek = 3
        run.records = [HabitRecord(date: key(1)), HabitRecord(date: key(2)), HabitRecord(date: key(3))]
        let zero = habit("Zero", kind: .count)
        zero.targetValue = 0
        zero.records = [HabitRecord(date: key(4), value: 2)]
        for habit in [daily, mwf, run, zero] { habit.createdAt = at(1, 9) }
        let new = habit("New")
        new.createdAt = at(4, 8)
        try insert(daily, mwf, run, zero, new)

        await service.updateBadgeAndWait(modelContainer: container, now: thursday, calendar: calendar)
        await service.updateBadgeAndWait(modelContainer: container, now: at(5, 12), calendar: calendar)
        XCTAssertEqual(center.badgeCounts, [3, 4])
        XCTAssertEqual(NotificationService.dockLabel(count: center.badgeCounts[0], badgesEnabled: true), "3")

        let fetched = try context.fetch(FetchDescriptor<Habit>(predicate: #Predicate<Habit> { !$0.isArchived }))
        let widget = WidgetTimelinePlan(now: thursday, calendar: calendar,
                                        rows: WidgetTimelinePlan.rowInputs(for: fetched, in: context, now: thursday,
                                                                           calendar: calendar))
        XCTAssertEqual(widget.entries.map(\.dayKey), [key(4), key(5)])
        XCTAssertEqual(widget.entries.map(\.day.remaining), [3, 4])
    }

    /// The Dock's label (X4, carried from 1.4.2): nil with Badges off or nothing left, else the
    /// count. Pure, so the hosted suite pins the rule the Mac applies.
    func testTheDockLabelIsTheCountOnlyWithBadgesOnAndSomethingLeft() {
        XCTAssertNil(NotificationService.dockLabel(count: 0, badgesEnabled: true))
        XCTAssertNil(NotificationService.dockLabel(count: -1, badgesEnabled: true))
        XCTAssertNil(NotificationService.dockLabel(count: 3, badgesEnabled: false))
        XCTAssertNil(NotificationService.dockLabel(count: 0, badgesEnabled: false))
        XCTAssertEqual(NotificationService.dockLabel(count: 3, badgesEnabled: true), "3")
    }

    /// A check-in before the reminder's time re-plans (D4): that habit's bare request becomes the
    /// overlay — six weekly requests and a one-shot next week, same banner — and no other habit is
    /// touched (A2: only changed habits are replaced). An undo brings the bare request back at
    /// once, and the next day's pass would too.
    func testACheckInQuietsTheHabitAndAnUndoBringsItBack() throws {
        let now = noon
        let read = habit("Read", hour: 20, minute: 0)
        let other = habit("Other", hour: 20, minute: 0)
        try insert(read, other)
        service.scheduleAllHabitReminders(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(read), reminderID(other)])

        let record = HabitRecord(date: now)
        read.records.append(record)
        try context.save()
        let removedBefore = center.removed.count
        service.refreshAfterDataChange(modelContainer: container, now: now)

        XCTAssertEqual(Set(center.pending.keys), overlayIDs(read, quietOn: now).union([reminderID(other)]))
        let shot = try XCTUnwrap(center.trigger(oneShotID(read, weekday(now))))
        XCTAssertFalse(shot.repeats)
        XCTAssertEqual(shot.dateComponents, nextWeek(now, hour: 20, minute: 0))
        let weekly = try XCTUnwrap(center.trigger(weekdayID(read, weekday(now) % 7 + 1)))
        XCTAssertTrue(weekly.repeats)
        XCTAssertEqual(weekly.dateComponents, DateComponents(hour: 20, minute: 0, weekday: weekday(now) % 7 + 1))
        let content = try XCTUnwrap(center.pending[oneShotID(read, weekday(now))]?.content)
        XCTAssertEqual(content.categoryIdentifier, "stride.habit.binary")
        XCTAssertEqual(content.userInfo["habitId"] as? String, read.id.uuidString)
        XCTAssertTrue(Set(center.removed[removedBefore...]).isDisjoint(with: allIDs(other)),
                      "only the habit that changed is replaced")

        // A second pass changes nothing: nothing is removed or re-added.
        let quiet = center.removed.count
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(center.removed.count, quiet + 1, "only the done habit's snooze cancel")

        // Undo.
        context.delete(record)
        try context.save()
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(read), reminderID(other)])

        // Checked again, then the next day: the overlay is gone and the bare request is back.
        read.records.append(HabitRecord(date: now))
        try context.save()
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), overlayIDs(read, quietOn: now).union([reminderID(other)]))
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        service.refreshAfterDataChange(modelContainer: container, now: tomorrow)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(read), reminderID(other)])
    }

    /// Done after the reminder's time: today's request already fired; the plan is the base, the
    /// same ids as 1.4.2 (upgrade.sh --reminders on a non-quiet day).
    func testACheckInAfterTheReminderTimeKeepsTheBase() throws {
        let now = noon
        let early = habit("Early", hour: 7, minute: 30)
        early.records = [HabitRecord(date: now)]
        try insert(early)
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(early)])
    }

    /// A rest day (nothing due, but there are habits) quiets the Daily Reminder like a perfect day
    /// (the pre-freeze review, 2026-12-01): it used to ask "Check in on your habits before bed" on
    /// a day every screen calls "Rest day". With no habits at all it stays as it was.
    func testARestDayQuietsTheDailyReminderButAnEmptyStoreDoesNot() throws {
        let now = noon
        service.isReminderEnabled = true
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.evening"], "no habits: the bare request")

        // A specific-days habit on every weekday but today's: today it rests.
        let offToday = habit("Gym", reminder: false, days: Set(0...6).subtracting([weekday(now) - 1]))
        try insert(offToday)
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), eveningOverlayIDs(quietOn: now))
        let shot = try XCTUnwrap(center.trigger("stride.daily.evening.n\(weekday(now))"))
        XCTAssertEqual(shot.dateComponents, nextWeek(now, hour: 20, minute: 0))
    }

    /// A perfect day before the Daily Reminder's time (D4): its bare request becomes the evening
    /// overlay. Breaking the perfect day (an undo) brings the bare request back; so does the next
    /// day. The morning reminder is untouched.
    func testAPerfectDayQuietsTheDailyReminder() throws {
        let now = noon
        service.isReminderEnabled = true
        service.isMorningMotivationEnabled = true
        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.evening", "stride.daily.morning"])

        let read = habit("Read", reminder: false)
        let run = habit("Run", reminder: false)
        let record = HabitRecord(date: now)
        read.records = [HabitRecord(date: now)]
        run.records = [record]
        try insert(read, run)

        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), eveningOverlayIDs(quietOn: now).union(["stride.daily.morning"]))
        let shot = try XCTUnwrap(center.trigger("stride.daily.evening.n\(weekday(now))"))
        XCTAssertEqual(shot.dateComponents, nextWeek(now, hour: 20, minute: 0))
        XCTAssertFalse(shot.repeats)
        XCTAssertEqual(center.pending["stride.daily.evening.n\(weekday(now))"]?.content.title,
                       appLocalized("Stride Reminder 🏃"))

        context.delete(record)
        try context.save()
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.evening", "stride.daily.morning"])

        // Perfect again; switching the Daily Reminder off removes every evening id.
        run.records.append(HabitRecord(date: now))
        try context.save()
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys), eveningOverlayIDs(quietOn: now).union(["stride.daily.morning"]))
        service.refreshAfterDataChange(modelContainer: container,
                                       now: Calendar.current.date(byAdding: .day, value: 1, to: now)!)
        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.evening", "stride.daily.morning"], "the next day")
        service.refreshAfterDataChange(modelContainer: container, now: now)
        service.isReminderEnabled = false
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// The Daily Reminder on with nothing of it pending (v2 review, finding 1: a restore to a new
    /// phone whose permission came later, a widget write cut off after its removal): a pass adds it
    /// back while notifications are authorized, and only then — under an undecided or denied
    /// status the launch's rule holds, and nothing is added.
    func testAPassRestoresAMissingDailyReminderOnlyWhenAuthorized() async throws {
        scratch.defaults.set(true, forKey: "reminderEnabled")
        try insert(habit("Open", reminder: false))

        for status in [UNAuthorizationStatus.notDetermined, .denied] {
            center.status = status
            service.refreshAfterDataChange(modelContainer: container, now: noon)
            let added = await center.wait(timeout: .milliseconds(300)) { !self.center.pending.isEmpty }
            XCTAssertFalse(added, "\(status.rawValue)")
        }

        center.status = .authorized
        service.refreshAfterDataChange(modelContainer: container, now: noon)
        let restored = await center.wait { self.center.pending["stride.daily.evening"] != nil }
        XCTAssertTrue(restored)
        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.evening"])
        XCTAssertEqual(center.trigger("stride.daily.evening")?.dateComponents, DateComponents(hour: 20, minute: 0))
        XCTAssertEqual(center.pending["stride.daily.evening"]?.content.title, appLocalized("Stride Reminder 🏃"))

        // Off: nothing is added back.
        service.isReminderEnabled = false
        service.refreshAfterDataChange(modelContainer: container, now: noon)
        let again = await center.wait(timeout: .milliseconds(300)) { !self.center.pending.isEmpty }
        XCTAssertFalse(again)
    }

    /// The restore case through the habit sheet (finding 1): the Daily Reminder came back on with a
    /// restore while the permission was undecided, so the launch skipped it; "Allow" at the sheet's
    /// prompt adds it at once, with the store's reminders.
    func testPermissionGrantedSchedulesTheDailyReminderWhenItIsOn() async throws {
        scratch.defaults.set(true, forKey: "reminderEnabled")
        let open = habit("Open", hour: 6, minute: 0)
        try insert(open)
        center.status = .notDetermined
        center.userAllows = true

        let permission = await service.ensureReminderPermission(schedulingExistingIn: container)

        XCTAssertEqual(permission, .allowed)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(open), "stride.daily.evening"])
        XCTAssertEqual(center.events.first, .request, "nothing is added before the answer")
    }

    /// The Daily Reminder off, an evening id still pending (a widget write that raced the switch,
    /// finding 4; the prune never touches evening ids): the pass removes every one of them, and the
    /// morning reminder's id is not the pass's.
    func testAPassRemovesEveningIdsWhileTheDailyReminderIsOff() throws {
        center.seed("stride.daily.evening")
        center.seed("stride.daily.evening.3")
        center.seed("stride.daily.evening.n4")
        center.seed("stride.daily.morning")
        try insert(habit("Open", reminder: false))

        service.refreshAfterDataChange(modelContainer: container, now: noon)

        XCTAssertEqual(Set(center.pending.keys), ["stride.daily.morning"])
    }

    /// The switch is read again right before the pass writes (finding 4): a pass planned while the
    /// Daily Reminder was on, answered after the user switched it off, does not add it back.
    func testAPassPlannedBeforeTheSwitchWentOffDoesNotAddTheEveningBack() async throws {
        let now = noon
        service.isReminderEnabled = true
        let read = habit("Read", reminder: false)
        read.records = [HabitRecord(date: now)]
        try insert(read)                               // a perfect day: the evening's overlay
        center.answersPendingLater = true

        service.refreshAfterDataChange(modelContainer: container, now: now)
        service.isReminderEnabled = false              // before the center answers

        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(center.pending.isEmpty, "\(center.pending.keys.sorted())")
    }

    /// A replace adds before it removes (finding 2), so a write cut off in between leaves the habit
    /// over-firing, never with nothing pending: every planned request is added before any of the
    /// group's other ids goes, and no planned id is ever removed. Both directions: the overlay in,
    /// and (an undo) the bare request back.
    func testAReplaceAddsThePlannedRequestsBeforeItRemovesTheRest() throws {
        let now = noon
        let read = habit("Read", hour: 20, minute: 0)
        try insert(read)
        service.scheduleAllHabitReminders(modelContainer: container, now: now)

        let ids = allIDs(read)
        let replace = { (step: String) throws in
            let mark = self.center.writes.count
            self.service.refreshAfterDataChange(modelContainer: self.container, now: now)
            let planned = Set(self.center.pending.keys).intersection(ids)
            // The group's writes: its adds, and its removals (the done habit's snooze cancel aside).
            let writes = Array(self.center.writes[mark...]).filter { write in
                switch write {
                case .add(let id): return ids.contains(id)
                case .remove(let removed): return !Set(removed).isDisjoint(with: ids.subtracting([self.snoozeID(read)]))
                }
            }
            let lastAdd = try XCTUnwrap(writes.lastIndex { if case .add = $0 { return true } else { return false } }, step)
            let firstRemove = try XCTUnwrap(writes.firstIndex { if case .remove = $0 { return true } else { return false } }, step)
            XCTAssertLessThan(lastAdd, firstRemove, step)
            for case .remove(let removed) in writes {
                XCTAssertTrue(planned.isDisjoint(with: removed), "\(step): a planned id was removed")
            }
        }

        let record = HabitRecord(date: now)
        read.records.append(record)
        try context.save()
        try replace("overlay")
        XCTAssertEqual(Set(center.pending.keys), overlayIDs(read, quietOn: now))
        context.delete(record)
        try context.save()
        try replace("undo")
        XCTAssertEqual(Set(center.pending.keys), [reminderID(read)])
    }

    /// An archived habit's requests still pending (archived on another device, by sync) are
    /// removed by the next pass, not only by the launch's prune (finding 5): they eat into iOS's
    /// 64. A live habit's snooze stays.
    func testAPassRemovesAnArchivedHabitsPendingRequests() throws {
        let gone = habit("Gone", archived: true)
        let open = habit("Open")
        try insert(gone, open)
        center.seed(reminderID(gone))
        center.seed(weekdayID(gone, 3))
        center.seed(snoozeID(gone))
        center.seed(snoozeID(open))

        service.refreshAfterDataChange(modelContainer: container, now: noon)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(open), snoozeID(open)])
    }

    /// Snoozes beyond the budget's room of four come out of the overlays' budget in the pass
    /// (finding 5), counted from what is pending when the center answers. 51 reminders that fired
    /// at 06:00 and one at 20:00 done today: its overlay (+6) takes the total to 58, which fits
    /// with four snoozes and not with five; the base plan is the same either way.
    func testTheOverlaysBudgetLosesTheSnoozesBeyondFour() throws {
        let now = noon
        let plain = (0..<51).map { habit("Plain \($0)", hour: 6, minute: 0) }
        let read = habit("Read", hour: 20, minute: 0)
        read.records = [HabitRecord(date: now)]
        for habit in plain { context.insert(habit) }
        try insert(read)
        for habit in plain.prefix(4) { center.seed(snoozeID(habit), habitID: habit.id, category: "stride.habit.binary") }

        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys).intersection(allIDs(read)), overlayIDs(read, quietOn: now))

        center.seed(snoozeID(plain[4]), habitID: plain[4].id, category: "stride.habit.binary")
        service.refreshAfterDataChange(modelContainer: container, now: now)
        XCTAssertEqual(Set(center.pending.keys).intersection(allIDs(read)), [reminderID(read)])
        XCTAssertEqual(center.pending.keys.filter { $0.hasPrefix("stride.habit.reminder.") }.count, 52)
    }

    /// The habit sheet's save plans the whole store (A2): a habit saved as done today before its
    /// time is overlaid at once, and the others stay as they are.
    func testTheSheetsSchedulePlansTheWholeStore() throws {
        let now = Date()
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        try XCTSkipIf(c.hour == 23 && (c.minute ?? 0) >= 58, "the 23:59 reminder must still be ahead")
        let other = habit("Other", hour: 6, minute: 0)
        try insert(other)
        service.scheduleAllHabitReminders(modelContainer: container)
        let read = habit("Read", hour: 23, minute: 59)
        read.records = [HabitRecord(date: now)]
        try insert(read)
        let removedBefore = center.removed.count

        service.scheduleHabitReminder(for: read)

        XCTAssertEqual(Set(center.pending.keys), overlayIDs(read, quietOn: now).union([reminderID(other)]))
        XCTAssertTrue(Set(center.removed[removedBefore...]).isDisjoint(with: allIDs(other)))
    }

    // MARK: - Permission on the habit sheet's Save path

    /// The fresh-install bug: a reminder switched on in the New Habit sheet was added while the
    /// status was `.notDetermined` and never delivered. The prompt must come first, then the add.
    func testNotDeterminedAsksBeforeAnyReminderIsAdded() async {
        center.status = .notDetermined
        center.userAllows = true
        let read = habit("Read")

        let permission = await service.enableHabitReminder(for: read)

        XCTAssertEqual(permission, .allowed)
        XCTAssertEqual(center.events, [.request, .add(reminderID(read))])
    }

    /// "Don't Allow" at that prompt: nothing is added, and the caller learns why so the sheet
    /// can show the "Notifications are disabled" footer instead of pretending it worked.
    func testDeclinedPromptSchedulesNothingAndReportsTheDenial() async {
        center.status = .notDetermined
        center.userAllows = false
        let read = habit("Read")

        let permission = await service.enableHabitReminder(for: read)

        XCTAssertEqual(permission, .denied)
        XCTAssertEqual(center.events, [.request])
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// Denied earlier: no request (it would show nothing anyway), no add, the denial surfaced —
    /// and a request left from before the edit is taken out rather than left to fire at its old
    /// time the moment notifications come back on.
    func testDeniedSchedulesNothingAndRemovesAStaleRequest() async {
        center.status = .denied
        let read = habit("Read")
        center.seed(reminderID(read))

        let permission = await service.enableHabitReminder(for: read)

        XCTAssertEqual(permission, .denied)
        XCTAssertEqual(center.events, [])
        XCTAssertTrue(center.pending.isEmpty)
    }

    /// Already allowed — full or provisional — schedules straight away, without asking again.
    func testAuthorizedOrProvisionalSchedulesWithoutAsking() async throws {
        for status in [UNAuthorizationStatus.authorized, .provisional] {
            center.status = status
            let read = habit("Read", hour: 21, minute: 5)

            let permission = await service.enableHabitReminder(for: read)

            XCTAssertEqual(permission, .allowed, "\(status.rawValue)")
            XCTAssertFalse(center.events.contains(.request), "\(status.rawValue)")
            let trigger = try XCTUnwrap(center.trigger(reminderID(read)))
            XCTAssertEqual(trigger.dateComponents, DateComponents(hour: 21, minute: 5))
        }
    }

    /// The sheet settles permission before it saves: the same prompt-once rule, and the answer
    /// sticks — a second call after "Don't Allow" does not ask again.
    func testEnsurePermissionAsksOnlyWhileUndetermined() async {
        center.status = .notDetermined
        center.userAllows = false

        let first = await service.ensureReminderPermission()
        let second = await service.ensureReminderPermission()

        XCTAssertEqual(first, .denied)
        XCTAssertEqual(second, .denied)
        XCTAssertEqual(center.events, [.request])
    }

    /// "Allow" at the habit sheet's prompt schedules every reminder-on habit already in the
    /// store, not only the one being saved. The launch pass ran while the status was undecided;
    /// habits that came by sync or restore, or were saved before the grant, otherwise waited for
    /// the next cold launch.
    func testAllowAtTheSheetSchedulesTheRemindersAlreadyInTheStore() async throws {
        let synced = habit("Synced", hour: 6, minute: 0)
        let restored = habit("Restored", hour: 22, minute: 15)
        let archived = habit("Archived", archived: true)
        let quiet = habit("Quiet", reminder: false)
        try insert(synced, restored, archived, quiet)
        center.status = .notDetermined
        center.userAllows = true

        let permission = await service.ensureReminderPermission(schedulingExistingIn: container)

        XCTAssertEqual(permission, .allowed)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(synced), reminderID(restored)])
        XCTAssertEqual(center.trigger(reminderID(restored))?.dateComponents, DateComponents(hour: 22, minute: 15))
        XCTAssertEqual(center.events.first, .request, "nothing is added before the answer")
    }

    /// The same through `enableHabitReminder` when nothing settled permission first: the saved
    /// habit's own container is used, and the habit is scheduled along with the rest.
    func testAGrantInsideEnableHabitReminderSchedulesTheWholeStore() async throws {
        let other = habit("Other", hour: 6, minute: 0)
        let saved = habit("Saved", hour: 7, minute: 30)
        context.insert(other)
        context.insert(saved)
        try context.save()
        center.status = .notDetermined

        let permission = await service.enableHabitReminder(for: saved)

        XCTAssertEqual(permission, .allowed)
        XCTAssertEqual(Set(center.pending.keys), [reminderID(other), reminderID(saved)])
    }

    /// "Don't Allow", or a status decided earlier, schedules nothing from the store: a denied
    /// add is refused anyway, and an authorized device had its launch pass.
    func testNoGrantAtThePromptLeavesTheStoreAlone() async throws {
        try insert(habit("Synced"))

        center.status = .notDetermined
        center.userAllows = false
        let declined = await service.ensureReminderPermission(schedulingExistingIn: container)
        center.status = .authorized
        let already = await service.ensureReminderPermission(schedulingExistingIn: container)

        XCTAssertEqual(declined, .denied)
        XCTAssertEqual(already, .allowed)
        XCTAssertTrue(center.pending.isEmpty)
        let badge = await center.waitForBadge(after: 0, timeout: .milliseconds(300))
        XCTAssertNil(badge, "no grant, no badge")
    }

    /// The badge after a grant (RELEASE-1.4.0.md's follow-up, Mac checklist item 12; 1.4.1 W5):
    /// "Allow" at the habit sheet's prompt sets it at once, from the store — nothing set it until
    /// the next save, activation or midnight, and a Mac left in front kept a blank Dock tile.
    func testAGrantAtTheSheetSetsTheBadge() async throws {
        let done = habit("Done", reminder: false)
        done.records = [HabitRecord(date: Date())]
        try insert(done, habit("Open"), habit("Quiet", reminder: false), habit("Archived", archived: true))
        center.status = .notDetermined
        center.userAllows = true

        let permission = await service.ensureReminderPermission(schedulingExistingIn: container)

        XCTAssertEqual(permission, .allowed)
        let badge = await center.waitForBadge(after: 0)
        XCTAssertEqual(badge, 2, "Open and Quiet are left today; Done is done, Archived is not counted")
    }

    /// Settings' Daily Reminder switch after its grant (`permissionGranted`, SettingsView's
    /// `handleReminderToggle`): the store's reminders are scheduled and the badge is set.
    func testPermissionGrantedSchedulesTheStoreAndSetsTheBadge() async throws {
        let open = habit("Open", hour: 6, minute: 0)
        try insert(open, habit("Quiet", reminder: false))

        service.permissionGranted(schedulingExistingIn: container)

        XCTAssertEqual(Set(center.pending.keys), [reminderID(open)])
        let badge = await center.waitForBadge(after: 0)
        XCTAssertEqual(badge, 2)
    }

    // MARK: - Daily reminder

    /// Never set means 20:00. Explicitly set to midnight means 00:00: the stored integer is 0 in
    /// both cases, and only the `reminderHourSet` flag tells them apart.
    func testDailyReminderDefaultsTo8pmButHonoursAnExplicitMidnight() throws {
        service.isReminderEnabled = true
        var trigger = try XCTUnwrap(center.trigger("stride.daily.evening"))
        XCTAssertEqual(trigger.dateComponents, DateComponents(hour: 20, minute: 0))
        XCTAssertTrue(trigger.repeats)

        service.reminderHour = 0
        trigger = try XCTUnwrap(center.trigger("stride.daily.evening"))
        XCTAssertEqual(trigger.dateComponents, DateComponents(hour: 0, minute: 0))

        service.isReminderEnabled = false
        XCTAssertNil(center.pending["stride.daily.evening"])
    }
}

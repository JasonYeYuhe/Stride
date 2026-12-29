import XCTest
import SwiftData
import UserNotifications
@testable import Stride

/// The first run as the app does it (`FirstRunModel`), hosted, over an in-memory store, a recording
/// notification center and a throwaway defaults suite: who sees it, one save for all the picks,
/// nothing written before it, and what each way out leaves behind. `FirstRunTests` has the rules.
@MainActor
final class FirstRunModelTests: XCTestCase {

    private struct InjectedSaveFailure: Error {}

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var center: RecordingCenter!
    private var notifications: NotificationService!
    private var defaults: UserDefaults!
    private var suite = ""
    private var saves = 0
    private var failingSaves = 0
    private var hasSession = false
    private var model: FirstRunModel!

    /// As HabitTemplateTests: a context whose container was released traps.
    private static var retiredContainers: [ModelContainer] = []

    override func setUp() async throws {
        try await super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        suite = "FirstRunModelTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        center = RecordingCenter()
        center.status = .notDetermined
        notifications = NotificationService(center: center, defaults: defaults)
        saves = 0
        failingSaves = 0
        hasSession = false
        model = FirstRunModel(environment: .init(
            notifications: notifications, defaults: defaults, cards: InlinePromptStore(defaults: defaults),
            templates: .init(save: { [unowned self] context in
                self.saves += 1
                if self.failingSaves > 0 {
                    self.failingSaves -= 1
                    throw InjectedSaveFailure()
                }
                try context.save()
            }),
            hasStoredSession: { [unowned self] in self.hasSession }))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Self.retiredContainers.append(container)
        model = nil
        notifications = nil
        center = nil
        container = nil
        try await super.tearDown()
    }

    private var completed: Bool { defaults.bool(forKey: FirstRun.completedKey) }
    private var reminderCardAnswered: Bool { InlinePromptStore(defaults: defaults).state.reminderOfferEnded }

    private func storedHabits() throws -> [Habit] {
        try ModelContext(container).fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.sortOrder)]))
    }

    private func pick(_ names: String...) throws {
        for name in names {
            model.toggle(try XCTUnwrap(HabitTemplateLibrary.templates.first { $0.name == name }))
        }
    }

    private func time(_ hour: Int, _ minute: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(hour: hour, minute: minute)))
    }

    /// Up over an empty store, with `names` picked, on the reminder screen.
    private func reachTheReminder(picking names: String...) throws {
        model.decide(in: context)
        for name in names { try pick(name) }
        model.continueFromPicks(in: context)
        XCTAssertEqual(model.run.screen, .reminder)
    }

    // MARK: - Who sees it

    func testEveryOfferedHabitIsATemplate() {
        for name in FirstRun.templateNames {
            XCTAssertTrue(HabitTemplateLibrary.templates.contains { $0.name == name }, name)
        }
    }

    func testAnEmptyStoreShowsIt() {
        model.decide(in: context)
        XCTAssertTrue(model.isShowing)
        XCTAssertFalse(completed)
    }

    func testAnArchivedHabitIsEnoughToSkipIt() throws {
        let habit = Habit(name: "Old")
        habit.isArchived = true
        context.insert(habit)
        try context.save()
        model.decide(in: context)
        XCTAssertFalse(model.isShowing)
        XCTAssertTrue(completed)
    }

    func testAStoredSessionSkipsIt() {
        hasSession = true
        model.decide(in: context)
        XCTAssertFalse(model.isShowing)
        XCTAssertTrue(completed)
    }

    // MARK: - The picks

    func testNotNowSavesAllPicksInOneSaveInTheOrderShown() async throws {
        try reachTheReminder(picking: "Drink Water", "Exercise", "Stretch")
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(try storedHabits().isEmpty, "nothing is written before the last button")

        model.declineReminder(in: context)
        model.declineReminder(in: context)
        XCTAssertEqual(saves, 1)
        let habits = try storedHabits()
        let expected = ["Exercise", "Stretch", "Drink Water"].map { appLocalized(String.LocalizationValue($0)) }
        XCTAssertEqual(habits.map(\.name), expected)
        XCTAssertEqual(habits.last?.habitKind, .count)
        XCTAssertEqual(habits.last?.targetValue, 8)
        XCTAssertFalse(model.isShowing)
        XCTAssertTrue(completed)
        XCTAssertFalse(notifications.isReminderEnabled)
        XCTAssertFalse(reminderCardAnswered, "Today's card may still ask, once")
        XCTAssertTrue(center.events.isEmpty, "no system prompt, no request")
    }

    func testAFailedSaveKeepsTheScreenAndLeavesNothingPending() async throws {
        try reachTheReminder(picking: "Exercise", "Meditate")
        failingSaves = 1
        model.declineReminder(in: context)
        XCTAssertTrue(model.showsSaveError)
        XCTAssertTrue(model.isShowing)
        XCTAssertFalse(completed)
        try context.save()
        XCTAssertTrue(try storedHabits().isEmpty, "nothing lands with the next save either")

        model.declineReminder(in: context)
        XCTAssertEqual(try storedHabits().count, 2)
        XCTAssertFalse(model.isShowing)
    }

    func testContinueFinishesWhenTheSystemWasAlreadyAsked() async throws {
        center.status = .denied
        model.decide(in: context)
        await model.readPermission()
        try pick("Exercise")
        model.continueFromPicks(in: context)
        XCTAssertFalse(model.isShowing)
        XCTAssertEqual(try storedHabits().count, 1)
    }

    func testContinueDoesNotWaitForThePermission() throws {
        model.decide(in: context)
        try pick("Exercise")
        model.continueFromPicks(in: context)
        XCTAssertEqual(model.run.screen, .reminder)
    }

    // MARK: - The reminder

    func testTurnOnAsksThenSavesThenSchedulesAtThePickedTime() async throws {
        try reachTheReminder(picking: "Exercise")
        await model.turnOnReminder(at: try time(21, 30), in: context)
        XCTAssertEqual(center.events.first, .request)
        XCTAssertEqual(try storedHabits().count, 1)
        XCTAssertTrue(notifications.isReminderEnabled)
        XCTAssertEqual(notifications.reminderHour, 21)
        XCTAssertEqual(notifications.reminderMinute, 30)
        XCTAssertFalse(center.pending.isEmpty)
        XCTAssertTrue(reminderCardAnswered)
        XCTAssertTrue(completed)
        XCTAssertFalse(model.isShowing)
    }

    func testARefusedPermissionStillCompletes() async throws {
        center.userAllows = false
        try reachTheReminder(picking: "Exercise")
        await model.turnOnReminder(at: try time(20, 0), in: context)
        XCTAssertEqual(try storedHabits().count, 1)
        XCTAssertFalse(notifications.isReminderEnabled)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertTrue(reminderCardAnswered)
        XCTAssertFalse(model.isShowing)
    }

    func testAFailedSaveTurnsNoReminderOn() async throws {
        try reachTheReminder(picking: "Exercise")
        failingSaves = 1
        await model.turnOnReminder(at: try time(20, 0), in: context)
        XCTAssertTrue(model.isShowing)
        XCTAssertFalse(notifications.isReminderEnabled)
        await model.turnOnReminder(at: try time(20, 0), in: context)
        XCTAssertTrue(notifications.isReminderEnabled)
        XCTAssertEqual(try storedHabits().count, 1)
    }

    func testADoubleTapOnTurnOnSavesOnce() async throws {
        try reachTheReminder(picking: "Exercise")
        let at = try time(20, 0)
        async let first: Void = model.turnOnReminder(at: at, in: context)
        async let second: Void = model.turnOnReminder(at: at, in: context)
        _ = await (first, second)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(try storedHabits().count, 1)
        XCTAssertEqual(center.events.filter { $0 == .request }.count, 1)
    }

    // MARK: - The other ways out

    func testSkipAndTheTwoLinksSaveNothing() throws {
        for followUp in [nil, FirstRun.FollowUp.newHabit, .signIn] {
            let model = FirstRunModel(environment: .init(
                notifications: notifications, defaults: defaults, cards: InlinePromptStore(defaults: defaults),
                templates: .live, hasStoredSession: { false }))
            defaults.removeObject(forKey: FirstRun.completedKey)
            model.decide(in: context)
            model.toggle(try XCTUnwrap(HabitTemplateLibrary.templates.first { $0.name == "Exercise" }))
            model.leave(for: followUp)
            XCTAssertFalse(model.isShowing)
            XCTAssertTrue(completed)
            XCTAssertEqual(model.takeFollowUp(), followUp)
            XCTAssertNil(model.takeFollowUp(), "a second window opens nothing")
            XCTAssertTrue(try storedHabits().isEmpty)
        }
    }

    /// A login link tapped in Mail while it is up: the account's habits are on their way.
    func testASignInWhileItIsUpDropsThePicks() async throws {
        try reachTheReminder(picking: "Exercise")
        model.signedIn()
        XCTAssertFalse(model.isShowing)
        XCTAssertTrue(completed)
        model.declineReminder(in: context)
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(try storedHabits().isEmpty)
    }

    /// The session landed, and the button was tapped before the screen heard of it.
    func testASessionStoredBeforeTheLastButtonSavesNoHabit() async throws {
        try reachTheReminder(picking: "Exercise")
        hasSession = true
        await model.turnOnReminder(at: try time(20, 0), in: context)
        XCTAssertEqual(saves, 0)
        XCTAssertTrue(try storedHabits().isEmpty)
        XCTAssertTrue(notifications.isReminderEnabled, "the reminder was still asked for")
        XCTAssertFalse(model.isShowing)
    }
}

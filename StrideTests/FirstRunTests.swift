import XCTest

/// The first run's rules (`FirstRun`): who sees it, the picks and their limit, and the latch that
/// makes the last button work once.
final class FirstRunTests: XCTestCase {

    private func picked(_ names: String...) -> FirstRun {
        var run = FirstRun()
        names.forEach { run.toggle($0) }
        return run
    }

    // MARK: - Who sees it

    func testShownOnlyOnAnEmptyStoreWithNoSessionAndNoFlag() {
        XCTAssertEqual(FirstRun.decision(completed: false, habitCount: 0, hasStoredSession: false), .show)
    }

    func testNeverShownAgainOnceCompleted() {
        for count in [nil, 0, 3] {
            for session in [false, true] {
                XCTAssertEqual(FirstRun.decision(completed: true, habitCount: count, hasStoredSession: session),
                               .skip(marksCompleted: false))
            }
        }
    }

    func testHabitsOrAStoredSessionSkipItForGood() {
        XCTAssertEqual(FirstRun.decision(completed: false, habitCount: 1, hasStoredSession: false),
                       .skip(marksCompleted: true))
        XCTAssertEqual(FirstRun.decision(completed: false, habitCount: 0, hasStoredSession: true),
                       .skip(marksCompleted: true))
    }

    func testAStoreThatCannotBeCountedShowsNothingAndSettlesNothing() {
        XCTAssertEqual(FirstRun.decision(completed: false, habitCount: nil, hasStoredSession: false),
                       .skip(marksCompleted: false))
    }

    func testTheReminderIsAskedAboutOnlyWhileUndecidedAndOff() {
        XCTAssertTrue(FirstRun.asksAboutReminder(permissionUndecided: true, dailyReminderOn: false))
        XCTAssertFalse(FirstRun.asksAboutReminder(permissionUndecided: false, dailyReminderOn: false))
        XCTAssertFalse(FirstRun.asksAboutReminder(permissionUndecided: true, dailyReminderOn: true))
    }

    /// The key 1.0 to 1.5.2 wrote: a new one would show this to every existing user.
    func testTheFlagKeepsItsKey() {
        XCTAssertEqual(FirstRun.completedKey, "stride_onboarding_completed")
    }

    // MARK: - Picks

    func testPicksToggleAndStopAtThree() {
        var run = picked("Stretch", "Exercise", "Meditate")
        XCTAssertFalse(run.canToggle("Drink Water"))
        run.toggle("Drink Water")
        XCTAssertEqual(run.orderedPicks, ["Exercise", "Meditate", "Stretch"], "in the order shown, not picked")
        XCTAssertTrue(run.canToggle("Stretch"), "a pick can always be taken back")
        run.toggle("Stretch")
        run.toggle("Drink Water")
        XCTAssertEqual(run.orderedPicks, ["Exercise", "Meditate", "Drink Water"])
    }

    func testAnUnknownNameIsNotPicked() {
        XCTAssertTrue(picked("Juggle").picks.isEmpty)
    }

    func testContinueNeedsAPick() {
        var run = FirstRun()
        XCTAssertFalse(run.canContinue)
        XCTAssertFalse(run.begin())
        run.toggle("Exercise")
        XCTAssertTrue(run.begin())
    }

    // MARK: - The latch

    func testTheLastButtonWorksOnceAndHoldsEverythingElse() {
        var run = picked("Exercise")
        XCTAssertTrue(run.begin())
        run.showReminder()
        XCTAssertEqual(run.screen, .reminder)

        XCTAssertTrue(run.begin())
        XCTAssertFalse(run.begin(), "a double tap")
        run.back()
        XCTAssertEqual(run.screen, .reminder)
        XCTAssertFalse(run.leave())
        XCTAssertFalse(run.isOver)
        XCTAssertEqual(run.orderedPicks, ["Exercise"])
    }

    func testAFailedSaveKeepsTheScreenAndThePicksAndCanBeRetriedOrLeft() {
        var run = picked("Exercise")
        _ = run.begin()
        run.showReminder()
        _ = run.begin()
        run.saveFailed()
        XCTAssertEqual(run.screen, .reminder)
        XCTAssertEqual(run.orderedPicks, ["Exercise"])
        XCTAssertTrue(run.canContinue)
        run.back()
        XCTAssertTrue(run.leave(), "with a store that never saves, Back and Skip are the way out")
    }

    func testBackKeepsThePicks() {
        var run = picked("Exercise", "Stretch")
        _ = run.begin()
        run.showReminder()
        run.back()
        XCTAssertEqual(run.screen, .habits)
        XCTAssertEqual(run.orderedPicks, ["Exercise", "Stretch"])
    }

    // MARK: - The end

    func testLeavingDropsThePicksAndEndsOnce() {
        var run = picked("Exercise")
        XCTAssertTrue(run.leave())
        XCTAssertTrue(run.picks.isEmpty)
        XCTAssertFalse(run.leave())
        XCTAssertFalse(run.canToggle("Exercise"))
    }

    func testASignInDuringAFinishDropsThePicksAndNothingReopens() {
        var run = picked("Exercise")
        _ = run.begin()
        XCTAssertTrue(run.end(droppingPicks: true))
        run.showReminder()
        XCTAssertEqual(run.screen, .habits)
        XCTAssertTrue(run.orderedPicks.isEmpty)
        XCTAssertFalse(run.begin())
    }
}

import XCTest
import Foundation

/// The Monday review notification's rule and its budget (RELEASE-1.5.1.md D4, reviews R1, R4),
/// host-less. The service applying them over a recording center, and the tap, are the hosted
/// suite's (StrideAppTests/ReviewNotificationTests).
final class ReviewNotificationRuleTests: XCTestCase {

    // MARK: - The rule

    /// It exists exactly when the switch is on, notifications deliver, Pro is confirmed, and the
    /// store has a habit.
    func testItIsWantedExactlyWhenOnAuthorizedEntitledAndWithAHabit() {
        for isOn in [false, true] {
            for authorized in [false, true] {
                for entitled in [false, true] {
                    for hasHabits in [false, true] {
                        XCTAssertEqual(ReminderPlan.reviewRequestWanted(isOn: isOn, authorized: authorized,
                                                                        entitled: entitled, hasHabits: hasHabits),
                                       isOn && authorized && entitled && hasHabits,
                                       "on \(isOn), authorized \(authorized), entitled \(entitled), habits \(hasHabits)")
                    }
                }
            }
        }
    }

    /// `.unverified` (and no refresh at all, which never reaches the rule): no answer, so nothing
    /// is added or removed, whatever the switch, the permission and the store say.
    func testAnUnverifiedRefreshChangesNothing() {
        for isOn in [false, true] {
            for authorized in [false, true] {
                for hasHabits in [false, true] {
                    XCTAssertNil(ReminderPlan.reviewRequestWanted(isOn: isOn, authorized: authorized, entitled: nil,
                                                                  hasHabits: hasHabits))
                }
            }
        }
    }

    /// `.none` is an answer: the request goes (the switch's value is the caller's to keep).
    func testNothingEntitledRemovesIt() {
        XCTAssertEqual(ReminderPlan.reviewRequestWanted(isOn: true, authorized: true, entitled: false, hasHabits: true), false)
    }

    /// No habit, no request (D4): its tap would open "No habits yet". A Pro user with the switch on
    /// who archived every habit, or whose habits have not synced to a new phone yet, gets none;
    /// the first habit brings it back.
    func testNoHabitNoRequest() {
        XCTAssertEqual(ReminderPlan.reviewRequestWanted(isOn: true, authorized: true, entitled: true, hasHabits: false), false)
        XCTAssertEqual(ReminderPlan.reviewRequestWanted(isOn: true, authorized: true, entitled: true, hasHabits: true), true)
    }

    // MARK: - The request

    /// Mondays (weekday 2 in `DateComponents`' numbering) at 09:00, repeating, floating, no habit,
    /// outside every per-habit prefix: the launch prune never takes it.
    func testTheRequestIsMondaysAtNineRepeatingAndNoHabits() {
        let request = ReminderPlan.reviewRequest
        XCTAssertEqual(request.identifier, "stride.review.weekly")
        XCTAssertEqual(request.dateComponents, DateComponents(hour: 9, minute: 0, weekday: 2))
        XCTAssertNil(request.dateComponents.timeZone)
        XCTAssertNil(request.dateComponents.calendar)
        XCTAssertTrue(request.repeats)
        XCTAssertNil(request.habitID)
        XCTAssertFalse(ReminderPlan.isHabitRequest(request.identifier))
        XCTAssertEqual(ReminderPlan.prune([request.identifier], keep: []), [])
    }

    // MARK: - The budget (review R1)

    /// 58 with no review request pending, 57 while it is — read from the pending ids, as the app's
    /// replace and the widget's write both read it.
    func testTheBudgetIs57OnlyWhileTheReviewIsPending() {
        XCTAssertEqual(ReminderPlan.requestBudget, 58)
        XCTAssertEqual(ReminderPlan.budget(pendingIdentifiers: [String]()), 58)
        XCTAssertEqual(ReminderPlan.budget(pendingIdentifiers: ["stride.daily.evening", "stride.daily.morning"]), 58)
        XCTAssertEqual(ReminderPlan.budget(pendingIdentifiers: ["stride.daily.evening", "stride.review.weekly"]), 57)
        XCTAssertEqual(ReminderPlan.budget(reviewRequestExists: false), 58)
        XCTAssertEqual(ReminderPlan.budget(reviewRequestExists: true), 57)
    }

    /// A base plan of exactly 58: as it is with no review, and the existing over-budget fallback
    /// (every specific-days habit on its one daily trigger, nothing dropped) with one (data safety 6).
    func testABasePlanOfExactly58FallsBackOnlyWhileTheReviewExists() {
        let sixDays = 0b011_1111   // Sunday to Friday
        let fourDays = 0b000_1111  // Sunday to Wednesday
        let habits = (0..<9).map { _ in
            ReminderPlan.Settings(habitID: UUID(), schedule: .specificDays, activeDaysMask: sixDays, hour: 8, minute: 0)
        } + [ReminderPlan.Settings(habitID: UUID(), schedule: .specificDays, activeDaysMask: fourDays, hour: 8, minute: 0)]

        let without = ReminderPlan.plan(habits, budget: ReminderPlan.budget(pendingIdentifiers: [String]()))
        XCTAssertEqual(without.requests.count, 58)
        XCTAssertFalse(without.fellBackToDaily)

        let with = ReminderPlan.plan(habits, budget: ReminderPlan.budget(pendingIdentifiers: [ReminderPlan.reviewIdentifier]))
        XCTAssertTrue(with.fellBackToDaily)
        XCTAssertEqual(with.requests.count, habits.count, "one daily trigger each, none dropped")
        XCTAssertEqual(Set(with.requests.map(\.identifier)),
                       Set(habits.map { ReminderPlan.legacyIdentifier(for: $0.habitID) }))
    }
}

import XCTest
import Foundation

/// The inbox a review notification's tap waits in (RELEASE-1.5.1.md D4, reviews R2, R3): one
/// entry, stamped on receipt, valid for 10 seconds, taken once. Over an injected clock, so the
/// expiry is pinned without waiting. ContentView's use of it (`ReviewTapDelivery`) is the hosted
/// suite's (StrideAppTests/ReviewNotificationTests).
@MainActor
final class ShellInboxTests: XCTestCase {

    /// A clock the test moves by hand.
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    private var clock: Clock!
    private var inbox: ShellInbox!

    private let monday = Date(timeIntervalSince1970: 1_799_000_000)

    override func setUp() {
        super.setUp()
        let clock = Clock()
        self.clock = clock
        inbox = ShellInbox(clock: { clock.now })
    }

    func testTheLifetimeIsTenSeconds() {
        XCTAssertEqual(ShellInbox.lifetime, 10)
    }

    func testAPostIsStampedWhenReceivedAndHeldUntilTaken() throws {
        inbox.post(.weeklyReview(delivered: monday))
        let entry = try XCTUnwrap(inbox.current())
        XCTAssertEqual(entry.received, clock.now, "stamped on receipt, not with the delivery")
        XCTAssertEqual(entry.route, .weeklyReview(delivered: monday))

        clock.advance(9.9)
        XCTAssertEqual(inbox.take(entry.id), .weeklyReview(delivered: monday))
        XCTAssertNil(inbox.entry, "taken once")
        XCTAssertNil(inbox.take(entry.id))
    }

    func testAnEntryExpiresAtTenSeconds() throws {
        inbox.post(.weeklyReview(delivered: monday))
        let entry = try XCTUnwrap(inbox.entry)

        clock.advance(10)
        XCTAssertFalse(inbox.isValid(entry))
        XCTAssertNil(inbox.current(), "an expired entry is dropped when looked at")
        XCTAssertNil(inbox.entry)
    }

    func testTakingAnExpiredEntryGivesNothingAndClearsIt() throws {
        inbox.post(.weeklyReview(delivered: monday))
        let entry = try XCTUnwrap(inbox.entry)

        clock.advance(11)
        XCTAssertNil(inbox.take(entry.id))
        XCTAssertNil(inbox.entry, "never left behind to open later")
    }

    func testASecondTapReplacesTheFirst() throws {
        inbox.post(.weeklyReview(delivered: monday))
        let first = try XCTUnwrap(inbox.entry)
        clock.advance(3)
        let later = monday.addingTimeInterval(7 * 86_400)
        inbox.post(.weeklyReview(delivered: later))
        let second = try XCTUnwrap(inbox.entry)

        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNil(inbox.take(first.id), "the replaced entry is not taken")
        XCTAssertNotNil(inbox.entry, "and taking it does not clear the newer one")
        clock.advance(8)   // 11 s after the first, 8 after the second
        XCTAssertEqual(inbox.take(second.id), .weeklyReview(delivered: later))
    }

    /// A receipt "in the future" (the clock was set back since) has no knowable age: not valid.
    func testAnEntryFromTheFutureIsNotValid() throws {
        inbox.post(.weeklyReview(delivered: monday))
        clock.advance(-60)
        XCTAssertNil(inbox.current())
    }
}

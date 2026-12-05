import XCTest
import SwiftUI
import Observation
import SwiftData
@testable import Stride

/// The shell (RELEASE-1.4.0.md D2; D7, "the shell"): the real ContentView in a window of its own,
/// at regular width through the hosting controller's trait override, over an injected
/// ShellState and an in-memory store.
///
/// "Keeps the date" is true by construction once the date lives in ShellState, so these tests
/// watch what a regression to the 1.3.x `switch` would break (design review,
/// "shell-hosted-test-shape"): a tab's root is created ONCE however often the selection moves
/// (`ShellTabLifetime`, a `@StateObject` — @State survives exactly as long); a hidden tab is out of
/// VoiceOver's reach and contributes no toolbar item; a size-class crossing rebuilds the layout
/// but not the selection, the day, its anchor or the Stats habit; a request the shell presents
/// needs no tab to have been visited; and Today is re-anchored on the day change and on being
/// opened, whether or not it exists.
///
/// The views read the app's shared services (AuthService, SyncService, StoreService); signed out
/// or not, Today and Stats only read them here. Settings is opened by one test, the one that needs
/// it, over a NotificationService of its own (a recording center, throwaway defaults); its other
/// "when shown" refreshes re-read what the host app reads anyway (the recovered-edits count, the
/// entitlements).
@MainActor
final class ShellTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var host: UIHostingController<AnyView>?
    private var window: UIWindow?
    private var automation: Bool?
    /// The defaults behind `NotificationService.testOverride`, while a test has one. Undone in
    /// tearDown, after the window is gone, so no Settings left on screen reaches the real one.
    private var notificationDefaults: ScratchDefaults?

    /// Two habits: Stats' toolbar item exists only with habits, and the second one is a pick
    /// that differs from Stats' default (the first).
    private let first = "Shell Probe Read"
    private let second = "Shell Probe Walk"
    private var secondID: UUID!

    /// Containers a hosted view used, kept for the life of the process: SwiftUI can run a view's
    /// task after its window is gone, and a ModelContext whose container was released traps.
    private static var retiredContainers: [ModelContainer] = []

    override func setUp() async throws {
        try await super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
        let read = Habit(name: first)
        read.sortOrder = 0
        let walk = Habit(name: second)
        walk.sortOrder = 1
        context.insert(read)
        context.insert(walk)
        try context.save()
        secondID = walk.id
        // SwiftUI builds the elements an assistive technology reads only while one is running;
        // this is how XCUITest has it build them in an app under test.
        automation = try XCTUnwrap(AccessibilityAutomation.enable(), "the accessibility runtime's automation switch")
    }

    override func tearDown() async throws {
        if let window {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            window.windowScene?.windows.first { $0 !== window }?.makeKey()
        }
        window = nil
        host = nil
        if let notificationDefaults {
            NotificationService.testOverride = nil
            notificationDefaults.remove()
            self.notificationDefaults = nil
        }
        if let automation { AccessibilityAutomation.restore(automation) }
        if let container { Self.retiredContainers.append(container) }
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Keep-alive

    /// Acceptance (1)'s "Today → Stats → Today keeps scroll position", by the thing that holds the
    /// scroll position: the tab's view. Each tab is created on its first visit and never again,
    /// Stats not before it is opened. After every switch exactly one tab's toolbar item is in the
    /// window, and the hidden tab's content is out of the accessibility tree.
    ///
    /// Checked against mutations (W5): a `switch` detail fails the creation counts; an ungated
    /// toolbar item fails the toolbar count; both tabs drawn fails the content check. Removing
    /// only `.accessibilityHidden` does not: on the iOS 26.5 runtime SwiftUI also leaves
    /// opacity-0 content out of the tree. The modifier says it on every version; this holds the
    /// outcome.
    func testTabsAreCreatedOnceAndHiddenTabsAreOutOfReach() async throws {
        let shell = ShellState(launchArguments: [])
        let window = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        XCTAssertNil(shell.tabCreations[.stats], "Stats is created on its first visit, not at launch")
        try await expectShowing(.today, in: window)

        shell.selection = .stats
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }
        try await expectShowing(.stats, in: window)

        shell.selection = .today
        try await expectShowing(.today, in: window)

        shell.selection = .stats
        try await expectShowing(.stats, in: window)

        XCTAssertEqual(shell.tabCreations[.today], 1, "Today kept, not rebuilt: its @State and scroll position survive")
        XCTAssertEqual(shell.tabCreations[.stats], 1, "Stats kept, not rebuilt")
        XCTAssertNil(shell.tabCreations[.settings], "Settings never opened, never created")
    }

    // MARK: - Size-class crossing

    /// A Pro Max rotating, an iPad window resized into compact width and back: the layout is
    /// rebuilt (the tab bar's Stats is a new view), the shell is not. Stats still shows the habit
    /// picked before the crossing — the view reads it from the shell.
    func testACompactRegularCrossingKeepsTheSelectionDayAnchorAndHabit() async throws {
        let shell = ShellState(launchArguments: [])
        shell.selection = .stats
        shell.statsHabitID = secondID
        let picked = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: shell.todayAnchor))
        shell.todayDate = picked   // a day picked in the week strip
        let anchor = shell.todayAnchor
        let window = try await hostShell(shell)
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }
        _ = try await element(labeled: appLocalized("\(second), selected"), in: window)

        host?.traitOverrides.horizontalSizeClass = .compact
        try await waitUntil("the tab bar's Stats replaces the split view's") { shell.tabCreations[.stats] == 2 }
        assertUnchanged(shell, picked: picked, anchor: anchor)
        _ = try await element(labeled: appLocalized("\(second), selected"), in: window)

        host?.traitOverrides.horizontalSizeClass = .regular
        try await waitUntil("the split view's Stats is back") { shell.tabCreations[.stats] == 3 }
        assertUnchanged(shell, picked: picked, anchor: anchor)
        _ = try await element(labeled: appLocalized("\(second), selected"), in: window)
    }

    private func assertUnchanged(_ shell: ShellState, picked: Date, anchor: Date,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(shell.selection, .stats, file: file, line: line)
        XCTAssertEqual(shell.todayDate, picked, "the picked day", file: file, line: line)
        XCTAssertEqual(shell.todayAnchor, anchor, file: file, line: line)
        XCTAssertEqual(shell.statsHabitID, secondID, "the picked habit", file: file, line: line)
    }

    // MARK: - Requests

    /// View → Weekly Review before Stats was ever opened (W6's ⇧⌘R): the shell presents it, so no
    /// tab has to exist to present it. Since 1.4.2 (D8) the request is the review itself — the
    /// issuer decided — so it is the review whatever this host's entitlement is: the shell no
    /// longer reads `isPro`. Dismissing it clears the request, so the next one presents again.
    func testAWeeklyReviewRequestIsPresentedBeforeStatsWasEverVisited() async throws {
        let shell = ShellState(launchArguments: [])
        let window = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }

        shell.request = .weeklyReview(week: nil)
        try await waitUntil("the sheet is presented") { self.host?.presentedViewController != nil }
        let sheet = try XCTUnwrap(host?.presentedViewController)
        // WeeklyReviewView's Done.
        let marker = appLocalized("Done")
        _ = try await element(labeled: marker, in: sheet.view)
        XCTAssertNil(shell.tabCreations[.stats], "presented with no StatsView behind it")
        XCTAssertEqual(shell.selection, .today, "and without moving the window to Stats")

        try await dismissSheet()
        try await waitUntil("the dismissal clears the request") { shell.request == nil }

        shell.request = .weeklyReview(week: nil)
        try await waitUntil("a second request is presented again") { self.host?.presentedViewController != nil }
        _ = try await element(labeled: marker, in: try XCTUnwrap(host?.presentedViewController).view)
        try await dismissSheet()
        try await waitUntil("cleared again") { shell.request == nil }
        _ = window
    }

    // MARK: - D8: one presenter, decided when the request is issued (1.4.2)

    /// Buying in the shell's paywall (D8): it ends on the paywall's own "Stride Pro is unlocked",
    /// not on the review swapped in under it, and Continue then opens the week that was asked
    /// for. Today's card for a free user, on last week: the paywall says `.today`'s subtitle.
    ///
    /// The purchase itself is StoreKit's (W2's SKTestSession cases); here the paywall is drawn
    /// from the `.unlocked` fixture, the state a purchase ends in, so this pins the shell's half:
    /// what is latched stays on screen, and Continue sets the resume after the paywall's own
    /// dismissal rather than under it.
    func testBuyingInTheShellPaywallShowsUnlockedThenContinueOpensTheRequestedWeek() async throws {
        let shell = ShellState(launchArguments: [])
        shell.paywallFixture = .unlocked
        let window = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        let lastMonday = try lastWeeksMonday()

        XCTAssertTrue(shell.issue(.todayWeekCard(lastWeek: lastMonday), isPro: false))
        XCTAssertEqual(shell.request, .paywall(trigger: .today, resume: .weeklyReview(week: lastMonday)),
                       "latched at the press: the paywall, carrying last week's review")
        try await waitUntil("the paywall is presented") { self.host?.presentedViewController != nil }
        let paywall = try XCTUnwrap(host?.presentedViewController)
        _ = try await element(labeled: appLocalized("Stride Pro is unlocked"), in: paywall.view)
        XCTAssertEqual(count(labeled: appLocalized("Done"), in: paywall.view), 0, "the paywall, not the review")

        var continueButton: NSObject?
        try await waitUntil("Continue") {
            continueButton = self.elements(in: paywall.view) { self.identifier(of: $0)?.hasSuffix(".continue") == true }.first
            return continueButton != nil
        }
        XCTAssertTrue(try XCTUnwrap(continueButton).accessibilityActivate(), "Continue")

        try await waitUntil("Continue opens the requested week") { shell.request == .weeklyReview(week: lastMonday) }
        try await waitUntil("the review replaces the paywall") {
            guard let sheet = self.host?.presentedViewController, sheet !== paywall else { return false }
            return self.count(labeled: appLocalized("Done"), in: sheet.view) > 0
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(shell.request, .weeklyReview(week: lastMonday), "the paywall's dismissal did not clear the resume")
        try await dismissSheet()
        try await waitUntil("closing the review clears the request") { shell.request == nil }
        _ = window
    }

    /// With nothing to resume (the locked card's request), Continue just closes the paywall.
    func testContinueWithNothingToResumeJustCloses() async throws {
        let shell = ShellState(launchArguments: [])
        shell.paywallFixture = .unlocked
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }

        shell.request = .paywall(trigger: .analytics, resume: nil)
        try await waitUntil("the paywall is presented") { self.host?.presentedViewController != nil }
        let paywall = try XCTUnwrap(host?.presentedViewController)
        var continueButton: NSObject?
        try await waitUntil("Continue") {
            continueButton = self.elements(in: paywall.view) { self.identifier(of: $0)?.hasSuffix(".continue") == true }.first
            return continueButton != nil
        }
        XCTAssertTrue(try XCTUnwrap(continueButton).accessibilityActivate(), "Continue")
        try await waitUntil("the paywall closes") { self.host?.presentedViewController == nil }
        XCTAssertNil(shell.request, "nothing left behind")
    }

    /// Statistics' locked Advanced Analytics card asks the shell for the paywall with `.analytics`
    /// and nothing to resume (G1: Stats has no sheet of its own any more). A free user's view of
    /// Stats; skipped on a host that has Pro, where the card is not drawn.
    func testTheLockedCardOpensTheAnalyticsPaywall() async throws {
        try XCTSkipIf(StoreService.shared.isPro, "this host has Pro: Statistics draws no locked card")
        let shell = ShellState(launchArguments: [])
        shell.selection = .stats
        shell.paywallFixture = .trial
        let window = try await hostShell(shell)
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }

        let title = appLocalized("Advanced Analytics")
        var card: NSObject?
        try await waitUntil("the locked card") {
            card = self.elements(in: window) { ($0.accessibilityLabel ?? "").hasPrefix(title) }.first
            return card != nil
        }
        XCTAssertTrue(try XCTUnwrap(card).accessibilityActivate(), "the card is a button")
        XCTAssertEqual(shell.request, .paywall(trigger: .analytics, resume: nil))
        try await waitUntil("the paywall is presented") { self.host?.presentedViewController != nil }
        let paywall = try XCTUnwrap(host?.presentedViewController)
        try await waitUntil("the Analytics subtitle") {
            self.elements(in: paywall.view) { self.identifier(of: $0) == "paywall.subtitle" }.first?.accessibilityLabel
                == appLocalized("See what's changing, not just where you are")
        }
        try await dismissSheet()
        try await waitUntil("the dismissal clears the request") { shell.request == nil }
    }

    /// Statistics' Weekly Review button for a free user: the paywall with `.weeklyReview`,
    /// resuming the review — from the shell, as ⇧⌘R's.
    func testTheWeeklyReviewButtonOpensThePaywallForAFreeUser() async throws {
        try XCTSkipIf(StoreService.shared.isPro, "this host has Pro: the button opens the review")
        let shell = ShellState(launchArguments: [])
        shell.selection = .stats
        shell.paywallFixture = .trial
        let window = try await hostShell(shell)
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }

        var button: NSObject?
        try await waitUntil("the Weekly Review button") {
            button = self.elements(in: window) { $0.accessibilityLabel == appLocalized("Weekly Review") }.first
            return button != nil
        }
        XCTAssertTrue(try XCTUnwrap(button).accessibilityActivate())
        XCTAssertEqual(shell.request, .paywall(trigger: .weeklyReview, resume: .weeklyReview(week: nil)))
        try await waitUntil("the paywall is presented") { self.host?.presentedViewController != nil }
        let paywall = try XCTUnwrap(host?.presentedViewController)
        try await waitUntil("the Weekly Review subtitle") {
            self.elements(in: paywall.view) { self.identifier(of: $0) == "paywall.subtitle" }.first?.accessibilityLabel
                == appLocalized("Look back at any week")
        }
        try await dismissSheet()
        try await waitUntil("the dismissal clears the request") { shell.request == nil }
    }

    /// Today's card's request, for a free user, latches the paywall with `.today` — that request
    /// is the assertion that tells it from the Weekly Review button's: `.today` and
    /// `.weeklyReview` share their subtitle and feature order (PaywallRenderTests), so the screen
    /// only shows that a paywall is up. For Pro, the review — each issued with the entitlement of
    /// its own press.
    func testTodaysRequestOpensTheTodayPaywall() async throws {
        let shell = ShellState(launchArguments: [])
        shell.paywallFixture = .trial
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        let lastMonday = try lastWeeksMonday()

        XCTAssertTrue(shell.issue(.todayWeekCard(lastWeek: lastMonday), isPro: false))
        XCTAssertEqual(shell.request, .paywall(trigger: .today, resume: .weeklyReview(week: lastMonday)),
                       "the trigger is `.today`, not the button's `.weeklyReview`")
        try await waitUntil("the paywall is presented") { self.host?.presentedViewController != nil }
        let paywall = try XCTUnwrap(host?.presentedViewController)
        try await waitUntil("a paywall, not the review") {
            self.elements(in: paywall.view) { self.identifier(of: $0) == "paywall.subtitle" }.first != nil
        }
        XCTAssertEqual(shell.sheetOnScreen, shell.request, "the latched paywall is what is on screen")
        try await dismissSheet()
        try await waitUntil("cleared") { shell.request == nil && shell.sheetOnScreen == nil }

        shell.issue(.todayWeekCard(lastWeek: lastMonday), isPro: true)
        XCTAssertEqual(shell.request, .weeklyReview(week: lastMonday))
        try await waitUntil("the review is presented") { self.host?.presentedViewController != nil }
        _ = try await element(labeled: appLocalized("Done"), in: try XCTUnwrap(host?.presentedViewController).view)
        try await dismissSheet()
        try await waitUntil("cleared again") { shell.request == nil }
    }

    /// A request issued while another of the shell's sheets is up (⇧⌘R on an iPad keyboard
    /// reaches Statistics' button under a sheet) is dropped: the sheet that is up stays — History
    /// keeps its edit — and nothing is left behind to pop up when it closes. Once it is closed the
    /// same press is taken.
    func testARequestIssuedWhileAShellSheetIsUpIsDropped() async throws {
        let shell = ShellState(launchArguments: [])
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }

        let history = ShellRequest.history(habitID: secondID, day: Date())
        shell.request = history
        try await waitUntil("History is on screen") {
            self.host?.presentedViewController != nil && shell.sheetOnScreen == history
        }
        let sheet = try XCTUnwrap(host?.presentedViewController)

        XCTAssertFalse(shell.issue(.weeklyReviewButton, isPro: true), "dropped under History")
        XCTAssertFalse(shell.issue(.lockedAnalyticsCard, isPro: false), "dropped under History")
        XCTAssertEqual(shell.request, history, "History is still the request")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(host?.presentedViewController === sheet, "and still the sheet on screen")

        try await dismissSheet()
        try await waitUntil("History's dismissal clears the request and what is on screen") {
            shell.request == nil && shell.sheetOnScreen == nil
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(host?.presentedViewController, "nothing queued behind it")

        XCTAssertTrue(shell.issue(.weeklyReviewButton, isPro: true), "taken with nothing up")
        try await waitUntil("the review is presented") { self.host?.presentedViewController != nil }
        try await dismissSheet()
        try await waitUntil("cleared") { shell.request == nil }
    }

    /// The window presenting something that is not the shell's — Statistics' Share sheet, the
    /// account screen, an alert; here a plain modal — refuses a press: SwiftUI cannot present the
    /// shell's sheet over it, and a request left set popped up by itself when the other one
    /// closed. Nothing is set, nothing pops up afterwards, and once it is gone the press is taken.
    func testARequestIssuedWhileTheWindowPresentsSomethingElseIsRefused() async throws {
        let shell = ShellState(launchArguments: [])
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        let host = try XCTUnwrap(self.host)

        let other = UIViewController()
        host.present(other, animated: false)
        try await waitUntil("the other modal is up") { host.presentedViewController === other }
        XCTAssertNil(shell.sheetOnScreen, "not a shell sheet")
        XCTAssertTrue(shell.presentation.isPresenting, "the shell sees its window presenting")

        XCTAssertFalse(shell.issue(.weeklyReviewButton, isPro: false), "refused under another presentation")
        XCTAssertNil(shell.request, "nothing set, so nothing to pop up later")

        other.dismiss(animated: false)
        try await waitUntil("the other modal is gone") { host.presentedViewController == nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(host.presentedViewController, "nothing popped up when it closed")

        XCTAssertTrue(shell.issue(.weeklyReviewButton, isPro: true), "taken once nothing is up")
        try await waitUntil("the review is presented") { host.presentedViewController != nil }
        try await dismissSheet()
        try await waitUntil("cleared") { shell.request == nil }
    }

    /// A request still set but never on screen (SwiftUI could not present it, or no window ever
    /// showed it) does not block the next press: it is replaced. Before, any set sheet request
    /// counted as "up" and every issuer was dropped silently from then on.
    func testAPendingRequestThatIsNotOnScreenIsReplaced() {
        let shell = ShellState(launchArguments: [])   // no window: nothing can be on screen
        shell.request = .history(habitID: secondID, day: Date())
        XCTAssertNil(shell.sheetOnScreen)

        XCTAssertTrue(shell.issue(.weeklyReviewButton, isPro: true))
        XCTAssertEqual(shell.request, .weeklyReview(week: nil), "replaced, not swallowed")
    }

    /// What is on screen follows each sheet's appearance and disappearance, the replaced one's
    /// late disappearance included; and a dismissal clears only the request that was shown, so
    /// the review Continue set in the paywall's place survives the paywall's dismissal.
    func testWhatIsOnScreenAndWhatADismissalClears() {
        let shell = ShellState(launchArguments: [])
        let paywall = ShellRequest.paywall(trigger: .weeklyReview, resume: .weeklyReview(week: nil))
        let review = ShellRequest.weeklyReview(week: nil)

        shell.request = paywall
        shell.sheetAppeared(paywall)
        XCTAssertEqual(shell.sheetOnScreen, paywall)

        // Continue: the resume is set first, the paywall's dismissal arrives after it.
        shell.continueAfterUnlock(resume: review)
        shell.sheetDismissed()
        XCTAssertEqual(shell.request, review, "a late dismissal of the paywall does not clear the review")

        // The review appears before the paywall's disappearance is reported.
        shell.sheetAppeared(review)
        shell.sheetDisappeared(paywall)
        XCTAssertEqual(shell.sheetOnScreen, review, "the paywall's late disappearance leaves the review")

        // The review closed: dismissed, then gone.
        shell.sheetDismissed()
        XCTAssertNil(shell.request)
        shell.sheetDisappeared(review)
        XCTAssertNil(shell.sheetOnScreen, "nothing on screen blocks the next press")

        // The usual order for Continue: the dismissal first, then the resume.
        shell.request = paywall
        shell.sheetAppeared(paywall)
        shell.sheetDismissed()
        XCTAssertNil(shell.request)
        shell.continueAfterUnlock(resume: review)
        XCTAssertEqual(shell.request, review)
    }

    /// Finding 2 (Pro at a cold start): `isPro` reads false until the entitlements load, so ⇧⌘R
    /// then latches the paywall with the review to resume. When the entitlement arrives from
    /// elsewhere the paywall closes itself — and must still resume (`onEntitled`, which the shell
    /// wires to the same `continueAfterUnlock` as Continue). Unit-level: no DEBUG `isPro` seam
    /// exists in StoreService (W2's file), so the arrival's rule is pinned here and the resume it
    /// drives is the shell call above; the hosted wiring is ContentView's `shellPaywall`.
    func testAnEntitlementFromElsewhereClosesThePaywallAndResumes() {
        typealias R = ProPaywallView.EntitlementResponse
        for phase in [PaywallPhase.loading, .loadFailed(.noProducts), .ready, .restore(.nothingFound), .purchaseFailed] {
            XCTAssertEqual(ProPaywallView.entitlementArrived(phase: phase, isPurchasing: false, isRestoring: false),
                           R.closeAndResume, "\(phase): from elsewhere, close and resume")
            XCTAssertEqual(ProPaywallView.entitlementArrived(phase: phase, isPurchasing: true, isRestoring: false),
                           R.stay, "\(phase): its own purchase answers it (unlocked + Continue)")
            XCTAssertEqual(ProPaywallView.entitlementArrived(phase: phase, isPurchasing: false, isRestoring: true),
                           R.stay, "\(phase): its own restore answers it")
        }
        XCTAssertEqual(ProPaywallView.entitlementArrived(phase: .pending, isPurchasing: false, isRestoring: false),
                       R.unlockInPlace, "Ask to Buy approved: unlocked in place, Continue resumes")
        for phase in [PaywallPhase.purchasing, .unlocked] {
            XCTAssertEqual(ProPaywallView.entitlementArrived(phase: phase, isPurchasing: false, isRestoring: false),
                           R.stay, "\(phase)")
        }

        // The resume it runs: the shell's paywall, latched before the entitlements loaded.
        let shell = ShellState(launchArguments: [])
        XCTAssertTrue(shell.issue(.weeklyReviewButton, isPro: false), "Pro, but not loaded yet")
        guard case .paywall(_, let resume)? = shell.request else { return XCTFail("the paywall was latched") }
        shell.sheetAppeared(shell.request!)
        shell.sheetDismissed()                       // the paywall closes itself
        shell.continueAfterUnlock(resume: resume)    // onEntitled
        XCTAssertEqual(shell.request, .weeklyReview(week: nil), "ends on the review, as 1.4.1 did")
    }

    /// The Monday that starts last week, local time: what Today's card passes.
    private func lastWeeksMonday() throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        let thisWeek = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: Date())?.start)
        return try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: thisWeek))
    }

    /// An export request is the Mac menu's (W6): written first, then a save panel. It is never a
    /// sheet here.
    func testAnExportRequestIsNotPresentedAsASheet() async throws {
        let shell = ShellState(launchArguments: [])
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        shell.request = .export(.csv)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(host?.presentedViewController)
        XCTAssertEqual(shell.request, .export(.csv), "left for its own presenter")
        XCTAssertEqual(ShellRequest.Export.csv.file, .csv)
        XCTAssertEqual(ShellRequest.Export.json.file, .ownerBackup)
    }

    // MARK: - Settings, shown again

    /// Settings' Reminders rows are copies of NotificationService, read when the view is created.
    /// The 1.3.x `switch` created Settings on every visit; the shell keeps it, so the rows are read
    /// again each time it is shown — and reading writes nothing back (W5 review). Each step is
    /// another window, or the Settings app, changing something while this window shows Today.
    ///
    /// The last step is the write-back that hurts: the reminder switched on elsewhere, then
    /// permission revoked. A copied "on" handed to the toggle's handler asks for permission, is
    /// refused, bounces the toggle off and switches the reminder off for every window.
    ///
    /// Read off the accessibility tree: a switch's value is "1" or "0", and the time is matched by
    /// its digits, which the short time keeps in every language the app has ("7:00 AM", "7:00",
    /// "오전 7:00").
    func testSettingsRereadsItsReminderRowsEachTimeItIsShownAndWritesNothingBack() async throws {
        let scratch = ScratchDefaults("shell.reminders")
        notificationDefaults = scratch
        let center = RecordingCenter()
        let service = NotificationService(center: center, defaults: scratch.defaults)
        service.isReminderEnabled = true   // at the default 20:00, the morning one off
        center.status = .denied            // switched on, then refused in the Settings app
        NotificationService.testOverride = service

        let daily = appLocalized("Daily Reminder")
        let morning = appLocalized("Morning Motivation")   // its label goes on: ", Daily at 8:00 AM"
        let warning = appLocalized("Notifications are disabled. Go to Settings → Stride to enable.")
        let onFooter = appLocalized("You'll receive a reminder to check your habits at the time above.")

        let shell = ShellState(launchArguments: [])
        shell.selection = .settings
        let window = try await hostShell(shell)
        let switchValue = { (prefix: String) -> String? in
            self.elements(in: window) { $0.accessibilityLabel?.hasPrefix(prefix) == true }.first?.accessibilityValue
        }
        let showsSeven = { () -> Bool in
            !self.elements(in: window) { $0.accessibilityLabel?.contains("7:00") == true }.isEmpty
        }
        try await scrollToTop(daily, in: window)
        try await waitUntil("on at 20:00, the morning one off, and the warning") {
            switchValue(daily) == "1" && switchValue(morning) == "0" && !showsSeven()
                && self.count(labeled: warning, in: window) == 1
        }

        // Notifications allowed again in the Settings app. The check used to set the warning,
        // never clear it.
        try await showToday(shell, in: window)
        center.status = .authorized
        shell.selection = .settings
        try await waitUntil("the warning is gone") {
            self.count(labeled: warning, in: window) == 0 && self.count(labeled: onFooter, in: window) == 1
        }

        // Another window moves the reminder to 07:00 and switches the morning one on.
        try await showToday(shell, in: window)
        service.reminderHour = 7
        service.isMorningMotivationEnabled = true
        var events = center.events
        shell.selection = .settings
        try await waitUntil("07:00, the morning one on") { showsSeven() && switchValue(morning) == "1" }
        try await Task.sleep(for: .milliseconds(500))   // time for a write-back to happen
        XCTAssertEqual(center.events, events, "nothing written back: no reschedule")
        XCTAssertEqual(service.reminderHour, 7)
        XCTAssertTrue(service.isMorningMotivationEnabled)

        // Another window switches the reminder off.
        try await showToday(shell, in: window)
        service.isReminderEnabled = false
        shell.selection = .settings
        try await waitUntil("the reminder shows off") {
            switchValue(daily) == "0" && !showsSeven() && self.count(labeled: onFooter, in: window) == 0
        }

        // Another window switches it on again, and then permission is revoked.
        try await showToday(shell, in: window)
        service.isReminderEnabled = true
        center.status = .denied
        events = center.events
        shell.selection = .settings
        try await waitUntil("on, with the warning") {
            switchValue(daily) == "1" && self.count(labeled: warning, in: window) == 1
        }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(center.events, events, "no permission request, no reschedule")
        XCTAssertTrue(service.isReminderEnabled, "the reminder is still on, for every window")
        XCTAssertEqual(switchValue(daily), "1", "and the switch did not bounce off")
    }

    /// Moves the window to Today and waits until Settings is hidden (out of the accessibility
    /// tree), so the next change is made while it is not showing.
    private func showToday(_ shell: ShellState, in window: UIWindow) async throws {
        shell.selection = .today
        try await waitUntil("Today is showing") {
            self.count(labeled: appLocalized("New Habit"), in: window) == 1
                && self.count(labeled: appLocalized("Daily Reminder"), in: window) == 0
        }
    }

    // MARK: - Re-anchoring

    /// Midnight passes with Today open since yesterday: the shell moves it to the new day, and the
    /// title still says Today — of the new day.
    func testTheDayChangeReanchorsToday() async throws {
        let shell = ShellState(launchArguments: [])
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        shell.todayDate = yesterday
        shell.todayAnchor = yesterday   // "today" when the screen was last anchored
        _ = try await hostShell(shell)
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
        XCTAssertEqual(shell.todayTitle, appLocalized("Today"), "yesterday's Today, before the change")

        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        try await waitUntil("re-anchored to the new day") { Calendar.current.isDateInToday(shell.todayDate) }
        XCTAssertTrue(Calendar.current.isDateInToday(shell.todayAnchor))
        XCTAssertEqual(shell.todayTitle, appLocalized("Today"))
    }

    /// The bug TodaySelection exists for, on the path the 1.3.x `switch` covered by recreating
    /// TodayView: launched on Stats yesterday, Today never created, opened today. It must open on
    /// today, not credit check-ins to yesterday.
    func testOpeningTodayReanchorsItEvenIfItWasNeverCreated() async throws {
        let shell = ShellState(launchArguments: ["Stride", "-tab", "1"])
        XCTAssertEqual(shell.selection, .stats)
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        shell.todayDate = yesterday
        shell.todayAnchor = yesterday
        _ = try await hostShell(shell)
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }
        XCTAssertNil(shell.tabCreations[.today])
        XCTAssertFalse(Calendar.current.isDateInToday(shell.todayDate), "precondition: still yesterday")

        shell.selection = .today
        try await waitUntil("re-anchored as Today opens") { Calendar.current.isDateInToday(shell.todayDate) }
        try await waitUntil("Today is created") { shell.tabCreations[.today] == 1 }
    }

    /// Within the same day re-anchoring writes nothing — not the day, not the anchor, not an equal
    /// value. Every activation of the scene and every switch to Today calls it, and Observation
    /// reports an assignment whether or not the value changed, so a write here redraws every view
    /// that reads the day each time; the guard in `reanchor` exists for that.
    ///
    /// Watched by Observation itself, and with the anchor asserted: a day picked in the strip
    /// stays picked whether `reanchor` runs, skips or is gone, so the day alone proves nothing
    /// (W5 review). From just after one midnight to just before the next, on a calendar and clock
    /// of the test's own: the most a day can stretch.
    func testReanchorWithinTheDayWritesNothing() throws {
        let anchor = try instant(day: 14, 0, 0, 30)
        let lateThatDay = try instant(day: 14, 23, 59, 30)
        let pickedInTheStrip = try instant(day: 11, 9, 0)
        for picked in [anchor, pickedInTheStrip] {   // today showing, and a day picked
            let shell = ShellState(launchArguments: [], now: anchor)
            shell.todayDate = picked
            let wrote = expectation(description: "a write to Today's day or its anchor")
            wrote.isInverted = true
            withObservationTracking {
                _ = shell.todayDate
                _ = shell.todayAnchor
            } onChange: {
                wrote.fulfill()
            }
            shell.reanchor(now: lateThatDay, calendar: Self.calendar)
            wait(for: [wrote], timeout: 0.1)
            XCTAssertEqual(shell.todayDate, picked)
            XCTAssertEqual(shell.todayAnchor, anchor, "the anchor stays where it was")
        }
    }

    /// A minute apart on the clock, a day apart on the calendar: the anchor moves to the new day,
    /// Today with it when today was showing, and a day picked in the strip stays picked. The
    /// guard is on the calendar day, not on elapsed time, which would let this minute through.
    func testReanchorAcrossMidnightMovesTheAnchor() throws {
        let lastMinute = try instant(day: 14, 23, 59, 30)
        let firstMinute = try instant(day: 15, 0, 0, 30)

        let showingToday = ShellState(launchArguments: [], now: lastMinute)
        showingToday.reanchor(now: firstMinute, calendar: Self.calendar)
        XCTAssertEqual(showingToday.todayDate, firstMinute, "today was showing: the new today is")
        XCTAssertEqual(showingToday.todayAnchor, firstMinute)

        let picked = try instant(day: 12, 9, 0)
        let showingPicked = ShellState(launchArguments: [], now: lastMinute)
        showingPicked.todayDate = picked
        showingPicked.reanchor(now: firstMinute, calendar: Self.calendar)
        XCTAssertEqual(showingPicked.todayDate, picked, "still in the week strip: still picked")
        XCTAssertEqual(showingPicked.todayAnchor, firstMinute)
    }

    /// The re-anchoring tests' calendar: one zone whatever the machine's, and not UTC+9, the zone
    /// this project's machine runs in and the one that hides day-boundary bugs best.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }()

    /// An instant in October 2026 on `calendar`.
    private func instant(day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) throws -> Date {
        try XCTUnwrap(Self.calendar.date(from: DateComponents(year: 2026, month: 10, day: day,
                                                              hour: hour, minute: minute, second: second)))
    }

    // MARK: - The review's at-risk tap (RELEASE-1.5.0.md D6)

    /// `focusOnToday`: the review's request goes, Today is selected and re-anchored to today (a
    /// day picked in the strip is let go), and the focus names the habit. `consumeTodayFocus`
    /// returns it once and clears it. Within the same day with today showing, the day and the
    /// anchor are not written (Observation reports every assignment).
    func testFocusOnTodayDismissesTheReviewSelectsTodayAndIsConsumedOnce() throws {
        let morning = try instant(day: 14, 9, 0)
        let evening = try instant(day: 16, 21, 0)
        let habitID = UUID()

        let shell = ShellState(launchArguments: [], platform: .iOS, now: morning)
        shell.selection = .stats
        shell.todayDate = try instant(day: 13, 9, 0)   // a day picked in Today's strip
        shell.request = .weeklyReview(week: nil)
        shell.focusOnToday(habitID: habitID, now: evening, calendar: Self.calendar)
        XCTAssertNil(shell.request, "the review is dismissed")
        XCTAssertEqual(shell.selection, .today)
        XCTAssertEqual(shell.todayDate, evening, "today, not the picked day")
        XCTAssertEqual(shell.todayAnchor, evening)
        XCTAssertEqual(shell.todayFocusHabitID, habitID)
        XCTAssertTrue(shell.isCreated(.today))

        XCTAssertEqual(shell.consumeTodayFocus(), habitID)
        XCTAssertNil(shell.todayFocusHabitID)
        XCTAssertNil(shell.consumeTodayFocus(), "acted on once")

        // Today already showing today: only the focus is written.
        let later = try instant(day: 16, 22, 0)
        let wrote = expectation(description: "a write to Today's day or its anchor")
        wrote.isInverted = true
        withObservationTracking {
            _ = shell.todayDate
            _ = shell.todayAnchor
        } onChange: {
            wrote.fulfill()
        }
        let other = UUID()
        shell.focusOnToday(habitID: other, now: later, calendar: Self.calendar)
        wait(for: [wrote], timeout: 0.1)
        XCTAssertEqual(shell.todayFocusHabitID, other, "a second tap names its own habit")
        XCTAssertEqual(shell.todayDate, evening)
    }

    /// The tap through the real shell: the review the shell presents (on this week, where "At
    /// risk this week" is) closes, the window lands on Today with the focus set, and nothing is
    /// written to the store. A habit due as many times as the week has days left, with no
    /// check-in yet, is at risk on any day of it (every day left needed, the goal still within
    /// reach).
    func testTheReviewsAtRiskTapLandsOnTodayAndWritesNothing() async throws {
        let swim = Habit(name: "Shell Probe Swim")
        swim.schedule = .timesPerWeek
        // At risk on any weekday: nothing done yet and a goal of exactly the days left this week
        // (today through Sunday), so every day left is needed and the goal is still within reach
        // (owed == daysLeft, RELEASE-1.5.0.md D7). A fixed 7 is out of reach after Monday, and
        // out of reach is not at risk.
        let todayNumber = HabitStats.dayNumber(ofKey: HabitCalendar.dayKey(forInstant: Date()))
        swim.timesPerWeek = WeeklyReviewMath.WeekRange(containingDay: todayNumber).sundayNumber - todayNumber + 1
        swim.sortOrder = 2
        swim.createdAt = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -30, to: Date()))
        context.insert(swim)
        try context.save()
        let counts = try storeCounts()
        let stamps = try storeStamps()

        let shell = ShellState(launchArguments: [])
        shell.selection = .stats
        _ = try await hostShell(shell)
        try await waitUntil("Stats is created") { shell.tabCreations[.stats] == 1 }
        let thisMonday = WeeklyReviewMath.weekRange(containing: Date(), in: .current).monday
        shell.request = .weeklyReview(week: thisMonday)
        try await waitUntil("the review is presented") { self.host?.presentedViewController != nil }
        let sheet = try XCTUnwrap(host?.presentedViewController)
        var tap: NSObject?
        try await waitUntil("Swim at risk") {
            tap = self.elements(in: sheet.view) { self.identifier(of: $0) == "review.atRisk.\(swim.id.uuidString)" }.first
            return tap != nil
        }
        XCTAssertTrue(try XCTUnwrap(tap).accessibilityActivate(), "the tap")
        // Read at once: Today consumes the focus as soon as it can (V3).
        XCTAssertEqual(shell.todayFocusHabitID, swim.id)
        XCTAssertEqual(shell.selection, .today)
        XCTAssertNil(shell.request)
        XCTAssertTrue(Calendar.current.isDateInToday(shell.todayDate))

        try await waitUntil("the review closes") { self.host?.presentedViewController == nil }
        XCTAssertEqual(shell.selection, .today)
        XCTAssertTrue(shell.todayFocusHabitID == nil || shell.todayFocusHabitID == swim.id)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try storeCounts(), counts)
        XCTAssertEqual(try storeStamps(), stamps, "every updatedAt unchanged")
    }

    private func storeCounts() throws -> [Int] {
        [try context.fetchCount(FetchDescriptor<Habit>()), try context.fetchCount(FetchDescriptor<HabitRecord>()),
         try context.fetchCount(FetchDescriptor<HabitGroup>())]
    }

    private func storeStamps() throws -> [PersistentIdentifier: Date?] {
        var stamps: [PersistentIdentifier: Date?] = [:]
        for h in try context.fetch(FetchDescriptor<Habit>()) { stamps[h.persistentModelID] = h.updatedAt }
        for r in try context.fetch(FetchDescriptor<HabitRecord>()) { stamps[r.persistentModelID] = r.updatedAt }
        for g in try context.fetch(FetchDescriptor<HabitGroup>()) { stamps[g.persistentModelID] = g.updatedAt }
        return stamps
    }

    // MARK: - Selection

    /// The sidebar's selection is never empty, and never a place the platform has no row for: the
    /// Mac's keep-alive stack has no Settings slot, so landing there is Today (as `-tab 2` is).
    func testTheSelectionAlwaysNamesAPlaceTheShellHas() {
        let mac = ShellState(launchArguments: ["Stride", "-tab", "2"], platform: .macOS)
        XCTAssertEqual(mac.selection, .today)
        XCTAssertTrue(mac.opensSettingsAtLaunch)
        mac.selection = .settings
        XCTAssertEqual(mac.selection, .today)
        XCTAssertTrue(mac.isCreated(.today))

        let iPad = ShellState(launchArguments: ["Stride", "-tab", "2"], platform: .iOS)
        XCTAssertEqual(iPad.selection, .settings)
        XCTAssertFalse(iPad.opensSettingsAtLaunch)
        XCTAssertEqual(iPad.visited, [.settings])
        iPad.selection = .stats
        XCTAssertEqual(iPad.visited, [.settings, .stats])
    }

    // MARK: - Statistics' scope (RELEASE-1.5.1.md D1)

    /// `statsHabitID` is a shim over `statsScope`: it reads and writes `.habit`; All and a group
    /// read as no habit; nil goes back to no pick (the first habit).
    func testTheStatsHabitShimReadsAndWritesAHabitScope() {
        let shell = ShellState(launchArguments: [])
        XCTAssertNil(shell.statsScope)
        XCTAssertNil(shell.statsHabitID)
        shell.statsHabitID = secondID
        XCTAssertEqual(shell.statsScope, .habit(secondID))
        XCTAssertEqual(shell.statsHabitID, secondID)
        shell.statsScope = .all
        XCTAssertNil(shell.statsHabitID, "All is no habit")
        shell.statsScope = .group(UUID())
        XCTAssertNil(shell.statsHabitID, "a group is no habit")
        shell.statsHabitID = nil
        XCTAssertNil(shell.statsScope)
    }

    /// Launch anchors still land on a habit: `-statsHabit` (applied through the shim, as
    /// `StrideApp.openLaunchHistory` does) picks that habit's chip and detail, where the sweep's
    /// `-statsScrollTo detail|…` anchors are; with no pick Statistics shows the first habit, as
    /// before 1.5.1 (the All chip is never the default).
    func testLaunchAnchorsStillLandOnAHabit() async throws {
        let shell = ShellState(launchArguments: [])
        shell.statsHabitID = StrideApp.launchStatsHabitID(arguments: ["Stride", "-statsHabit", second], in: context)
        XCTAssertEqual(shell.statsScope, .habit(secondID))
        shell.selection = .stats
        let window = try await hostShell(shell)
        _ = try await element(labeled: appLocalized("\(second), selected"), in: window)
        try await waitUntil("the habit's detail card") {
            !self.elements(in: window) { self.identifier(of: $0) == HabitDetailStatsCard.editHistoryIdentifier }.isEmpty
        }

        shell.statsScope = nil
        _ = try await element(labeled: appLocalized("\(first), selected"), in: window)
        XCTAssertEqual(count(labeled: appLocalized("\(appLocalized("All")), selected"), in: window), 0,
                       "All is not the default")
    }

    /// `-openStats all|group:<name>` (D9, `StrideApp.launchStatsScope`): All, or that group; a
    /// name no group has, a bare name and a missing value ask for nothing.
    func testOpenStatsPicksAllOrAGroup() throws {
        let health = HabitGroup(name: "Health", sortOrder: 0)
        context.insert(health)
        try context.save()
        func scope(_ arguments: [String]) -> StatsScope? {
            StrideApp.launchStatsScope(arguments: ["Stride", "-demo"] + arguments, in: context)
        }
        XCTAssertEqual(scope(["-openStats", "all"]), .all)
        XCTAssertEqual(scope(["-openStats", "group:Health"]), .group(health.id))
        XCTAssertNil(scope(["-openStats", "group:Mind"]))
        XCTAssertNil(scope(["-openStats", "Health"]))
        XCTAssertNil(scope(["-openStats"]))
        XCTAssertNil(scope([]))
    }

    // MARK: - Hosting

    /// ContentView as the app shows it (over this test's store, in the picked language's locale),
    /// in a window of its own on the host app's scene, key and visible so SwiftUI presents its
    /// sheets — at regular width: an iPhone host is compact, and the override is what the split
    /// view and ContentView's branch both read.
    private func hostShell(_ shell: ShellState) async throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(
            ContentView(shell: shell)
                .modelContainer(container)
                .environment(\.locale, LanguageManager.shared.locale ?? .current)))
        host.traitOverrides.horizontalSizeClass = .regular
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        self.host = host
        try await waitUntil("the regular-width branch: a split view, not the tab bar") { Self.containsSplitView(host) }
        return window
    }

    /// Whether `controller` holds the split view NavigationSplitView builds — the regular branch.
    private static func containsSplitView(_ controller: UIViewController) -> Bool {
        if controller is UISplitViewController { return true }
        return controller.children.contains { containsSplitView($0) }
    }

    /// The place `tab` is showing: its toolbar item is the window's only one of the two, and the
    /// other tab's content is not in the accessibility tree.
    private func expectShowing(_ tab: ShellTab, in window: UIWindow,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let newHabit = appLocalized("New Habit")
        let weeklyReview = appLocalized("Weekly Review")
        // Today's row and Stats' chip for the same habit: each exists only in its own tab.
        let todayRow = appLocalized("\(first), not completed")
        let statsChip = appLocalized("\(first), selected")
        let (shownItem, hiddenItem) = tab == .today ? (newHabit, weeklyReview) : (weeklyReview, newHabit)
        let (shownContent, hiddenContent) = tab == .today ? (todayRow, statsChip) : (statsChip, todayRow)

        try await waitUntil("\(tab)'s toolbar item and content") {
            self.count(labeled: shownItem, in: window) == 1 && self.count(labeled: shownContent, in: window) >= 1
                && self.count(labeled: hiddenItem, in: window) == 0 && self.count(labeled: hiddenContent, in: window) == 0
        }
        XCTAssertEqual(count(labeled: shownItem, in: window), 1, "exactly one primary action", file: file, line: line)
        XCTAssertEqual(count(labeled: hiddenItem, in: window), 0, "the hidden tab's toolbar item is withdrawn",
                       file: file, line: line)
        XCTAssertEqual(count(labeled: hiddenContent, in: window), 0, "the hidden tab is accessibility-hidden",
                       file: file, line: line)
    }

    /// Closes the presented sheet as a swipe does: UIKit dismisses it and tells the presentation
    /// controller's delegate (SwiftUI), which clears what presented it.
    private func dismissSheet() async throws {
        let sheet = try XCTUnwrap(host?.presentedViewController)
        let controller = sheet.presentationController
        sheet.dismiss(animated: false)
        if let controller { controller.delegate?.presentationControllerDidDismiss?(controller) }
        try await waitUntil("the sheet is gone") { self.host?.presentedViewController == nil }
    }

    /// Scrolls the list holding the element labelled `label` until that element is at its top, so
    /// the rows under it are on screen: a List builds only the cells it shows, and only those are
    /// in the accessibility tree.
    private func scrollToTop(_ label: String, in window: UIWindow) async throws {
        var target: NSObject?
        try await waitUntil("the list is laid out") { !self.scrollableViews(in: window).isEmpty }
        for _ in 0..<40 {
            target = firstElement(labeled: label, in: window)
            if target != nil { break }
            // Not built yet: half a screen further down, in every list that scrolls.
            for scrollView in scrollableViews(in: window) {
                let y = min(scrollView.contentOffset.y + scrollView.bounds.height / 2, maxOffset(of: scrollView))
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let element = try XCTUnwrap(target, "an element labelled “\(label)” in a list")
        let frame = element.accessibilityFrame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let scrollView = try XCTUnwrap(scrollableViews(in: window).last {
            $0.convert($0.bounds, to: nil).contains(center)
        }, "the list holding “\(label)”")
        let top = scrollView.convert(scrollView.bounds, to: nil).minY + scrollView.adjustedContentInset.top
        let y = min(max(scrollView.contentOffset.y + frame.minY - top - 8, -scrollView.adjustedContentInset.top),
                    maxOffset(of: scrollView))
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
        try await waitUntil("“\(label)” still on screen") { self.count(labeled: label, in: window) == 1 }
    }

    private func maxOffset(of scrollView: UIScrollView) -> CGFloat {
        max(-scrollView.adjustedContentInset.top,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
    }

    /// The visible scroll views under `root` whose content is taller than they are, outermost first.
    private func scrollableViews(in root: UIView) -> [UIScrollView] {
        guard !root.isHidden, root.alpha > 0 else { return [] }
        var found: [UIScrollView] = []
        if let scrollView = root as? UIScrollView, scrollView.contentSize.height > scrollView.bounds.height + 1 {
            found.append(scrollView)
        }
        for subview in root.subviews { found += scrollableViews(in: subview) }
        return found
    }

    /// The first accessibility element labelled `label` under `root`.
    private func firstElement(labeled label: String, in root: NSObject) -> NSObject? {
        elements(in: root) { $0.accessibilityLabel == label }.first
    }

    /// The distinct accessibility elements labelled `label` under `root`, as VoiceOver would
    /// reach them.
    private func count(labeled label: String, in root: NSObject) -> Int {
        elements(in: root) { $0.accessibilityLabel == label }.count
    }

    /// An element's accessibility identifier, which SwiftUI's elements answer without adopting
    /// UIAccessibilityIdentification in their type (as PaywallRenderTests).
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

    private func element(labeled label: String, in root: NSObject) async throws -> Int {
        var found = 0
        try await waitUntil("an element labelled “\(label)”") {
            found = self.count(labeled: label, in: root)
            return found > 0
        }
        return found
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

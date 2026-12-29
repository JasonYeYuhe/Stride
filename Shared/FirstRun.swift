import Foundation

/// The first run's rules (1.5.3): pick up to three habits, then one question about an evening
/// reminder. Who sees it, what may be picked, and which buttons still count. A pure value, so
/// StrideTests pins it host-less; `FirstRunModel` (the app) does what it decides.
///
/// Two rules carry the weight:
/// - **Nothing is written before the last button, and that button works once.** `begin()` is the
///   latch: on the Mac the system's permission prompt is not modal, so the sheet stays clickable
///   while it is up.
/// - **A returning user's account never receives starter habits.** The screens are not shown over
///   a store with habits or a stored session (it survives a reinstall in the Keychain), and a
///   sign-in while they are up ends them (`end()`), even in the middle of a finish.
struct FirstRun: Equatable, Sendable {
    /// Kept from the four pages it replaces, so nobody who saw those sees this.
    static let completedKey = "stride_onboarding_completed"

    static let maxPicks = 3

    /// The habits offered, by `HabitTemplate.name`, in the order shown and saved. All but Drink
    /// Water (8 glasses) are done with one check-in.
    static let templateNames = ["Exercise", "Read 30min", "Meditate", "Write Journal", "Stretch", "Drink Water"]

    // MARK: Who sees it

    enum Decision: Equatable, Sendable {
        case show
        /// Not shown. `marksCompleted`: this device is past its first run without having seen it,
        /// so the flag is set (the review prompt waits for it too, `ReviewPromptRule`).
        case skip(marksCompleted: Bool)
    }

    /// - Parameter habitCount: every habit in the opened store, archived ones included; nil when
    ///   the store could not be counted, which shows nothing and settles nothing.
    static func decision(completed: Bool, habitCount: Int?, hasStoredSession: Bool) -> Decision {
        if completed { return .skip(marksCompleted: false) }
        guard let habitCount else { return .skip(marksCompleted: false) }
        return habitCount > 0 || hasStoredSession ? .skip(marksCompleted: true) : .show
    }

    /// Whether the second screen has anything to ask: only while the system never asked, and no
    /// Daily Reminder is on. Otherwise Continue finishes.
    static func asksAboutReminder(permissionUndecided: Bool, dailyReminderOn: Bool) -> Bool {
        permissionUndecided && !dailyReminderOn
    }

    // MARK: The screens

    enum Screen: String, Sendable { case habits, reminder }

    /// What opens over Today once the first run is gone.
    enum FollowUp: Equatable, Sendable { case newHabit, signIn }

    private(set) var screen = Screen.habits
    private(set) var picks: Set<String> = []
    /// A button's work is under way: no other button counts.
    private(set) var isBusy = false
    /// Closed, or closing: nothing counts any more.
    private(set) var isOver = false

    /// The picks in the order shown.
    var orderedPicks: [String] { Self.templateNames.filter(picks.contains) }

    func canToggle(_ name: String) -> Bool {
        guard !isBusy, !isOver, screen == .habits, Self.templateNames.contains(name) else { return false }
        return picks.contains(name) || picks.count < Self.maxPicks
    }

    mutating func toggle(_ name: String) {
        guard canToggle(name) else { return }
        if picks.remove(name) == nil { picks.insert(name) }
    }

    var canContinue: Bool { !picks.isEmpty && !isBusy && !isOver }

    /// Continue, Turn on or Not now: true once, until `showReminder`, `saveFailed` or the end.
    mutating func begin() -> Bool {
        guard canContinue else { return false }
        isBusy = true
        return true
    }

    /// Continue's work found a question to ask.
    mutating func showReminder() {
        guard !isOver else { return }
        isBusy = false
        screen = .reminder
    }

    /// The save failed: the screen stays, and its buttons work again.
    mutating func saveFailed() { isBusy = false }

    mutating func back() {
        guard !isBusy, !isOver else { return }
        screen = .habits
    }

    /// Skip, Create my own, Sign in: drops the picks and ends, unless a finish is under way.
    mutating func leave() -> Bool {
        guard !isBusy else { return false }
        return end(droppingPicks: true)
    }

    /// Ends it, once. `droppingPicks`: a sign-in while it was up, which may come in the middle of
    /// a finish; the finish then finds nothing to save.
    @discardableResult
    mutating func end(droppingPicks: Bool) -> Bool {
        guard !isOver else { return false }
        if droppingPicks { picks = [] }
        isOver = true
        isBusy = false
        return true
    }
}

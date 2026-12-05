import Foundation
import Observation

/// Where a notification's tap waits for a window (RELEASE-1.5.1.md D4, reviews R2, R3, R9).
///
/// `NotificationActionHandler` is the center's delegate and has no window: it cannot reach a
/// `ShellState`. So it posts the route here, and the active window's ContentView takes it
/// (`ReviewTapDelivery`). Three rules keep a tap from ever turning into a later surprise:
/// - **One entry.** A second tap replaces the first; nothing queues.
/// - **Stamped on receipt, valid for `lifetime` (10 s).** An entry nobody took in time is dropped
///   when it is next looked at, so a review never opens long after the tap — on the Mac, a click
///   with no main window open activates the app, no window takes the entry, and it expires.
/// - **Taken once.** `take(_:)` clears the entry whether or not it was still valid.
///
/// The app's one inbox is `shared`, filled by the handler (or DEBUG's `-reviewNotification`) and
/// read by ContentView; a cold launch from the tap fills it before any window exists, and the
/// window's observer takes it once it is up. Tests make their own over an injected clock.
///
/// In Shared, not the app's sources, so StrideTests pins the expiry host-less; nothing outside
/// the app posts to it or reads it (the widget compiles it and never uses it).
@MainActor
@Observable
final class ShellInbox {
    static let shared = ShellInbox()

    /// How long an entry is valid after it was received (D4: 10 seconds).
    static let lifetime: TimeInterval = 10

    /// One posted route, stamped when it was received. `id` tells a replacement from the entry a
    /// window started on.
    struct Entry: Equatable, Sendable {
        let id: Int
        let route: NotificationRoute
        let received: Date
    }

    /// The entry, valid or not: observed by the window (`.task(id: entry?.id)`), which asks
    /// `current()` before acting on it.
    private(set) var entry: Entry?

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var lastID = 0

    /// - Parameter clock: the time of receipt and of each look; tests inject theirs.
    init(clock: @escaping () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Replaces whatever is here with `route`, stamped now.
    func post(_ route: NotificationRoute) {
        lastID &+= 1
        entry = Entry(id: lastID, route: route, received: clock())
    }

    /// Whether `entry` is still valid now: received less than `lifetime` ago. A receipt "in the
    /// future" (the clock was set back since) is not valid either: its age cannot be known.
    func isValid(_ entry: Entry) -> Bool {
        let age = clock().timeIntervalSince(entry.received)
        return age >= 0 && age < Self.lifetime
    }

    /// The entry while it is valid; an expired one is dropped here.
    func current() -> Entry? {
        guard let entry else { return nil }
        guard isValid(entry) else {
            self.entry = nil
            return nil
        }
        return entry
    }

    /// Takes the entry `id`: its route while it is still valid, nil once it expired. Cleared
    /// either way, so it is acted on once. Nil, and nothing cleared, when `id` was replaced by a
    /// newer post meanwhile: that one is its own window pass's.
    func take(_ id: Int) -> NotificationRoute? {
        guard let entry, entry.id == id else { return nil }
        self.entry = nil
        return isValid(entry) ? entry.route : nil
    }
}

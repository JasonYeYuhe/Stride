import Foundation

/// In-process notifications (`NotificationCenter.default`) that tie two windows of the app
/// together where the source of truth is not observable.
extension Notification.Name {
    /// The Daily Reminder was switched on or off, or its time moved, by anything other than
    /// Settings' own rows: Today's reminder offer above all (RELEASE-1.5.1.md D8.6, Argon 7 of
    /// 1.5.0). NotificationService is not observable, and the Mac's Settings window stays open
    /// beside the main window, so its `@State` copies kept saying "off" after Today's offer had
    /// turned the reminder on. Settings re-reads the service when this is posted
    /// (`SettingsView.refreshReminderSettings`, which never writes back what it reads).
    ///
    /// Posted by NotificationService (on the main thread) where `isReminderEnabled` and
    /// `reminderTime` change. No `userInfo`: observers read the service.
    static let strideDailyReminderDidChange = Notification.Name("StrideDailyReminderDidChange")
}

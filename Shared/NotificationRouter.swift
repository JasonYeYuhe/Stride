import Foundation

/// What a response to a habit reminder asks for (RELEASE-1.4.0.md D4). Never a habit KIND.
///
/// The first draft returned `.checkIn(id, .markDone | .addOne)`, read off the action. The design
/// review (2026-10-10, "stale-category-addone-untoggles-binary") showed why that is unsafe: a
/// banner's category is fixed when it is scheduled, and a delivered one keeps it
/// (`UNNotificationContent.categoryIdentifier` is read-only), while the habit's kind can change
/// afterwards — an edit on this device, or a pull from another. The natural code for that payload
/// was `case .addOne: tap`, and `tap` on a habit that has since become yes/no and is already done
/// DELETES the day's record, and the tombstone takes it off every device. So the route says only
/// "check in" or "snooze"; what a check-in writes is decided from the habit as it is now, by
/// `HabitCheckIn.fromReminder`, which can never delete.
enum NotificationRoute: Equatable, Sendable {
    /// Mark Done (yes/no category) or Add 1 (count category). `day` is the day a snooze carried
    /// (`userInfo["day"]`), nil on an original reminder; `ReminderDay.resolve` turns either into
    /// the day to credit.
    case checkIn(habitID: UUID, day: Date?)
    /// Snooze 1 Hour. `day` as above: a snooze of a snooze copies it forward.
    case snooze(habitID: UUID, day: Date?)
    /// The default tap on the Monday review notification (RELEASE-1.5.1.md D4): open the review of
    /// the week before the delivery day's week (`NotificationRouter.reviewedWeek(delivered:calendar:)`).
    /// `delivered` is `response.notification.date`, never the time of the tap, so last Monday's
    /// banner tapped a week late still opens the week it announced (review R9). Writes nothing.
    case weeklyReview(delivered: Date)
    /// Not one of ours, or not something to write: the default tap on a habit reminder (it only
    /// opens the app), a dismiss, the evening and morning reminders, a 1.3.x request with no
    /// userInfo, an unknown category, a missing, malformed or non-canonical habit id.
    case none
}

/// Maps a notification response to a `NotificationRoute`. Pure: the identifiers and the payload
/// in, the route out, so StrideTests pins the whole matrix host-less (D7). The delegate
/// (`NotificationActionHandler`, Stride/Sources) is a thin shim over it.
///
/// It does not import UserNotifications. It needs none of its symbols: anything that is not one
/// of the three action identifiers below routes to `.none`, which is exactly what the default tap
/// (`UNNotificationDefaultActionIdentifier`) and a dismiss (`UNNotificationDismissActionIdentifier`)
/// must do. StrideTests imports the framework and feeds the real constants through, so a change
/// in their values cannot turn them into a check-in. The one exception (1.5.1, D4) is the review
/// category, whose default tap opens the review: that identifier is spelled out
/// (`defaultTapAction`) and pinned to the framework's constant by the tests.
enum NotificationRouter {
    // MARK: Categories — one per habit kind at scheduling time (the button title differs)

    /// A yes/no habit's reminder: Mark Done, Snooze 1 Hour.
    static let binaryCategory = "stride.habit.binary"
    /// A count habit's reminder: Add 1, Snooze 1 Hour.
    static let countCategory = "stride.habit.count"
    /// The Monday review notification (`ReminderPlan.reviewIdentifier`, RELEASE-1.5.1.md D4): no
    /// action buttons; only its default tap routes, to `.weeklyReview`.
    static let reviewCategory = "stride.review"

    // MARK: Actions

    /// "Mark Done" (binary category).
    static let markDoneAction = "stride.habit.action.markDone"
    /// "Add 1" (count category).
    static let addOneAction = "stride.habit.action.addOne"
    /// "Snooze 1 Hour" (both categories).
    static let snoozeAction = "stride.habit.action.snooze"
    /// The system's default tap (`UNNotificationDefaultActionIdentifier`), spelled out because this
    /// file does not import UserNotifications; NotificationRouterTests pins it to the constant.
    /// Only the review category acts on it: on a habit reminder it still only opens the app.
    static let defaultTapAction = "com.apple.UNNotificationDefaultActionIdentifier"

    /// The keys of a habit reminder's `userInfo`.
    enum UserInfoKey {
        /// The habit's `id.uuidString` — canonical, upper case, as `UUID.uuidString` writes it.
        static let habitID = "habitId"
        /// On a snooze only: the `yyyy-MM-dd` day the original reminder was for — what
        /// `ReminderDay.resolve` gave when Snooze was tapped (`ReminderDay.string(for:)`), so a
        /// snooze of a snooze copies it forward while it is still creditable. It is the banner's
        /// day, not an override: a stale one credits today, as a stale reminder does.
        static let day = "day"
    }

    /// - Parameter delivered: `response.notification.date`. Only the review's route reads it; nil
    ///   (a caller that has none) routes the review's tap to `.none`, never to a week guessed
    ///   from the clock.
    static func route(actionIdentifier: String, categoryIdentifier: String,
                      userInfo: [AnyHashable: Any], delivered: Date? = nil) -> NotificationRoute {
        // The review: its default tap only. Its userInfo carries nothing (D4), so none is read.
        if categoryIdentifier == reviewCategory {
            guard actionIdentifier == defaultTapAction, let delivered else { return .none }
            return .weeklyReview(delivered: delivered)
        }
        // Otherwise only our two habit categories. The evening and morning reminders have none (""); a category
        // a later build adds is not this build's to act on.
        guard categoryIdentifier == binaryCategory || categoryIdentifier == countCategory,
              let habitID = habitID(from: userInfo)
        else { return .none }
        switch actionIdentifier {
        case markDoneAction, addOneAction:
            // Either check-in action, in either category: the category only proves the button was
            // a check-in. Which write it becomes is the habit's CURRENT kind's business
            // (`HabitCheckIn.fromReminder`), never the button's — see `NotificationRoute`.
            return .checkIn(habitID: habitID, day: day(from: userInfo))
        case snoozeAction:
            return .snooze(habitID: habitID, day: day(from: userInfo))
        default:
            return .none
        }
    }

    /// The habit id, only in the canonical form `uuidString` writes: a String, upper case.
    /// `UUID(uuidString:)` alone also takes lower case, which no request of ours ever carries, so a
    /// lower-case id means the payload did not come from this app's scheduler (a hand-made
    /// `simctl push`, a future format) and nothing is written for it.
    static func habitID(from userInfo: [AnyHashable: Any]) -> UUID? {
        guard let string = userInfo[UserInfoKey.habitID] as? String,
              let id = UUID(uuidString: string), id.uuidString == string
        else { return nil }
        return id
    }

    /// The day a snooze carried, as a day-key, or nil: absent (an original reminder), not a String,
    /// or not a canonical `yyyy-MM-dd` between 1970 and 2100 (`DataBackup.dayKey`, the same
    /// range-checked parser a backup's days go through — "2026-02-30" and "2026-9-5" are refused,
    /// never rolled over). A bad value falls back to the delivered day (`ReminderDay.resolve`), it
    /// never writes a bogus one.
    ///
    /// Every day a 1.4.1 snooze carries is Gregorian (`HabitCalendar.dayCalendar`, X2). One a
    /// snooze from an older build carries on a non-Gregorian device (0008-10-15) is refused here,
    /// and an Ethiopic one that parses (2019-02-05) is neither today nor yesterday: either way the
    /// check-in goes to the delivered day or today, never to the stray key.
    static func day(from userInfo: [AnyHashable: Any]) -> Date? {
        (userInfo[UserInfoKey.day] as? String).flatMap(DataBackup.dayKey)
    }

    // MARK: The review's week (RELEASE-1.5.1.md D4)

    /// The Monday day-key of the week the review notification delivered at `delivered` announces:
    /// the week before the delivery day's Monday week, the delivery day being its local date in
    /// `calendar` (the user's). Monday 09:00 opens the week that ended the night before; a banner
    /// delivered on any other day (after a zone change, say) opens the last whole week before that
    /// day's week.
    ///
    /// Keyed with `HabitCalendar.dayKey(forInstant:)` (`WeeklyReviewMath.today(now:calendar:)`),
    /// never `dayKey(for:)` or `WeeklyReviewMath.weekRange(containing:in:)`, which keep an exact UTC
    /// midnight as a day-key: Sunday 16:00 PST is 00:00Z of Monday, and would open the week it falls
    /// in instead of the one before (WeeklyReviewMath.swift, `openingWeek`'s note). The result is a
    /// day-key (a `WeekRange.monday`), what `ShellRequest.weeklyReview(week:)` takes.
    static func reviewedWeek(delivered: Date, calendar: Calendar) -> Date {
        let day = HabitStats.dayNumber(ofKey: WeeklyReviewMath.today(now: delivered, calendar: calendar))
        return WeeklyReviewMath.WeekRange(containingDay: day).previous.monday
    }
}

import Foundation

/// Statistics' Overview of a set of habits (RELEASE-1.5.1.md D1): All (every active habit) or one
/// group (its active members). Every number comes from the members' `HabitStats`, read once per
/// render from StatsCache, so the Overview is exactly its members' cached stats.
///
/// - **30-day rate:** the mean of the members' non-nil `countedRate(days: 30)` (D1, "One rate,
///   defined once"). Each ranked member carries its own, so the Overview's rate is the mean of the
///   numbers printed under it (gate 2).
/// - **Its change:** against the 30 days before (`countedRate(days: 30, endingDaysAgo: 30)`), over
///   only the members whose two windows both have a rate (at least `minimumMembersForRateChange`,
///   one, so a one-habit group shows its change as the strength change does): a member with no
///   previous window never makes the set look better (review R5).
/// - **Mean strength** now, and **its change** over 30 days (`strengthDelta30`) over only the
///   members old enough for that change to be a change: `strengthDelta30` of a habit younger than
///   its window is everything it has gained (HabitScore.swift, `Series.delta`).
/// - **Members ranked by strength,** highest first, ties by name, then `id`.
/// - **The 8-week trend:** for each of the last 8 Monday weeks (this one last, as the Trend card),
///   the members' mean weekly counted rate (`countedRate(ofWeekStarting:)`, the Weekly Review's
///   section rule); nil for a week with no counted member, which is not drawn.
///
/// Shared/ rules (as `WeeklyReviewMath`): pure values, no SwiftUI, no fetch, no user-facing text,
/// no `appCalendar`. Days are UTC day-keys, as `HabitStats` holds them. Archived habits are never
/// passed in: the caller filters them, as every surface does.
enum OverviewMath {

    /// One habit of the set. `HabitStats` carries neither the id nor the name, so the caller
    /// pairs them (the ranking's tie-break and the chip a row's tap selects).
    struct Member {
        let id: UUID
        let name: String
        let stats: HabitStats

        init(id: UUID, name: String, stats: HabitStats) {
            self.id = id
            self.name = name
            self.stats = stats
        }

        /// The habit's own fields, read once.
        init(habit: Habit, stats: HabitStats) {
            self.init(id: habit.id, name: habit.name, stats: stats)
        }
    }

    /// One row under the Overview.
    struct RankedMember: Equatable {
        let id: UUID
        /// `HabitStats.strength`, 0…1 (printed 0–100 by `HabitScore.displayValue`).
        let strength: Double
        /// Its own `countedRate(days: 30)`; nil: nothing counted yet (printed as a dash, and left
        /// out of the Overview's mean, as it is out of the rate).
        let rate: Double?
    }

    /// One bar of the 8-week trend.
    struct TrendWeek: Equatable {
        let week: WeeklyReviewMath.WeekRange
        /// The members' mean counted rate that week; nil when no member had one (not drawn).
        let rate: Double?
    }

    struct Overview: Equatable {
        /// The mean of the members' non-nil 30-day counted rates, 0…1.
        let rate: Double
        /// The mean 30-day rate less the mean of the 30 days before, both over the members that had
        /// begun by the first of those 60 days (`hasWholePreviousWindow`) only (−1…1); nil when
        /// fewer than `minimumMembersForRateChange` (one) qualify.
        let rateChange: Double?
        /// The members' mean strength now, 0…1.
        let strength: Double
        /// The mean of `strengthDelta30` over the members `isOldEnoughForStrengthChange` (−1…1);
        /// nil when none is.
        let strengthChange: Double?
        /// Every member, strongest first; ties by name, then `id`.
        let ranking: [RankedMember]
        /// The last `trendWeeks` Monday weeks, oldest first, this week last.
        let trend: [TrendWeek]
    }

    enum Outcome: Equatable {
        /// No member has a counted day in the 30-day window (no members, or only habits that had
        /// not begun, or begun today and not done yet): one line instead of numbers (D1).
        case empty
        case overview(Overview)
    }

    /// The window of the rate and of its comparison (D1).
    static let rateDays = 30
    /// The change of the rate is shown only over at least this many members with both windows (D1).
    /// One, as the strength change: a group of one habit shows that habit's change (integrator
    /// review of G1, 2026-12-05).
    static let minimumMembersForRateChange = 1
    /// How far back the strength change looks (`HabitStats.strengthDelta30`).
    static let strengthChangeDays = 30
    /// The trend's length, as the Trend card's (`HabitStats.weeklyStrength`, 8 weeks).
    static let trendWeeks = 8

    /// The Overview of `members` as of the day-key `today` (the day their stats were built for:
    /// `DailyProgress.today(now:calendar:)`, as Today and StatsCache key it).
    static func overview(of members: [Member], today: Date) -> Outcome {
        let rates = members.map { $0.stats.countedRate(days: rateDays) }
        guard let rate = mean(rates) else { return .empty }

        // The change of the rate: only members with both windows, the one before whole (review
        // R5, Gemini N6).
        var now: [Double] = [], before: [Double] = []
        for (member, current) in zip(members, rates) {
            guard let current, hasWholePreviousWindow(member.stats, today: today),
                  let previous = member.stats.countedRate(days: rateDays, endingDaysAgo: rateDays)
            else { continue }
            now.append(current)
            before.append(previous)
        }
        let rateChange: Double? = now.count >= minimumMembersForRateChange
            ? average(now) - average(before) : nil

        let strengths = members.map(\.stats.strength)
        let strength = average(strengths)
        let deltas = members.filter { isOldEnoughForStrengthChange($0.stats) }.map(\.stats.strengthDelta30)
        let strengthChange: Double? = deltas.isEmpty ? nil : average(deltas)

        let ranking = members.indices
            .map { (member: members[$0], strength: strengths[$0], rate: rates[$0]) }
            .sorted { a, b in
                // By the strength as printed, so two rows that read the same are in name order,
                // never in the order of decimals the user cannot see.
                let sa = HabitScore.displayValue(a.strength), sb = HabitScore.displayValue(b.strength)
                if sa != sb { return sa > sb }
                switch a.member.name.localizedStandardCompare(b.member.name) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return a.member.id.uuidString < b.member.id.uuidString
                }
            }
            .map { RankedMember(id: $0.member.id, strength: $0.strength, rate: $0.rate) }

        return .overview(Overview(rate: rate, rateChange: rateChange, strength: strength,
                                  strengthChange: strengthChange, ranking: ranking,
                                  trend: trend(of: members, today: today)))
    }

    /// The last `trendWeeks` Monday weeks ending with the one containing `today`, oldest first,
    /// each the members' mean `countedRate(ofWeekStarting:)` (nil: no member counted that week).
    static func trend(of members: [Member], today: Date) -> [TrendWeek] {
        let thisWeek = WeeklyReviewMath.WeekRange(containingDay: HabitStats.dayNumber(ofKey: today))
        return (0..<trendWeeks).reversed().map { back in
            let week = WeeklyReviewMath.WeekRange(containingDay: thisWeek.mondayNumber - 7 * back)
            return TrendWeek(week: week, rate: mean(members.map { $0.stats.countedRate(ofWeekStarting: week.monday) }))
        }
    }

    /// Whether `strengthDelta30` is a change and not the habit's whole gain: its strength walk
    /// reaches `strengthChangeDays` days before its last walked day (today once done, else
    /// yesterday), so the score it compares against is one the habit had, not the 0 before its
    /// start. A habit is "at least 30 days old" in that sense (D1).
    static func isOldEnoughForStrengthChange(_ stats: HabitStats) -> Bool {
        stats.strengthSeries.scores.count > strengthChangeDays
    }

    /// Whether the habit had begun by the first day of the 30 days before the rate's window (60
    /// days ending today). `countedRate(days:endingDaysAgo:)` clamps to `startDay`, so a habit 31
    /// days old has a "previous window" of one day, and its first missed day read as a change of
    /// +100 points (Gemini N6, 2026-12-08). A member younger than that is left out of the change.
    static func hasWholePreviousWindow(_ stats: HabitStats, today: Date) -> Bool {
        HabitStats.dayNumber(ofKey: stats.startDay) <= HabitStats.dayNumber(ofKey: today) - 2 * rateDays + 1
    }

    private static func mean(_ values: [Double?]) -> Double? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : average(known)
    }

    private static func average(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}

import Foundation
import SwiftData

/// The Weekly Review's notes of the week (RELEASE-1.5.1.md D5): every live note a user wrote on a
/// day of the week, for the review's habits, the kept record's first.
///
/// **One fetch (review R8).** The week's records come from ONE `FetchDescriptor`
/// (`fetchDescriptor(for:)`, a date range over the week's seven day-keys), not from
/// `HabitCheckIn.liveRecords(of:onDays:)`, which walks every record of a habit and asks the store
/// once per habit (HabitCheckIn.swift:379-388, HabitStats.swift:308-325). What the store returns
/// is what is live — pending inserts in, pending deletes out, and a record another context or
/// process deleted and saved left out — which is HabitStats' ghost rule (HabitStats.swift:14-17,
/// `LiveRecords.persistentIDs`): a record counts only when the fetch returned it.
///
/// **Which habit a record is.** A `HabitRecord` has no link back to its habit (Habit.swift:
/// 289-334: only `Habit.records` holds the relationship), so the fetch alone cannot say. Each
/// review habit's `records` is matched against the fetched set by `persistentModelID`, which
/// reading never faults, and only a matched record's fields are read: a ghost's attributes are
/// never touched (reading them can be fatal, HabitStatsParityTests' note on SwiftData).
///
/// **Every live note, the kept record's first.** Two live records on one day can carry different
/// notes until a setter merges them (HabitCheckIn.swift:29-36). The day's kept record is the one
/// `HabitRecord.outranks` picks (the record HabitStats reads and a merge keeps); its note comes
/// first, then every other live note of that day that differs, in `outranks` order, so no note a
/// user wrote is hidden. A text is listed once (compared with its surrounding whitespace and
/// newlines trimmed, and listed trimmed); an empty or whitespace-only note is not listed.
///
/// **The dot is not changed here.** History's dot keeps meaning "a live record that day has a
/// non-empty note" (`HabitStats.hasNote(on:)`), so it marks exactly these days, except a day whose
/// only note is whitespace: it has a dot and nothing to list.
///
/// Shared/ rules: no SwiftUI, no user-facing text, no `appCalendar`. Days are UTC day-keys.
/// Reads only: nothing is written (Data safety 5).
enum WeeklyReviewNotes {

    /// One habit's notes on one day.
    struct DayNotes: Equatable {
        let habitID: UUID
        /// The day-key (UTC midnight).
        let day: Date
        /// The kept record's note (trimmed); nil when it has none, or only whitespace.
        let kept: String?
        /// The other live notes of the day that differ from `kept` and from each other, trimmed,
        /// in `HabitRecord.outranks` order.
        let others: [String]

        /// Every note of the day, the kept record's first. Never empty.
        var all: [String] { (kept.map { [$0] } ?? []) + others }
    }

    /// The fetch for `week`'s records: every record whose day-key is in Monday 00:00Z … Sunday
    /// (the next Monday 00:00Z excluded). Every record, not only noted ones: the day's kept record
    /// is decided among all of its live records, and it may be the one without a note.
    static func fetchDescriptor(for week: WeeklyReviewMath.WeekRange) -> FetchDescriptor<HabitRecord> {
        let start = week.monday, end = week.next.monday
        return FetchDescriptor<HabitRecord>(predicate: #Predicate { $0.date >= start && $0.date < end })
    }

    /// The week's notes of `habits`, by day, then in `habits`' order.
    ///
    /// - Parameters:
    ///   - habits: the review's habits (not archived), in the review's order: each one's id and
    ///     its `records` as loaded (ghosts included; they are matched against `fetched`).
    ///   - fetched: what `fetchDescriptor(for: week)` returned: the week's live records.
    ///   - week: the week; a fetched record outside it is ignored.
    ///   - today: the review's today (a day-key). A day after it is left out, as the strip draws it
    ///     as a future day and History's dot and window stop at today: a record keyed tomorrow (made
    ///     in a zone ahead, or synced from one) listed a note History would open on today, where an
    ///     edit wrote it to the future day (Gemini N2, 2026-12-08).
    static func notes(of habits: [(id: UUID, records: [HabitRecord])], fetched: [HabitRecord],
                      week: WeeklyReviewMath.WeekRange, through today: Date) -> [DayNotes] {
        let last = min(week.sundayNumber, HabitStats.dayNumber(ofKey: today))
        let live = Set(fetched.lazy.filter { !$0.isDeleted }.map(\.persistentModelID))
        var result: [(day: Int, order: Int, notes: DayNotes)] = []
        for (order, habit) in habits.enumerated() {
            var byDay: [Int: [HabitRecord]] = [:]
            for record in habit.records where live.contains(record.persistentModelID) && !record.isDeleted {
                let day = HabitStats.dayNumber(ofKey: record.date)
                guard day >= week.mondayNumber, day <= last else { continue }
                byDay[day, default: []].append(record)
            }
            for (day, records) in byDay {
                guard let notes = dayNotes(of: records, habitID: habit.id, day: day) else { continue }
                result.append((day, order, notes))
            }
        }
        return result.sorted { ($0.day, $0.order) < ($1.day, $1.order) }.map(\.notes)
    }

    /// `notes(of:fetched:week:through:)` for the habits themselves: their ids and `records`.
    static func notes(of habits: [Habit], fetched: [HabitRecord], week: WeeklyReviewMath.WeekRange,
                      through today: Date) -> [DayNotes] {
        notes(of: habits.map { (id: $0.id, records: $0.records) }, fetched: fetched, week: week, through: today)
    }

    /// One day's notes from its live records, or nil when none has a note to list.
    private static func dayNotes(of records: [HabitRecord], habitID: UUID, day: Int) -> DayNotes? {
        let ranked = records.sorted { $0.outranks($1) }
        guard let first = ranked.first else { return nil }
        let kept = listed(first.note)
        var seen = Set(kept.map { [$0] } ?? [])
        var others: [String] = []
        for record in ranked.dropFirst() {
            guard let text = listed(record.note), seen.insert(text).inserted else { continue }
            others.append(text)
        }
        guard kept != nil || !others.isEmpty else { return nil }
        return DayNotes(habitID: habitID, day: HabitStats.key(ofDay: day), kept: kept, others: others)
    }

    /// A note as listed: trimmed of whitespace and newlines; nil when nothing is left.
    private static func listed(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

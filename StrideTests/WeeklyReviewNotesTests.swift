import XCTest
import SwiftData
import Foundation

/// `WeeklyReviewNotes` (RELEASE-1.5.1.md D5): the week's notes from ONE date-range fetch, every
/// live note listed with the kept record's first, identical texts once, whitespace left out,
/// ghosts out, by day then the review's habit order, and nothing written.
///
/// The week is Monday 1 – Sunday 7 June 2026. Records are keyed as the app keys them (UTC
/// midnight), so the zone of the run does not move a note to another day; the suite runs in
/// Tokyo and under `TEST_RUNNER_TZ=America/Los_Angeles` all the same.
@MainActor
final class WeeklyReviewNotesTests: XCTestCase {

    typealias Notes = WeeklyReviewNotes
    typealias DayNotes = WeeklyReviewNotes.DayNotes

    var container: ModelContainer!
    var context: ModelContext!
    let utc = HabitCalendar.utc

    override func setUp() {
        super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
    }

    override func tearDown() {
        container = nil
        context = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func key(_ month: Int, _ day: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private var week: WeeklyReviewMath.WeekRange {
        WeeklyReviewMath.WeekRange(containingDay: HabitStats.dayNumber(ofKey: key(6, 1)))
    }

    private func habit(_ name: String, kind: HabitKind = .binary) -> Habit {
        let h = Habit(name: name)
        h.habitKind = kind
        h.targetValue = kind == .count ? 8 : 1
        h.createdAt = key(5, 1)
        context.insert(h)
        return h
    }

    @discardableResult
    private func record(_ h: Habit, _ day: Date, note: String?, value: Double = 1,
                        stamp: Date? = nil) -> HabitRecord {
        let r = HabitRecord(date: day, note: note, value: value)
        if let stamp { r.updatedAt = stamp }
        h.records.append(r)
        return r
    }

    private func fetched() throws -> [HabitRecord] {
        try context.fetch(Notes.fetchDescriptor(for: week))
    }

    private func notes(_ habits: [Habit], through today: Date? = nil) throws -> [DayNotes] {
        Notes.notes(of: habits, fetched: try fetched(), week: week, through: today ?? key(6, 7))
    }

    // MARK: - The fetch

    /// Monday 00:00Z through Sunday: the Sunday before and the Monday after are outside.
    func testTheFetchIsTheWeeksSevenDays() throws {
        let read = habit("Read")
        for day in [key(5, 31), key(6, 1), key(6, 4), key(6, 7), key(6, 8)] { record(read, day, note: nil) }
        try context.save()
        XCTAssertEqual(try fetched().map(\.date).sorted(), [key(6, 1), key(6, 4), key(6, 7)])
    }

    // MARK: - Kept first, losing notes shown

    /// Two live records on one day with different notes: the kept one's (`outranks`: the larger
    /// value, then the newer stamp) first, the other under it. None is hidden.
    func testTheKeptRecordsNoteComesFirstAndALosingNoteIsShown() throws {
        let water = habit("Water", kind: .count)
        record(water, key(6, 2), note: "Lost the bottle", value: 3)
        record(water, key(6, 2), note: "Eight glasses", value: 8)
        let read = habit("Read")
        let old = Date(timeIntervalSince1970: 1_780_000_000)
        record(read, key(6, 3), note: "Older stamp", stamp: old)
        record(read, key(6, 3), note: "Newer stamp", stamp: old.addingTimeInterval(60))
        try context.save()
        XCTAssertEqual(try notes([water, read]), [
            DayNotes(habitID: water.id, day: key(6, 2), kept: "Eight glasses", others: ["Lost the bottle"]),
            DayNotes(habitID: read.id, day: key(6, 3), kept: "Newer stamp", others: ["Older stamp"]),
        ])
    }

    /// The kept record has no note (or only whitespace): the losing record's note is still listed.
    func testALosingNoteIsShownWhenTheKeptRecordHasNone() throws {
        let water = habit("Water", kind: .count)
        record(water, key(6, 2), note: "Half-way", value: 4)
        record(water, key(6, 2), note: nil, value: 8)
        record(water, key(6, 3), note: "Later", value: 2)
        record(water, key(6, 3), note: "  \n", value: 8)
        try context.save()
        let listed = try notes([water])
        XCTAssertEqual(listed, [
            DayNotes(habitID: water.id, day: key(6, 2), kept: nil, others: ["Half-way"]),
            DayNotes(habitID: water.id, day: key(6, 3), kept: nil, others: ["Later"]),
        ])
        XCTAssertEqual(listed.map(\.all), [["Half-way"], ["Later"]])
    }

    /// The same text twice is listed once (surrounding whitespace ignored); an empty or
    /// whitespace-only note is not listed; a day with none of them has no entry.
    func testIdenticalTextsOnceAndBlankNotesNever() throws {
        let water = habit("Water", kind: .count)
        record(water, key(6, 2), note: "Ran 5k", value: 8)
        record(water, key(6, 2), note: " Ran 5k\n", value: 3)
        record(water, key(6, 2), note: "Ran 5k", value: 2)
        record(water, key(6, 4), note: "", value: 8)
        record(water, key(6, 5), note: " \t ", value: 8)
        record(water, key(6, 6), note: nil, value: 8)
        try context.save()
        XCTAssertEqual(try notes([water]), [DayNotes(habitID: water.id, day: key(6, 2), kept: "Ran 5k", others: [])])
    }

    // MARK: - Ghosts and other habits

    /// A record another context deleted and saved still looks live in this context's
    /// `habit.records`; the store does not hold it, so the fetch leaves it out and so do the notes
    /// (HabitStats' ghost rule). So does a record deleted and saved here.
    func testGhostsAreLeftOut() throws {
        let read = habit("Read")
        record(read, key(6, 1), note: "Live")
        let elsewhere = record(read, key(6, 2), note: "Deleted on another context")
        let here = record(read, key(6, 3), note: "Deleted here")
        try context.save()

        let other = ModelContext(container)
        let id = elsewhere.id
        let copy = try XCTUnwrap(other.fetch(FetchDescriptor<HabitRecord>(predicate: #Predicate { $0.id == id })).first)
        other.delete(copy)
        try other.save()
        context.delete(here)
        try context.save()

        XCTAssertTrue(read.records.contains { $0.persistentModelID == elsewhere.persistentModelID },
                      "the ghost is still in this context's relationship")
        XCTAssertEqual(try notes([read]), [DayNotes(habitID: read.id, day: key(6, 1), kept: "Live", others: [])])
    }

    /// A record added and not yet saved is live (the fetch includes pending inserts), as it is for
    /// HabitStats.
    func testAPendingRecordCounts() throws {
        let read = habit("Read")
        try context.save()
        record(read, key(6, 5), note: "Not saved yet")
        XCTAssertEqual(try notes([read]), [DayNotes(habitID: read.id, day: key(6, 5), kept: "Not saved yet", others: [])])
    }

    /// Only the review's habits: an archived habit's (not passed in) notes are not listed, though
    /// the fetch returns its records.
    func testOnlyTheGivenHabits() throws {
        let read = habit("Read"), archived = habit("Archived")
        archived.isArchived = true
        record(read, key(6, 1), note: "Mine")
        record(archived, key(6, 1), note: "Not in the review")
        try context.save()
        XCTAssertEqual(try fetched().count, 2)
        XCTAssertEqual(try notes([read]).map(\.habitID), [read.id])
    }

    // MARK: - Order

    /// By day, then the habits' order as given (the review's), whatever order the records came in.
    func testOrderIsDayThenTheGivenHabitOrder() throws {
        let a = habit("A"), b = habit("B")
        record(a, key(6, 6), note: "a6")
        record(b, key(6, 2), note: "b2")
        record(a, key(6, 2), note: "a2")
        record(b, key(6, 7), note: "b7")
        try context.save()
        XCTAssertEqual(try notes([b, a]).map { $0.all[0] }, ["b2", "a2", "a6", "b7"])
        XCTAssertEqual(try notes([a, b]).map { $0.all[0] }, ["a2", "b2", "a6", "b7"])
    }

    // MARK: - Nothing written (Data safety 5)
    /// A day after the review's today is left out (Gemini N2): a record keyed Friday read on
    /// Thursday (made in a zone ahead) is not listed, as the strip draws Friday as a future day and
    /// History would open it on today.
    func testADayAfterTodayIsLeftOut() throws {
        let read = habit("Read")
        record(read, key(6, 4), note: "Thursday")
        record(read, key(6, 5), note: "Tokyo Friday")
        try context.save()
        XCTAssertEqual(try notes([read], through: key(6, 4)).map(\.all), [["Thursday"]])
        XCTAssertEqual(try notes([read], through: key(6, 5)).map(\.all), [["Thursday"], ["Tokyo Friday"]])
        XCTAssertEqual(try notes([read], through: key(6, 20)).count, 2, "a past week: all of it")
    }


    func testReadingTheNotesWritesNothing() throws {
        let water = habit("Water", kind: .count)
        record(water, key(6, 2), note: "One", value: 3)
        record(water, key(6, 2), note: "Two", value: 8)
        try context.save()
        func stamps() -> [UUID: Date?] { Dictionary(uniqueKeysWithValues: water.records.map { ($0.id, $0.updatedAt) }) }
        let before = stamps()
        let count = try context.fetchCount(FetchDescriptor<HabitRecord>())
        _ = try notes([water])
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(stamps(), before)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitRecord>()), count)
    }
}

import XCTest
import SwiftData
import SwiftUI
@testable import Stride

/// Managing groups, hosted (RELEASE-1.5.1.md D3): `GroupEditing`'s rules over an in-memory store,
/// and the editor sheet and the habit editor rendered and read off the accessibility tree.
///
/// - The sheet: a name is required (trimmed, as 1.5.0's `createGroup`), New's colour is the first
///   no group uses, an unchanged Save touches nothing.
/// - New Group is the one Pro action: free and lapsed users get the paywall `.groups`; every other
///   action (rename, recolour, reorder, delete) asks nothing of Pro (data safety 3).
/// - Reorder writes and touches exactly one group, at the midpoint of its new neighbours (review
///   R6); neighbours closer than 0.001 renumber once; equal sortOrders sort by id everywhere.
/// - Delete ungroups and touches every member, archived ones too, deletes, saves, and only then
///   queues the tombstone (1.5.0's rule, unchanged).
/// - A dangling `groupId` (review R7): editing such a habit saves it ungrouped (data safety 7).
@MainActor
final class GroupEditorTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var window: UIWindow?
    private var automation: Bool?
    /// As TodayRenderTests: a hosted view's task can outlive its window, and a context whose
    /// container was released traps.
    private static var retiredContainers: [ModelContainer] = []

    override func setUp() async throws {
        try await super.setUp()
        let schema = Schema([Habit.self, HabitRecord.self, HabitGroup.self])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        context = container.mainContext
    }

    override func tearDown() async throws {
        closeWindow()
        if let automation { AccessibilityAutomation.restore(automation) }
        automation = nil
        if let container { Self.retiredContainers.append(container) }
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// Groups named `names` at sortOrder 0, 1000, 2000…, saved and marked delivered, so a write
    /// shows as pending and as a new stamp.
    private func groups(_ names: [String], orders: [Double]? = nil) throws -> [HabitGroup] {
        let made = names.enumerated().map { index, name in
            HabitGroup(name: name, colorHex: HabitColor.all[index % HabitColor.all.count].hex,
                       sortOrder: orders?[index] ?? Double(index) * 1000)
        }
        for group in made { context.insert(group) }
        try context.save()
        for group in made { group.syncedAt = SyncTimestamp.floorToMillisecond(group.stamp) }
        try context.save()
        return made
    }

    private func pending(_ groups: [HabitGroup]) -> [String] {
        groups.filter(\.isPending).map(\.name)
    }

    // MARK: - The sheet: a name, a colour

    /// Save needs a name: empty and whitespace-only are refused, the rest is trimmed. No length
    /// limit (none before, none added).
    func testTheNameIsRequiredAndTrimmed() {
        XCTAssertNil(GroupEditing.name(from: ""))
        XCTAssertNil(GroupEditing.name(from: "   \n\t"))
        XCTAssertEqual(GroupEditing.name(from: "  Health \n"), "Health")
        let long = String(repeating: "x", count: 500)
        XCTAssertEqual(GroupEditing.name(from: long), long)
    }

    /// Rendered: New opens with an empty name and Save disabled; Edit opens on the group's name,
    /// Save enabled.
    func testTheSheetsSaveIsDisabledWithoutAName() async throws {
        let health = try groups(["Health"])[0]

        var window = try show(GroupEditorSheet(target: .new))
        var save: NSObject?
        try await waitUntil("New's Save") {
            save = self.saveButton(in: window)
            return save != nil
        }
        XCTAssertTrue(try XCTUnwrap(save).accessibilityTraits.contains(.notEnabled), "no name, no Save")

        window = try show(GroupEditorSheet(target: .edit(health)))
        try await waitUntil("Edit's Save enabled") {
            guard let save = self.saveButton(in: window) else { return false }
            return !save.accessibilityTraits.contains(.notEnabled)
        }
        XCTAssertFalse(context.hasChanges, "opening the sheet writes nothing")
    }

    /// New Group's colour: the first of `HabitColor.all` no group uses yet; all used, the first.
    func testNewGroupDefaultsToTheFirstColourNoGroupUses() throws {
        XCTAssertEqual(GroupEditing.defaultColorHex(for: []), HabitColor.all[0].hex)
        let made = try groups(["A", "B"])   // the first two colours
        XCTAssertEqual(GroupEditing.defaultColorHex(for: made), HabitColor.all[2].hex)
        made[0].colorHex = made[0].colorHex.lowercased()
        XCTAssertEqual(GroupEditing.defaultColorHex(for: made), HabitColor.all[2].hex, "hex case does not matter")
        let all = try groups(HabitColor.all.map(\.name))
        XCTAssertEqual(GroupEditing.defaultColorHex(for: all), HabitColor.all[0].hex)
    }

    /// Create puts the group last (max + 1, as before); Edit renames and recolours with one
    /// touch; an unchanged Save touches nothing.
    func testCreateAndEdit() throws {
        let made = try groups(["Health", "Work"])
        let new = try GroupEditing.create(name: "Study", colorHex: HabitColor.all[3].hex, after: made, in: context)
        XCTAssertEqual(new.sortOrder, 1001)
        XCTAssertEqual(GroupEditing.sorted(made + [new]).map(\.name), ["Health", "Work", "Study"])
        XCTAssertFalse(context.hasChanges)

        let stamp = made[0].updatedAt
        XCTAssertFalse(try GroupEditing.update(made[0], name: "Health", colorHex: made[0].colorHex, in: context))
        XCTAssertEqual(made[0].updatedAt, stamp, "nothing changed, nothing touched")
        XCTAssertEqual(pending(made), [])

        XCTAssertTrue(try GroupEditing.update(made[0], name: "Body", colorHex: HabitColor.all[4].hex, in: context))
        XCTAssertEqual(made[0].name, "Body")
        XCTAssertEqual(made[0].colorHex, HabitColor.all[4].hex, "recolour is colorHex")
        XCTAssertNotEqual(made[0].updatedAt, stamp, "plus touch()")
        XCTAssertEqual(pending(made), ["Body"], "only the edited group goes up")
    }

    // MARK: - New Group is the one Pro action

    /// Free and lapsed: the paywall `.groups` (a purchase continues into the sheet). Pro: the
    /// sheet.
    func testNewGroupForAFreeUserOpensThePaywall() {
        XCTAssertEqual(GroupEditing.newGroupStep(isPro: false), .paywall(.groups))
        XCTAssertEqual(GroupEditing.newGroupStep(isPro: true), .editor)
    }

    /// Data safety 3: a lapsed user (nothing here reads Pro) renames, recolours, reorders and
    /// deletes the groups they have.
    func testALapsedUserCanRenameRecolourReorderAndDelete() throws {
        let made = try groups(["Health", "Work", "Study"])
        let run = Habit(name: "Run")
        run.groupId = made[2].id
        context.insert(run)
        try context.save()

        XCTAssertTrue(try GroupEditing.update(made[0], name: "Body", colorHex: HabitColor.all[5].hex, in: context))
        let moved = try GroupEditing.move(GroupEditing.sorted(made), from: [2], to: 0, in: context)
        XCTAssertEqual(moved.map(\.name), ["Study"])
        var deleted: [String] = []
        try GroupEditing.delete(made[1], in: context) { deleted.append($0) }
        let left = GroupEditing.sorted(try context.fetch(FetchDescriptor<HabitGroup>()))
        XCTAssertEqual(left.map(\.name), ["Study", "Body"])
        XCTAssertEqual(deleted, [made[1].id.uuidString])
        XCTAssertEqual(run.groupId, made[2].id, "a member of another group stays")
    }

    // MARK: - Reorder: one row per move (review R6)

    /// Moving a group writes only it, at the midpoint of its new neighbours, and touches only it;
    /// to the top: the first's − 1000; to the bottom: the last's + 1000.
    func testAMoveWritesAndTouchesExactlyOneGroup() throws {
        let made = try groups(["A", "B", "C", "D"])
        let stamps = Dictionary(uniqueKeysWithValues: made.map { ($0.name, $0.updatedAt) })

        // D between A and B.
        var written = try GroupEditing.move(GroupEditing.sorted(made), from: [3], to: 1, in: context)
        XCTAssertEqual(written.map(\.name), ["D"])
        XCTAssertEqual(made[3].sortOrder, 500)
        XCTAssertEqual(GroupEditing.sorted(made).map(\.name), ["A", "D", "B", "C"])
        XCTAssertEqual(pending(made), ["D"], "one row pushes")
        for group in made where group.name != "D" {
            XCTAssertEqual(group.updatedAt, stamps[group.name] ?? nil, "\(group.name) untouched")
        }
        XCTAssertFalse(context.hasChanges, "saved")

        // C to the top, then A to the bottom.
        written = try GroupEditing.move(GroupEditing.sorted(made), from: [3], to: 0, in: context)
        XCTAssertEqual(written.map(\.name), ["C"])
        XCTAssertEqual(made[2].sortOrder, -1000)
        written = try GroupEditing.move(GroupEditing.sorted(made), from: [1], to: 4, in: context)
        XCTAssertEqual(written.map(\.name), ["A"])
        XCTAssertEqual(made[0].sortOrder, 2000)
        XCTAssertEqual(GroupEditing.sorted(made).map(\.name), ["C", "D", "B", "A"])

        // A drop where it was writes nothing.
        XCTAssertEqual(try GroupEditing.move(GroupEditing.sorted(made), from: [1], to: 1, in: context), [])
        XCTAssertEqual(try GroupEditing.move(GroupEditing.sorted(made), from: [1], to: 2, in: context), [])
    }

    /// Neighbours closer than 0.001 (equal sortOrders included: two groups made offline with the
    /// same max + 1) leave no midpoint: every group is renumbered index × 1000, once.
    func testCloseNeighboursRenumberOnce() throws {
        XCTAssertEqual(GroupEditing.plan(moving: [2], to: 1, sortOrders: [0, 0.0005, 1]),
                       .renumber(order: [0, 2, 1]))
        XCTAssertEqual(GroupEditing.plan(moving: [0], to: 2, sortOrders: [1, 2, 2]), .renumber(order: [1, 0, 2]),
                       "between two equal sortOrders")
        XCTAssertEqual(GroupEditing.plan(moving: [2], to: 1, sortOrders: [0, 1, 2]), .one(index: 2, sortOrder: 0.5))
        XCTAssertEqual(GroupEditing.plan(moving: [0], to: 2, sortOrders: [0, .infinity, .infinity]),
                       .renumber(order: [1, 0, 2]), "no midpoint of infinities")

        let tied = try groups(["A", "B", "C"], orders: [0, 1, 1])
        try GroupEditing.move(GroupEditing.sorted(tied), from: [0], to: 2, in: context)
        let order = GroupEditing.sorted(tied)
        XCTAssertEqual(order.map(\.sortOrder), [0, 1000, 2000])
        XCTAssertEqual(order[1].name, "A", "A between the two tied groups")

        // Renumbered, a group already at its index × 1000 is not written.
        let close = try groups(["P", "Q", "R", "S"], orders: [0, 1000, 1000.0004, 3000])
        let written = try GroupEditing.move(GroupEditing.sorted(close), from: [3], to: 2, in: context)
        XCTAssertEqual(GroupEditing.sorted(close).map(\.name), ["P", "Q", "S", "R"])
        XCTAssertEqual(GroupEditing.sorted(close).map(\.sortOrder), [0, 1000, 2000, 3000])
        XCTAssertEqual(Set(written.map(\.name)), ["S", "R"], "only the groups whose number changed")
        XCTAssertEqual(Set(pending(close)), ["S", "R"])
    }

    /// Every group sort breaks a sortOrder tie by id, whatever order the store returns.
    func testEqualSortOrdersSortByID() throws {
        let made = try groups(["A", "B", "C"], orders: [5, 5, 5])
        let byID = made.sorted { $0.id.uuidString < $1.id.uuidString }.map(\.name)
        XCTAssertEqual(GroupEditing.sorted(made).map(\.name), byID)
        XCTAssertEqual(GroupEditing.sorted(made.reversed()).map(\.name), byID)
    }

    // MARK: - Delete

    /// Every member — an archived one too — is ungrouped and touched, the group deleted and
    /// saved, and only then the tombstone queued. The confirmation names the active members.
    func testDeleteUngroupsAndTouchesEveryMember() throws {
        let made = try groups(["Health", "Work"])
        let run = Habit(name: "Run"); run.groupId = made[0].id
        let walk = Habit(name: "Walk"); walk.groupId = made[0].id
        let old = Habit(name: "Old"); old.groupId = made[0].id; old.isArchived = true
        let mail = Habit(name: "Mail"); mail.groupId = made[1].id
        for habit in [run, walk, old, mail] { context.insert(habit) }
        try context.save()
        let stamps = [run, walk, old, mail].map(\.updatedAt)
        XCTAssertEqual(GroupEditing.activeMemberCount(of: made[0], in: [run, walk, old, mail]), 2)
        XCTAssertEqual(GroupEditing.deletionQuestion(title: "Health", memberCount: 2),
                       appLocalized("Delete “\("Health")”? Its \(2) habits stay, without a group."))
        XCTAssertEqual(GroupEditing.deletionQuestion(title: "Empty", memberCount: 0),
                       appLocalized("Delete “\("Empty")”?"), "no \"Its 0 habits stay\"")

        var queued: [String] = []
        let id = made[0].id.uuidString
        try GroupEditing.delete(made[0], in: context) { tracked in
            XCTAssertFalse(self.context.hasChanges, "saved before the tombstone is queued")
            queued.append(tracked)
        }
        XCTAssertEqual(queued, [id])
        XCTAssertEqual([run.groupId, walk.groupId, old.groupId], [nil, nil, nil])
        XCTAssertEqual(mail.groupId, made[1].id)
        XCTAssertNotEqual(run.updatedAt, stamps[0], "touched")
        XCTAssertNotEqual(old.updatedAt, stamps[2], "an archived member too")
        XCTAssertEqual(mail.updatedAt, stamps[3])
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitGroup>()).map(\.name), ["Work"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Habit>()).count, 4, "no habit is lost")
    }

    // MARK: - A dangling groupId (review R7, data safety 7)

    func testADanglingGroupIDMapsToNone() throws {
        let made = try groups(["Health"])
        XCTAssertEqual(GroupEditing.liveGroupID(made[0].id, in: made), made[0].id)
        XCTAssertNil(GroupEditing.liveGroupID(UUID(), in: made), "a group deleted elsewhere")
        XCTAssertNil(GroupEditing.liveGroupID(nil, in: made))
    }

    /// The habit editor opened on a habit whose group was deleted on another device saves it
    /// ungrouped, instead of writing the dangling id back.
    func testEditingAHabitWithADanglingGroupSavesItUngrouped() async throws {
        _ = try groups(["Work"])
        let habit = Habit(name: "Run")
        habit.groupId = UUID()   // a group no longer here
        context.insert(habit)
        try context.save()

        let window = try show(AddHabitView(editingHabit: habit))
        var save: NSObject?
        try await waitUntil("Save") {
            save = self.saveButton(in: window).flatMap { $0.accessibilityTraits.contains(.notEnabled) ? nil : $0 }
            return save != nil
        }
        XCTAssertTrue(try XCTUnwrap(save).accessibilityActivate())
        try await waitUntil("saved ungrouped") { habit.groupId == nil && !self.context.hasChanges }
    }

    /// The group deleted while the editor is open (a pulled tombstone, or the Mac's Settings
    /// window): the picker reads None at once (S5), and Save does not write its id back (data
    /// safety 7).
    func testAGroupDeletedWhileTheEditorIsOpenIsNotSavedBack() async throws {
        let work = try groups(["Work"])[0]
        let habit = Habit(name: "Run")
        habit.groupId = work.id
        context.insert(habit)
        try context.save()

        let window = try show(AddHabitView(editingHabit: habit))
        try await waitUntil("the editor loaded") {
            self.saveButton(in: window).map { !$0.accessibilityTraits.contains(.notEnabled) } ?? false
        }
        let picker = { (value: String) in
            !self.elements(in: window) {
                // iOS's menu button speaks both as its label: "Group, Work".
                $0.accessibilityLabel == "\(appLocalized("Group")), \(value)" && $0.accessibilityTraits.contains(.button)
            }.isEmpty
        }
        try await waitUntil("the picker reads Work") { picker("Work") }
        try GroupEditing.delete(work, in: context) { _ in }
        XCTAssertNil(habit.groupId)
        try await waitUntil("the picker reads None") { picker(appLocalized("None")) }
        let deleted = habit.stamp

        var save: NSObject?
        try await waitUntil("Save") {
            save = self.saveButton(in: window).flatMap { $0.accessibilityTraits.contains(.notEnabled) ? nil : $0 }
            return save != nil
        }
        XCTAssertTrue(try XCTUnwrap(save).accessibilityActivate())
        try await waitUntil("saved") { habit.stamp != deleted && !self.context.hasChanges }
        XCTAssertNil(habit.groupId, "not the deleted group's id")
    }

    /// The group deleted while its own editor is open, saved by another context as a sync pull or
    /// the Mac's other window does: the sheet closes, and nothing writes to the deleted group
    /// (third review round, T6).
    func testTheGroupEditorClosesWhenItsGroupIsDeleted() async throws {
        let made = try groups(["Work", "Health"])
        let window = try show(SheetHost(target: .edit(made[0])))
        let presented = { window.rootViewController?.presentedViewController }
        try await waitUntil("the editor") { presented() != nil && (presented()?.isBeingPresented == false) }
        try GroupEditing.delete(made[0], in: context) { _ in }
        try await waitUntil("the editor closed") { presented() == nil }
        let left = try context.fetch(FetchDescriptor<HabitGroup>())
        XCTAssertEqual(left.map(\.name), ["Health"])
        XCTAssertFalse(context.hasChanges)
    }

    /// Presents the editor as Today and Settings do: a sheet on an item.
    private struct SheetHost: View {
        @State var target: GroupEditorTarget?
        var body: some View {
            Text(verbatim: "host").sheet(item: $target) { GroupEditorSheet(target: $0) }
        }
    }

    // MARK: - Hosting

    /// `view` over this test's store, in the picked language's locale, in a window of its own on
    /// the host app's scene (replacing any earlier one), with the accessibility tree built.
    private func show<V: View>(_ view: V) throws -> UIWindow {
        closeWindow()
        if automation == nil {
            automation = try XCTUnwrap(AccessibilityAutomation.enable(), "the accessibility runtime's automation switch")
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: AnyView(
            view
                .modelContainer(container)
                .environment(\.locale, LanguageManager.shared.locale ?? .current)))
        window.makeKeyAndVisible()
        self.window = window
        return window
    }

    private func closeWindow() {
        guard let window else { return }
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        window.windowScene?.windows.first { $0 !== window }?.makeKey()
        self.window = nil
    }

    /// The navigation bar's Save, enabled or not.
    private func saveButton(in window: UIWindow) -> NSObject? {
        elements(in: window) {
            $0.accessibilityLabel == appLocalized("Save") && $0.accessibilityTraits.contains(.button)
        }.first
    }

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

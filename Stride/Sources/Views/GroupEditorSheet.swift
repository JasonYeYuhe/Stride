import SwiftUI
import SwiftData

// MARK: - The rules (RELEASE-1.5.1.md D3)

/// Managing groups (RELEASE-1.5.1.md D3): the one place New, Edit, Reorder and Delete write, so
/// Settings, Today's header menu and AddHabitView's picker cannot drift apart. Every action here
/// but New is free; New is Pro (Habit Groups), decided by `newGroupStep(isPro:)`.
@MainActor
enum GroupEditing {

    // MARK: Order

    /// Groups in the order every surface shows them: `sortOrder`, then `id`. The tie-break makes
    /// two groups created offline with the same `max + 1` sort the same way on every device
    /// (before 1.5.1 their order was whatever the store returned).
    static func sorted(_ groups: [HabitGroup]) -> [HabitGroup] {
        groups.sorted(by: precedes)
    }

    static func precedes(_ a: HabitGroup, _ b: HabitGroup) -> Bool {
        if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
        return a.id.uuidString < b.id.uuidString
    }

    // MARK: New and Edit

    /// What New Group does: the sheet for Pro, the paywall `.groups` otherwise (a purchase then
    /// continues into the sheet). Editing, recolouring, reordering and deleting an existing group
    /// ask nothing of Pro: a lapsed user keeps every group and can still manage it (data safety 3).
    enum NewGroupStep: Equatable {
        case editor
        case paywall(PaywallTrigger)
    }

    static func newGroupStep(isPro: Bool) -> NewGroupStep {
        isPro ? .editor : .paywall(.groups)
    }

    /// The name as saved: trimmed, as 1.5.0's `createGroup` trimmed it; nil when nothing is left
    /// (Save is disabled then). No length limit, as before.
    static func name(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// New Group's colour: the first of `HabitColor.all` that no group uses yet, else the first.
    static func defaultColorHex(for groups: [HabitGroup]) -> String {
        let used = Set(groups.map { $0.colorHex.uppercased() })
        return (HabitColor.all.first { !used.contains($0.hex.uppercased()) } ?? HabitColor.all[0]).hex
    }

    /// Inserts and saves a new group at the end (`max + 1`, as 1.5.0's `createGroup`). A failed
    /// save takes it back out — only it: `rollback()` would also throw away whatever else the
    /// context holds unsaved — and throws.
    @discardableResult
    static func create(name: String, colorHex: String, after groups: [HabitGroup],
                       in context: ModelContext) throws -> HabitGroup {
        let order = (groups.map(\.sortOrder).filter(\.isFinite).max() ?? -1) + 1
        let group = HabitGroup(name: name, colorHex: colorHex, sortOrder: order)
        context.insert(group)
        do {
            try context.save()
        } catch {
            context.delete(group)
            throw error
        }
        return group
    }

    /// Renames and recolours `group`: `touch()` only when something changed, so an unchanged
    /// Save pushes nothing. A failed save puts both fields and the stamp back, and throws.
    @discardableResult
    static func update(_ group: HabitGroup, name: String, colorHex: String, in context: ModelContext) throws -> Bool {
        guard group.name != name || group.colorHex != colorHex else { return false }
        let before = (name: group.name, colorHex: group.colorHex, updatedAt: group.updatedAt)
        group.name = name
        group.colorHex = colorHex
        group.touch()
        do {
            try context.save()
        } catch {
            group.name = before.name
            group.colorHex = before.colorHex
            group.updatedAt = before.updatedAt
            throw error
        }
        return true
    }

    // MARK: Reorder (one row per move, review R6)

    /// What a move writes. `.one`: only the moved group (its index in the list as it was) gets
    /// `sortOrder`. `.renumber`: the neighbours were too close (or not finite), so every group is
    /// renumbered `position × 1000` once, in `order` (indices into the list as it was).
    enum MovePlan: Equatable {
        case none
        case one(index: Int, sortOrder: Double)
        case renumber(order: [Int])
    }

    /// The step between neighbours the plan keeps: the first goes the first's − 1000, the last
    /// the last's + 1000, and neighbours closer than `minimumGap` force a renumber.
    static let step = 1000.0
    static let minimumGap = 0.001

    /// The plan for SwiftUI's `.onMove(source, destination)` over groups whose `sortOrders` are in
    /// the order shown (`sorted`). Midpoint of the new neighbours, so a move pushes one row and
    /// cannot overwrite a recolour or rename of another group made on another device.
    static func plan(moving source: IndexSet, to destination: Int, sortOrders: [Double]) -> MovePlan {
        var order = Array(sortOrders.indices)
        order.move(fromOffsets: source, toOffset: destination)
        guard order != Array(sortOrders.indices) else { return .none }
        guard source.count == 1, let moved = source.first, let at = order.firstIndex(of: moved) else {
            return .renumber(order: order)
        }
        let previous = at > 0 ? sortOrders[order[at - 1]] : nil
        let next = at + 1 < order.count ? sortOrders[order[at + 1]] : nil
        let value: Double
        switch (previous, next) {
        case (nil, let next?): value = next - step
        case (let previous?, nil): value = previous + step
        case (let previous?, let next?):
            guard next - previous >= minimumGap else { return .renumber(order: order) }
            value = previous + (next - previous) / 2
        case (nil, nil): return .none
        }
        // A synced sortOrder of ±infinity or NaN has no midpoint: renumber.
        guard value.isFinite, previous.map({ value > $0 }) ?? true, next.map({ value < $0 }) ?? true else {
            return .renumber(order: order)
        }
        return .one(index: moved, sortOrder: value)
    }

    /// Applies `.onMove` to `groups` (as shown, `sorted`) and saves. Returns the groups it wrote:
    /// one, or every group whose number changed on a renumber. A failed save puts every value and
    /// stamp back, and throws.
    @discardableResult
    static func move(_ groups: [HabitGroup], from source: IndexSet, to destination: Int,
                     in context: ModelContext) throws -> [HabitGroup] {
        let before = groups.map { (group: $0, sortOrder: $0.sortOrder, updatedAt: $0.updatedAt) }
        var written: [HabitGroup] = []
        switch plan(moving: source, to: destination, sortOrders: groups.map(\.sortOrder)) {
        case .none:
            return []
        case .one(let index, let sortOrder):
            let group = groups[index]
            group.sortOrder = sortOrder
            group.touch()
            written = [group]
        case .renumber(let order):
            for (position, index) in order.enumerated() {
                let group = groups[index]
                let value = Double(position) * step
                guard group.sortOrder != value else { continue }
                group.sortOrder = value
                group.touch()
                written.append(group)
            }
        }
        do {
            try context.save()
        } catch {
            for row in before {
                row.group.sortOrder = row.sortOrder
                row.group.updatedAt = row.updatedAt
            }
            throw error
        }
        return written
    }

    // MARK: Delete

    /// The habits a deletion leaves without a group: the group's active members, the number the
    /// confirmation names (and Settings' row shows). Archived members are ungrouped too.
    static func activeMemberCount(of group: HabitGroup, in habits: [Habit]) -> Int {
        habits.filter { $0.groupId == group.id && !$0.isArchived }.count
    }

    /// Deletes `group` as Settings always has (1.5.0's `deleteGroup`, unchanged): every member —
    /// archived ones too — is ungrouped and touched, the group deleted, the context saved, and
    /// only then the tombstone queued (`trackDeletion`, `SyncService.trackDeletedGroup`). The
    /// members are fetched here, so a caller showing only active habits (Today) misses none.
    ///
    /// A failed save is taken back, as a habit's deletion is (`SettingsHabitDeletion.delete`):
    /// what the context held unsaved is saved first, so the `rollback()` after a failed delete
    /// takes back only the delete. Left dirty, the next autosave committed the deletion and the
    /// ungrouped members with no tombstone queued, and the server sent the group back (Gemini N1).
    static func delete(_ group: HabitGroup, in context: ModelContext,
                       trackDeletion: (String) -> Void) throws {
        if context.hasChanges { try context.save() }
        let groupID = group.id
        let members = try context.fetch(FetchDescriptor<Habit>()).filter { $0.groupId == groupID }
        for habit in members {
            habit.groupId = nil
            habit.touch()
        }
        let id = group.id.uuidString
        context.delete(group)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        trackDeletion(id)
    }

    // MARK: A dangling groupId (review R7)

    /// The group a habit's editor opens on: its `groupId` when a live group has it, else nil
    /// ("None"). A group deleted on another device left the id behind (before 1.5.1 a pulled
    /// tombstone did not clear it), and the picker has no tag for it, so saving wrote the
    /// dangling id straight back; now the habit is saved ungrouped, as every surface shows it.
    static func liveGroupID(_ id: UUID?, in groups: [HabitGroup]) -> UUID? {
        guard let id, groups.contains(where: { $0.id == id }) else { return nil }
        return id
    }
}

// MARK: - The colour grid

/// `HabitColor.all` as a row of swatches: AddHabitView's grid (1.5.0), shared with the group
/// editor so both pick colours the same way. 44-pt tall targets; VoiceOver reads each colour's
/// name and which one is selected.
struct ColorSwatchGrid: View {
    @Binding var selectedHex: String

    private func isSelected(_ color: HabitColor) -> Bool {
        selectedHex.caseInsensitiveCompare(color.hex) == .orderedSame
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
            ForEach(HabitColor.all) { color in
                let selected = isSelected(color)
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selectedHex = color.hex
                    }
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 32, height: 32)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: selected ? 3 : 0)
                                .shadow(radius: 2)
                        )
                        .scaleEffect(selected ? 1.15 : 1.0)
                        // Height only: eight flexible columns leave ~33pt each on a phone,
                        // so a 44pt minWidth would overflow the row.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(appLocalized(String.LocalizationValue(color.name)))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - The sheet

/// What the group editor opens on: a new group, or an existing one (rename and recolour).
enum GroupEditorTarget: Identifiable, Equatable {
    case new
    case edit(HabitGroup)

    /// By the model's identifier, never its attributes: `.sheet(item:)` reads it again after the
    /// group may have been deleted elsewhere (third review round, T6).
    var id: AnyHashable {
        switch self {
        case .new: return "new"
        case .edit(let group): return group.persistentModelID
        }
    }

    static func == (a: GroupEditorTarget, b: GroupEditorTarget) -> Bool {
        switch (a, b) {
        case (.new, .new): return true
        case (.edit(let x), .edit(let y)): return x.persistentModelID == y.persistentModelID
        default: return false
        }
    }
}

/// New Group and Edit Group (RELEASE-1.5.1.md D3): a name (required, trimmed) and a colour. A
/// sheet, opened only by a tap (rule 4). Whoever presents it has already decided Pro for New
/// (`GroupEditing.newGroupStep`); this sheet asks nothing of Pro.
struct GroupEditorSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var groups: [HabitGroup]

    let target: GroupEditorTarget
    /// Called with the group once it is saved: AddHabitView selects a new one for the habit.
    var onSaved: (HabitGroup) -> Void = { _ in }

    @State private var name = ""
    @State private var colorHex = HabitColor.all[0].hex
    @State private var loaded = false
    @State private var showSaveError = false

    init(target: GroupEditorTarget, onSaved: @escaping (HabitGroup) -> Void = { _ in }) {
        self.target = target
        self.onSaved = onSaved
    }

    /// The Save button's accessibility identifier (hosted tests).
    static let saveIdentifier = "groupEditor.save"
    static let nameIdentifier = "groupEditor.name"

    private var isNew: Bool { target == .new }

    /// Whether the group being edited is no longer in the store.
    private var isGone: Bool {
        guard case .edit(let group) = target else { return false }
        return !groups.contains { $0.persistentModelID == group.persistentModelID }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Group name") {
                    TextField("Group name", text: $name)
                        #if os(macOS)
                        .textFieldStyle(.plain)
                        // The Mac titles a field by its placeholder; named as its section.
                        .accessibilityLabel(Text("Group name"))
                        #endif
                        .accessibilityIdentifier(Self.nameIdentifier)
                }
                Section("Color") {
                    ColorSwatchGrid(selectedHex: $colorHex)
                }
            }
            #if os(macOS)
            // As AddHabitView: the Mac's default .columns style hides the field's box.
            .formStyle(.grouped)
            #endif
            .navigationTitle(isNew ? "New Group" : "Edit Group")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(GroupEditing.name(from: name) == nil)
                        .bold()
                        .accessibilityIdentifier(Self.saveIdentifier)
                }
            }
            .alert("Save Failed", isPresented: $showSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Unable to save changes. Please try again.")
            }
            .onAppear(perform: load)
            // The group deleted while the sheet is open (a sync pull, the Mac's other window):
            // there is nothing left to edit, and writing to the deleted model could trap (T6).
            .onChange(of: groups.map(\.persistentModelID)) { _, _ in
                if isGone { dismiss() }
            }
        }
        #if os(macOS)
        // A grouped Form has no ideal size; the sheet is small (two sections).
        .frame(minWidth: 420, idealWidth: 460, minHeight: 320)
        #endif
    }

    /// Once: a later `onAppear` (the alert closing) must not overwrite what the user typed.
    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target {
        case .new:
            name = ""
            colorHex = GroupEditing.defaultColorHex(for: groups)
        case .edit(let group):
            name = group.name
            colorHex = group.colorHex
        }
    }

    private func save() {
        guard let trimmed = GroupEditing.name(from: name) else { return }
        guard !isGone else { return dismiss() }
        do {
            switch target {
            case .new:
                let group = try GroupEditing.create(name: trimmed, colorHex: colorHex,
                                                    after: groups, in: modelContext)
                onSaved(group)
            case .edit(let group):
                try GroupEditing.update(group, name: trimmed, colorHex: colorHex, in: modelContext)
                onSaved(group)
            }
            dismiss()
        } catch {
            showSaveError = true
            #if DEBUG
            print("Failed to save group: \(error)")
            #endif
        }
    }
}

// MARK: - Delete, asked first

extension View {
    /// The confirmation before a group is deleted (RELEASE-1.5.1.md D3): "Delete “Health”? Its 3
    /// habits stay, without a group." — destructive Delete, and Cancel. `group` is set by the
    /// Delete… action or swipe and cleared when the dialog closes; `memberCount` is the active
    /// members the habits list shows. It closes by itself when the group leaves `groups`, the
    /// caller's query (deleted by a sync pull or the Mac's other window): a deleted model is
    /// neither read nor deleted again (third review round, T6).
    func groupDeletionDialog(_ group: Binding<HabitGroup?>, in groups: [HabitGroup],
                             memberCount: @escaping (HabitGroup) -> Int,
                             onDelete: @escaping (HabitGroup) -> Void) -> some View {
        let asked = group.wrappedValue.flatMap { wanted in
            groups.first { $0.persistentModelID == wanted.persistentModelID }
        }
        return confirmationDialog(
            asked.map { Text(GroupEditing.deletionQuestion(title: $0.name, memberCount: memberCount($0))) }
                ?? Text(verbatim: ""),
            isPresented: Binding(get: { asked != nil },
                                 set: { if !$0 { group.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: asked
        ) { target in
            Button("Delete", role: .destructive) { onDelete(target) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

extension GroupEditing {
    /// The confirmation's words, plural-aware ("Its 1 habit stays", "Its 3 habits stay"); a group
    /// with no active habit asks only "Delete “Health”?" — the catalogs take no "zero" plural form
    /// (LocalizationCatalogTests), and "Its 0 habits stay" says nothing true.
    static func deletionQuestion(title: String, memberCount: Int) -> String {
        guard memberCount > 0 else { return appLocalized("Delete “\(title)”?") }
        return appLocalized("Delete “\(title)”? Its \(memberCount) habits stay, without a group.")
    }
}

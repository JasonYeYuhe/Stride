import SwiftUI
import SwiftData

struct AddHabitView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \HabitGroup.sortOrder) private var groups: [HabitGroup]

    /// Pass an existing habit to enter edit mode; nil = create mode
    var editingHabit: Habit?

    @State private var name = ""
    /// The habit's description (`Habit.note`, RELEASE-1.4.1.md D7): optional, shown as one
    /// secondary line under the name on Today. Synced and backed up as it always was.
    @State private var habitDescription = ""
    @State private var selectedEmoji = "⭐"
    @State private var selectedColor = HabitColor.all[0]
    @State private var showingTemplates = false
    @State private var showSaveError = false
    @State private var reminderEnabled = false
    @State private var reminderTime = Calendar.current.date(from: DateComponents(hour: 20, minute: 0)) ?? Date()
    @State private var kind: HabitKind = .binary
    @State private var targetValue = 1
    @State private var unit = ""
    @State private var schedule: HabitSchedule = .daily
    @State private var timesPerWeek = 3
    @State private var activeDays: Set<Int> = Set(0...6)   // 0=Sun … 6=Sat
    @State private var selectedGroupId: UUID?
    @State private var showingNewGroup = false
    @State private var newGroupName = ""
    @State private var showingPaywall = false
    /// Continue after buying from New Group (RELEASE-1.4.2.md D4, `onUnlock`): the New Group alert
    /// opens once the paywall sheet is gone — from its `onDismiss`, because SwiftUI on iOS drops an
    /// alert raised while a sheet is dismissing (G2-2).
    @State private var continuesToNewGroup = false
    /// Notifications are off for Stride, so a reminder switched on here would never fire.
    @State private var notificationsDenied = false
    /// Save is awaiting the permission prompt; a second tap must not insert the habit twice.
    @State private var isSaving = false
    private var store: StoreService { StoreService.shared }

    private var isEditing: Bool { editingHabit != nil }

    /// The ternary is hoisted out of the interpolation on purpose: nested inside one it would
    /// collapse into a single "%lld%@" key, which no catalog can translate. The bare number is
    /// verbatim — "%lld" is not a phrase anyone translates.
    private var dailyGoalText: Text {
        unit.isEmpty ? Text(verbatim: "\(targetValue)") : Text("\(targetValue) \(unit)")
    }


    /// Hoisted for the same reason: a String-typed ternary inside `Text(_:)` picks the verbatim
    /// overload, so the placeholder would stay English in every language.
    private var previewNameText: Text {
        name.isEmpty ? Text("Your Habit") : Text(name)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isEditing {
                    Section {
                        Button {
                            showingTemplates = true
                        } label: {
                            Label("Browse Templates", systemImage: "square.grid.2x2")
                                .foregroundStyle(.green)
                        }
                    }
                }

                Section("Habit Name") {
                    TextField("e.g., Read 30 minutes", text: $name)
                        #if os(macOS)
                        .textFieldStyle(.plain)
                        // The Mac titles a field by its placeholder, so VoiceOver said "e.g., Read
                        // 30 minutes" (axdump, 1.4.1 gate 10). Named as its section; the
                        // placeholder is still read after the name.
                        .accessibilityLabel(Text("Habit Name"))
                        #endif
                }

                Section("Description") {
                    TextField("e.g., Right after breakfast", text: $habitDescription, axis: .vertical)
                        .lineLimit(1...4)
                        #if os(macOS)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(Text("Description"))
                        #endif
                }

                Section {
                    Picker("Type", selection: $kind) {
                        Text("Yes / No").tag(HabitKind.binary)
                        Text("Measurable").tag(HabitKind.count)
                    }
                    .pickerStyle(.segmented)

                    if kind == .count {
                        Stepper(value: $targetValue, in: 1...1000) {
                            HStack {
                                Text("Daily goal")
                                Spacer()
                                dailyGoalText
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityLabel("Daily goal")
                        .accessibilityValue(dailyGoalText)
                        TextField("Unit (e.g. glasses, min, km)", text: $unit)
                            #if os(macOS)
                            .textFieldStyle(.plain)
                            #endif
                    }
                } header: {
                    Text("Goal")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if kind == .count {
                            Text("Log a number each day and reach your target to complete the habit.")
                        } else {
                            Text("A simple done / not-done check each day.")
                        }
                        if isEditing { rescoresHistoryNote }
                    }
                }

                frequencySection

                groupSection

                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(HabitEmoji.all, id: \.self) { emoji in
                            Button {
                                selectedEmoji = emoji
                            } label: {
                                Text(emoji)
                                    .font(.title2)
                                    .frame(width: 40, height: 40)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(selectedEmoji == emoji ? Color.green.opacity(0.2) : Color.clear)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(selectedEmoji == emoji ? Color.green : Color.clear, lineWidth: 2)
                                    )
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            // No label: the emoji is the label, and VoiceOver speaks its localized name.
                            .accessibilityAddTraits(selectedEmoji == emoji ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Color") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(HabitColor.all) { color in
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    selectedColor = color
                                }
                            } label: {
                                Circle()
                                    .fill(color.color)
                                    .frame(width: 32, height: 32)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.white, lineWidth: selectedColor.hex == color.hex ? 3 : 0)
                                            .shadow(radius: 2)
                                    )
                                    .scaleEffect(selectedColor.hex == color.hex ? 1.15 : 1.0)
                                    // Height only: eight flexible columns leave ~33pt each on a phone,
                                    // so a 44pt minWidth would overflow the row.
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(appLocalized(String.LocalizationValue(color.name)))
                            .accessibilityAddTraits(selectedColor.hex == color.hex ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    HStack(spacing: 14) {
                        Text(selectedEmoji)
                            .font(.title2)
                            // The combined row reads the name alone ("Your Habit", not "⭐, Your
                            // Habit"), as Today, History and Settings' rows already do (N5).
                            .accessibilityHidden(true)
                        previewNameText
                            .font(.body.weight(.medium))
                            .foregroundStyle(name.isEmpty ? .secondary : .primary)
                        Spacer()
                        // Part of the mock-up row, not a state: it must not imply the habit is done.
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(selectedColor.color)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                } header: {
                    Text("Preview")
                }

                Section {
                    Toggle(isOn: $reminderEnabled) {
                        Label("Reminder", systemImage: "bell.fill")
                    }
                    .tint(.green)

                    if reminderEnabled {
                        DatePicker(
                            "Time",
                            selection: $reminderTime,
                            displayedComponents: .hourAndMinute
                        )
                    }
                } header: {
                    Text("Reminder")
                } footer: {
                    // The same footer Settings shows for the Daily Reminder: inline, never an
                    // alert — the system prompt the user just answered was interruption enough.
                    if reminderEnabled && notificationsDenied {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                                .accessibilityHidden(true)
                            Text("Notifications are disabled. Go to Settings → Stride to enable.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if reminderEnabled {
                        Text("You'll receive a daily reminder for this habit.")
                    }
                }
            }
            // Reads the status only — it never prompts. Asking is Save's job, so switching the
            // toggle on and off again cannot raise the system prompt by itself.
            .task(id: reminderEnabled) {
                guard reminderEnabled else { return }
                notificationsDenied = await NotificationService.shared.checkPermission() == .denied
            }
            #if os(macOS)
            // The Mac's default Form style is .columns: a TextField's title moves into a label
            // column, the plain field beside it stays invisible until typed in, and the Section
            // titles land in the content column as loose rows. Grouped is the layout this form is
            // written for: headers above their boxes, the prompt inside the field (gate 10,
            // 2026-10-22).
            .formStyle(.grouped)
            #endif
            .navigationTitle(isEditing ? "Edit Habit" : "New Habit")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                    .bold()
                }
            }
            .onAppear {
                if let habit = editingHabit {
                    name = habit.name
                    habitDescription = habit.note ?? ""
                    selectedEmoji = habit.emoji
                    reminderEnabled = habit.reminderEnabled
                    reminderTime = habit.reminderTimeDate
                    kind = habit.habitKind
                    // Not `max(1, Int(habit.targetValue))`: that trapped on a synced 1e19 or
                    // infinity, the moment the sheet opened. The ceiling is the restore bound, so
                    // a target past the stepper's 1,000 (from an older client or a backup) is
                    // kept as it was when the sheet is saved.
                    targetValue = SafeNumber.wholeNumber(habit.targetValue, in: 1...Int(DataBackup.maxAmount))
                    unit = habit.unit ?? ""
                    schedule = habit.schedule
                    timesPerWeek = max(1, habit.timesPerWeek)
                    activeDays = Self.daySet(from: habit.activeDaysMask)
                    selectedGroupId = habit.groupId
                    if let match = HabitColor.all.first(where: { $0.hex == habit.colorHex }) {
                        selectedColor = match
                    }
                }
            }
        }
        #if os(macOS)
        // A grouped Form has no ideal height either; without this the sheet's size is a guess.
        // 520, as History's, Weekly Review's and Templates': at 620 the sheet was 685 pt tall,
        // and in a minimum-size (700-pt) main window it ended 37 pt below the window's bottom,
        // with Cancel and Save across that edge (RELEASE-1.4.2.md N5). The form scrolls.
        .frame(minWidth: 460, idealWidth: 520, minHeight: 520)
        #endif
        .sheet(isPresented: $showingTemplates) {
            // A picked template is the new habit (D15): this sheet closes with the templates
            // sheet, instead of staying up behind it to save a second, hand-made habit.
            HabitTemplatesView(onAdded: { dismiss() })
        }
        .alert("Save Failed", isPresented: $showSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Unable to save your habit. Please try again.")
        }
        .alert("New Group", isPresented: $showingNewGroup) {
            TextField("Group name", text: $newGroupName)
            Button("Create") { createGroup() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Organize related habits together.")
        }
        .sheet(isPresented: $showingPaywall, onDismiss: {
            guard continuesToNewGroup else { return }
            continuesToNewGroup = false
            newGroupName = ""
            showingNewGroup = true
        }) {
            // Continue dismisses the paywall, then calls this: the alert follows the dismissal.
            ProPaywallView(trigger: .groups, onUnlock: { continuesToNewGroup = true })
        }
    }

    /// A failed save takes the new group back out — only it: `rollback()` would also throw away
    /// whatever else mainContext holds unsaved — and says so, instead of a `try?` that left it
    /// pending for mainContext's next autosave and picked for a habit that was then never saved
    /// with it (RELEASE-1.4.1.md, 2026-10-15 consequences).
    private func createGroup() {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let maxOrder = (groups.map(\.sortOrder).max() ?? -1) + 1
        let group = HabitGroup(name: trimmed, colorHex: selectedColor.hex, sortOrder: maxOrder)
        modelContext.insert(group)
        do {
            try modelContext.save()
            selectedGroupId = group.id
        } catch {
            modelContext.delete(group)
            showSaveError = true
            #if DEBUG
            print("Failed to save new group: \(error)")
            #endif
        }
    }

    /// Permission is settled before anything is saved or dismissed: on a fresh install the system
    /// prompt appears over this sheet, and the sheet waits for the answer. A "Don't Allow" given
    /// just now keeps the sheet open once, with the footer saying why the reminder won't fire;
    /// nothing is saved yet, so the next Save (reminder on or off) cannot insert a duplicate.
    /// When the footer was already showing, the user has seen it and Save goes straight through.
    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        if reminderEnabled && !notificationsDenied {
            // Given the store, so an "Allow" here also schedules the reminder-on habits that
            // are already in it (sync, restore, saved while undecided) — not only this one.
            if await NotificationService.shared.ensureReminderPermission(
                schedulingExistingIn: modelContext.container
            ) == .denied {
                notificationsDenied = true
                // The footer is at the bottom of a long form; VoiceOver would not reach it.
                AccessibilityNotification.Announcement(
                    appLocalized("Notifications are disabled. Go to Settings → Stride to enable.")
                ).post()
                return
            }
        }
        if isEditing {
            await updateHabit()
        } else {
            await createHabit()
        }
    }

    private func createHabit() async {
        let habit = Habit(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            emoji: selectedEmoji,
            colorHex: selectedColor.hex
        )
        habit.note = descriptionToSave
        habit.reminderEnabled = reminderEnabled
        habit.reminderTimeDate = reminderTime
        habit.habitKind = kind
        habit.targetValue = Double(targetValue)
        habit.unit = (kind == .count && !unit.trimmingCharacters(in: .whitespaces).isEmpty)
            ? unit.trimmingCharacters(in: .whitespaces) : nil
        applySchedule(to: habit)
        modelContext.insert(habit)
        do {
            try modelContext.save()
            if reminderEnabled {
                await NotificationService.shared.enableHabitReminder(for: habit)
            }

            #if os(iOS)
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            #endif

            dismiss()
        } catch {
            modelContext.rollback()
            showSaveError = true
            #if DEBUG
            print("Failed to save new habit: \(error)")
            #endif
        }
    }

    @ViewBuilder
    private var frequencySection: some View {
        Section {
            Picker("Frequency", selection: $schedule) {
                Text("Every day").tag(HabitSchedule.daily)
                Text("Specific days").tag(HabitSchedule.specificDays)
                Text("Times per week").tag(HabitSchedule.timesPerWeek)
            }

            if schedule == .specificDays {
                HStack(spacing: 6) {
                    ForEach(orderedDays, id: \.self) { day in
                        weekdayToggle(day)
                    }
                }
                .padding(.vertical, 2)
            } else if schedule == .timesPerWeek {
                Stepper(value: $timesPerWeek, in: 1...7) {
                    HStack {
                        Text("Goal")
                        Spacer()
                        Text("\(timesPerWeek)× per week").foregroundStyle(.secondary)
                    }
                }
                // "Goal" also titles the daily-target stepper above; by voice they are identical.
                .accessibilityLabel("Times per week")
                .accessibilityValue(Text(verbatim: "\(timesPerWeek)"))
            }
        } header: {
            Text("Frequency")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                switch schedule {
                case .daily: Text("Tracked every day.")
                case .specificDays: Text("Only the selected days count toward your streak — other days are rest days.")
                case .timesPerWeek: Text("Hit your weekly goal any days you like; your streak counts weeks.")
                }
                if isEditing { rescoresHistoryNote }
            }
        }
    }

    /// Edit mode only (2026-10-15 decision 8): a new target or schedule re-scores every past day —
    /// streaks, rates and strength are computed from the habit as it is now, and 1.4.1 keeps no
    /// history of its settings.
    private var rescoresHistoryNote: some View {
        Text("Changes apply to your whole history, including streaks and strength.")
    }

    /// Presentation order only; `activeDays`, `mask(from:)` and `daySet(from:)` stay 0 = Sunday.
    private var orderedDays: [Int] {
        let first = Calendar.current.firstWeekday - 1
        return (0..<7).map { (first + $0) % 7 }
    }

    private func weekdayToggle(_ day: Int) -> some View {
        let on = activeDays.contains(day)
        return Button {
            if on { activeDays.remove(day) } else { activeDays.insert(day) }
        } label: {
            Text(appCalendar.veryShortWeekdaySymbols[day])
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(on ? Color.green.opacity(0.25) : Color.gray.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        // filledGreen (#23863C): system green read 2.2:1 on white, under 1.4.11's 3:1
                        // for the one line that marks the state.
                        .stroke(on ? Color.filledGreen : Color.clear, lineWidth: 1.5)
                )
                // The label colour: green text on the 25 % green tint read below 4.5:1 (X4), and
                // .secondary on the grey fill 3.3:1. The tint and the stroke say "selected".
                .foregroundStyle(on ? Color.primary : Color.primary.opacity(0.75))
                // The pill still looks 34pt tall; only the tap area reaches the 44pt minimum.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Calendar's symbols are localized already (index 0 = Sunday) — these must not
        // become string literals, which would be read in English by a localized voice.
        .accessibilityLabel(appCalendar.weekdaySymbols[day])
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var groupSection: some View {
        Section {
            Picker("Group", selection: $selectedGroupId) {
                Text("None").tag(UUID?.none)
                ForEach(groups) { group in
                    Text(group.name).tag(Optional(group.id))
                }
            }
            Button {
                if store.isPro {
                    newGroupName = ""
                    showingNewGroup = true
                } else {
                    continuesToNewGroup = false
                    showingPaywall = true
                }
            } label: {
                HStack {
                    Label("New Group", systemImage: "folder.badge.plus")
                        .foregroundStyle(.green)
                    if !store.isPro {
                        Spacer()
                        Image(systemName: "crown.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityHidden(true)
                    }
                }
            }
        } header: {
            Text("Group")
        } footer: {
            if !store.isPro {
                Text("Habit groups are a Stride Pro feature.")
            }
        }
    }

    private func applySchedule(to habit: Habit) {
        habit.schedule = schedule
        habit.timesPerWeek = timesPerWeek
        // An empty day selection would mean "never" — fall back to every day.
        habit.activeDaysMask = (schedule == .specificDays && !activeDays.isEmpty)
            ? Self.mask(from: activeDays) : 127
        habit.groupId = selectedGroupId
    }

    private static func mask(from days: Set<Int>) -> Int {
        days.reduce(0) { $0 | (1 << $1) }
    }

    private static func daySet(from mask: Int) -> Set<Int> {
        Set((0..<7).filter { mask & (1 << $0) != 0 })
    }

    /// The description as saved: trimmed, nil when empty (`Habit.note`'s "none").
    private var descriptionToSave: String? {
        let trimmed = habitDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The fields `updateHabit` writes, as they were before: put back when the save fails, so the
    /// failed edit is not left pending in mainContext for its next autosave or sync save to write
    /// after all, with a stamp the user never saw succeed (RELEASE-1.4.1.md, 2026-10-15
    /// consequences). Only these: `rollback()` would also throw away whatever else is unsaved.
    private struct EditedFields {
        let name: String, emoji: String, colorHex: String, note: String?
        let reminderEnabled: Bool, reminderHour: Int, reminderMinute: Int
        let kind: String, targetValue: Double, unit: String?
        let scheduleKind: String, timesPerWeek: Int, activeDaysMask: Int, groupId: UUID?
        let updatedAt: Date?

        init(_ habit: Habit) {
            name = habit.name; emoji = habit.emoji; colorHex = habit.colorHex; note = habit.note
            reminderEnabled = habit.reminderEnabled
            reminderHour = habit.reminderHour; reminderMinute = habit.reminderMinute
            kind = habit.kind; targetValue = habit.targetValue; unit = habit.unit
            scheduleKind = habit.scheduleKind; timesPerWeek = habit.timesPerWeek
            activeDaysMask = habit.activeDaysMask; groupId = habit.groupId
            updatedAt = habit.updatedAt
        }

        func restore(on habit: Habit) {
            habit.name = name; habit.emoji = emoji; habit.colorHex = colorHex; habit.note = note
            habit.reminderEnabled = reminderEnabled
            habit.reminderHour = reminderHour; habit.reminderMinute = reminderMinute
            habit.kind = kind; habit.targetValue = targetValue; habit.unit = unit
            habit.scheduleKind = scheduleKind; habit.timesPerWeek = timesPerWeek
            habit.activeDaysMask = activeDaysMask; habit.groupId = groupId
            habit.updatedAt = updatedAt
        }
    }

    private func updateHabit() async {
        guard let habit = editingHabit else { return }
        let before = EditedFields(habit)
        let kindChanged = habit.habitKind != kind
        habit.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Untouched, a description another client stored untrimmed is left exactly as it is.
        if (habit.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != (descriptionToSave ?? "") {
            habit.note = descriptionToSave
        }
        habit.emoji = selectedEmoji
        habit.colorHex = selectedColor.hex
        habit.reminderEnabled = reminderEnabled
        habit.reminderTimeDate = reminderTime
        habit.habitKind = kind
        habit.targetValue = Double(targetValue)
        habit.unit = (kind == .count && !unit.trimmingCharacters(in: .whitespaces).isEmpty)
            ? unit.trimmingCharacters(in: .whitespaces) : nil
        applySchedule(to: habit)
        habit.touch()
        do {
            try modelContext.save()
            if kindChanged {
                // A banner already delivered, and a pending snooze, keep the button of the kind they
                // were scheduled for ("Add 1" on a habit that is now yes/no), and the reschedule
                // below changes neither (RELEASE-1.4.0.md D4). Harmless, since the write follows
                // the kind now, but wrong. The banners are withdrawn and the snooze is cancelled.
                NotificationService.shared.habitKindDidChange(habit.id)
            }
            if reminderEnabled {
                await NotificationService.shared.enableHabitReminder(for: habit)
            } else {
                NotificationService.shared.removeHabitReminder(for: habit.id)
            }
            dismiss()
        } catch {
            before.restore(on: habit)
            showSaveError = true
            #if DEBUG
            print("Failed to update habit: \(error)")
            #endif
        }
    }
}

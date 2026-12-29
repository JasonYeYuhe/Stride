import SwiftUI
import SwiftData
import UserNotifications

/// The first run (1.5.3): what `FirstRun` decides, done. One per process, not per window: two iPad
/// windows both present it, and a model each would save the picks twice.
@MainActor
@Observable
final class FirstRunModel {
    static let shared = FirstRunModel()

    /// What it reads and writes, as values, so the hosted tests pass their own.
    struct Environment {
        var notifications: NotificationService
        var defaults: UserDefaults
        var cards: InlinePromptStore
        var templates: HabitTemplateAdd.Environment
        /// A session is stored: an account's habits are coming, so no starter habit is saved.
        var hasStoredSession: @MainActor () -> Bool

        /// The app's own.
        @MainActor static var live: Environment {
            Environment(notifications: .shared, defaults: .standard, cards: .live, templates: .live,
                        hasStoredSession: { AuthService.shared.hasStoredSession })
        }
    }

    private(set) var run = FirstRun()
    /// The cover (iOS) or sheet (Mac) is up.
    var isShowing = false
    var showsSaveError = false
    /// Create my own, or Sign in: what `takeFollowUp` hands to the first window whose cover went.
    private(set) var followUp: FirstRun.FollowUp?

    @ObservationIgnored private var permissionUndecided: Bool?
    @ObservationIgnored private let injected: Environment?
    private var environment: Environment { injected ?? .live }

    init(environment: Environment? = nil) { injected = environment }

    /// The Daily Reminder's time, which the second screen starts from (20:00 unless it was set).
    var reminderTime: Date { environment.notifications.reminderTime }

    /// Once the store is open, and before any window draws over it (`StrideApp.prepareStore`).
    func decide(in context: ModelContext) {
        let count = try? context.fetchCount(FetchDescriptor<Habit>())
        switch FirstRun.decision(completed: environment.defaults.bool(forKey: FirstRun.completedKey),
                                 habitCount: count, hasStoredSession: environment.hasStoredSession()) {
        case .show: isShowing = true
        case .skip(let marksCompleted): if marksCompleted { markCompleted() }
        }
    }

    func toggle(_ template: HabitTemplate) { run.toggle(template.name) }
    func back() { run.back() }

    /// Skip (nil), Create my own, or Sign in.
    func leave(for followUp: FirstRun.FollowUp? = nil) {
        guard run.leave() else { return }
        self.followUp = followUp
        close()
    }

    /// Reads the notification permission ahead of Continue, which must not wait for it: the
    /// notification center can take many seconds to answer on a busy device.
    func readPermission() async {
        permissionUndecided = await environment.notifications.checkPermission() == .notDetermined
    }

    /// Continue on the first screen: the reminder question, or the end when there is none to ask.
    /// A permission not read yet counts as undecided, as it is on nearly every first launch.
    func continueFromPicks(in context: ModelContext) {
        guard run.begin() else { return }
        if FirstRun.asksAboutReminder(permissionUndecided: permissionUndecided ?? true,
                                      dailyReminderOn: environment.notifications.isReminderEnabled) {
            run.showReminder()
        } else {
            _ = saveAndClose(in: context)
        }
    }

    /// Turn on: the permission first, over this screen, then the picks, then the reminder. Refused,
    /// the first run still completes; Settings says where to allow it.
    func turnOnReminder(at time: Date, in context: ModelContext) async {
        guard run.begin() else { return }
        let notifications = environment.notifications
        let allowed = await notifications.ensureReminderPermission() == .allowed
        // False only for a failed save: a sign-in meanwhile has closed this already, and the
        // reminder is still what the user asked for.
        guard saveAndClose(in: context) else { return }
        environment.cards.save(InlinePrompts.reminderOfferAnswered(in: environment.cards.state))
        guard allowed else { return }
        notifications.reminderTime = time
        notifications.isReminderEnabled = true
        notifications.permissionGranted(schedulingExistingIn: context.container)
    }

    /// Not now: Today's reminder card may still ask, once, after two days of check-ins.
    func declineReminder(in context: ModelContext) {
        guard run.begin() else { return }
        _ = saveAndClose(in: context)
    }

    /// A session arrived while it was up (a login link tapped in Mail, the Mac's Settings window).
    func signedIn() {
        guard isShowing, run.end(droppingPicks: true) else { return }
        close()
    }

    /// What the closed first run leads to, once.
    func takeFollowUp() -> FirstRun.FollowUp? {
        defer { followUp = nil }
        return followUp
    }

    /// False when the save failed, and then nothing was written.
    private func saveAndClose(in context: ModelContext) -> Bool {
        if environment.hasStoredSession() { run.end(droppingPicks: true) }
        let picks = run.orderedPicks.compactMap { name in
            HabitTemplateLibrary.templates.first { $0.name == name }
        }
        if !picks.isEmpty, HabitTemplateAdd.add(picks, in: context, environment: environment.templates) == nil {
            run.saveFailed()
            showsSaveError = true
            return false
        }
        run.end(droppingPicks: false)
        close()
        return true
    }

    private func close() {
        markCompleted()
        isShowing = false
    }

    private func markCompleted() {
        environment.defaults.set(true, forKey: FirstRun.completedKey)
    }

    #if DEBUG
    /// `-firstRun habits|reminder`: this screen at launch, with one habit picked, for the sweep.
    func show(_ screen: FirstRun.Screen) {
        run.toggle(FirstRun.templateNames[0])
        if screen == .reminder, run.begin() { run.showReminder() }
        isShowing = true
    }
    #endif
}

/// The first run's two screens: pick a habit, then an evening reminder.
struct OnboardingView: View {
    @Bindable var model: FirstRunModel

    @Environment(\.modelContext) private var modelContext
    @State private var reminderTime: Date
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// As HabitTemplatesView's: grows with the emoji.
    @ScaledMetric(relativeTo: .title2) private var emojiWidth: CGFloat = 36
    private let auth = AuthService.shared

    init(model: FirstRunModel) {
        self.model = model
        _reminderTime = State(initialValue: model.reminderTime)
    }

    private var templates: [HabitTemplate] {
        FirstRun.templateNames.compactMap { name in HabitTemplateLibrary.templates.first { $0.name == name } }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                Group {
                    switch model.run.screen {
                    case .habits: habits
                    case .reminder: reminder
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
            }
            // Outside the scroll view, so it is on screen at every text size.
            mainButton
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 600)
        #endif
        .task { await model.readPermission() }
        .onChange(of: model.run.screen) { _, _ in
            titleFocused = false
            Task { @MainActor in titleFocused = true }
        }
        .onChange(of: auth.isLoggedIn) { _, loggedIn in
            if loggedIn { model.signedIn() }
        }
        .alert("Save Failed", isPresented: $model.showsSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Unable to save your habit. Please try again.")
        }
    }

    private var topBar: some View {
        HStack {
            if model.run.screen == .reminder {
                Button("Back") { model.back() }
                    .accessibilityIdentifier("firstRun.back")
            }
            Spacer()
            if model.run.screen == .habits {
                Button("Skip") { model.leave() }
                    .accessibilityIdentifier("firstRun.skip")
            }
        }
        .foregroundStyle(.secondary)
        .disabled(model.run.isBusy)
        .padding()
    }

    private func title(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.largeTitle.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($titleFocused)
    }

    // MARK: - Pick a habit

    private var habits: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                title("Pick a habit to start")
                Text("Check off habits each day and build streaks")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 8) {
                ForEach(templates) { row($0) }
                Text("Pick up to 3. You can add more later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 4) {
                quietButton("Create my own", id: "firstRun.createOwn") { model.leave(for: .newHabit) }
                quietButton("Already use Stride? Sign in", id: "firstRun.signIn") { model.leave(for: .signIn) }
            }
        }
    }

    private func row(_ template: HabitTemplate) -> some View {
        let isPicked = model.run.picks.contains(template.name)
        let canToggle = model.run.canToggle(template.name)
        return Button {
            model.toggle(template)
        } label: {
            HStack(spacing: 12) {
                // At the largest sizes it left the name too narrow for one word.
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(template.emoji)
                        .font(.title2)
                        .frame(width: emojiWidth)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.displayName)
                        .font(.body.weight(.medium))
                    if let goal = template.goalText {
                        goal
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isPicked ? Color.textGreen : Color.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.appSecondaryBackground))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(isPicked ? Color.textGreen : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canToggle)
        .opacity(canToggle ? 1 : 0.5)
        // Without the emoji's Unicode name and the circle; the goal is the value.
        .accessibilityLabel(template.displayName)
        .accessibilityValue(template.goalText ?? Text(verbatim: ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("firstRun.pick.\(template.name)")
    }

    private func quietButton(_ key: LocalizedStringKey, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(key)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.textGreen)
                .multilineTextAlignment(.center)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.run.isBusy)
        .accessibilityIdentifier(id)
    }

    // MARK: - An evening reminder

    private var reminder: some View {
        VStack(spacing: 24) {
            Image(systemName: "bell.fill")
                .scaledSystemFont(size: 56, relativeTo: .largeTitle)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
                // Decoration: uncapped it pushes the time picker below the fold.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            title("Get a reminder each evening")
            timePicker
                .padding()
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.appSecondaryBackground))
            Text("You'll receive a reminder to check your habits at the time above.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            quietButton("Not now", id: "firstRun.notNow") { model.declineReminder(in: modelContext) }
        }
        .padding(.top, 24)
        .disabled(model.run.isBusy)
    }

    /// Label over picker at the largest sizes: side by side, the label broke into syllables.
    @ViewBuilder private var timePicker: some View {
        let picker = DatePicker("Reminder Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                Text("Reminder Time")
                    .accessibilityHidden(true)
                picker.labelsHidden()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            picker
        }
    }

    // MARK: - The main button

    private var mainButton: some View {
        Button {
            switch model.run.screen {
            case .habits: model.continueFromPicks(in: modelContext)
            case .reminder: Task { await model.turnOnReminder(at: reminderTime, in: modelContext) }
            }
        } label: {
            Group {
                switch model.run.screen {
                case .habits: Text("Continue")
                case .reminder: Text("Turn on")
                }
            }
            .font(.headline)
            .frame(maxWidth: 280)
            .padding(.vertical, 14)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.filledGreen)
        .keyboardShortcut(.defaultAction)
        .disabled(!model.run.canContinue)
        .accessibilityIdentifier("firstRun.main")
    }
}

#Preview {
    OnboardingView(model: FirstRunModel())
}

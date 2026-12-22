import SwiftUI
import SwiftData

/// Settings' "Weekly Review" section (RELEASE-1.5.1.md D4, review R10): the opt-in Monday
/// notification, in a section of its own after Reminders — not inside Reminders, whose rows below
/// the Daily Reminder exist only while it is on and whose one footer is taken.
///
/// SettingsView places it and presents its paywall (`showPaywall`, `turnOnRequests`); the rest is
/// its own:
/// - **Pro:** a switch, "Weekly Review on Mondays", and the footer "Mondays at 9:00. Opens last
///   week's review." Independent of the Daily Reminder.
/// - **Free or lapsed:** the same words with the crown; a tap opens the paywall `.weeklyReview`,
///   and a purchase there (or an entitlement the paywall finds) continues into turning it on.
///   A lapsed user's stored "on" is kept; the request is gone until a renewal (the service's rule).
/// - **Turning it on** asks for permission (`NotificationService.turnOnReviewNotification`): the
///   system prompt only on that tap. Denied, the switch bounces off and the footer says
///   notifications are off, as the Daily Reminder's does (`handleReminderToggle`).
/// - **Read back each time Settings is shown** (`refresh`), as `refreshReminderSettings`: Settings
///   is kept alive in the shell, and a change made in another window must reach this one.
struct ReviewNotificationRow: View {
    @Environment(\.modelContext) private var modelContext
    /// False while the shell keeps Settings alive but hidden (`refresh` waits for it).
    @Environment(\.shellTabIsActive) private var isActive
    @Environment(\.dynamicTypeSize) private var typeSize
    private var store = StoreService.shared

    /// A copy of the service's switch (it is not observable), read back by `refresh`.
    @State private var isOn = NotificationService.shared.isReviewNotificationOn
    /// The switch is on, or was just refused, while notifications are denied: the footer says so.
    @State private var notificationDenied = false
    /// Opens the paywall `.weeklyReview`. Settings presents it, not this row: the row turns from
    /// locked to the switch the moment a purchase lands, and would take the paywall with it before
    /// Continue (third review round, T9; Statistics' locked cards, RELEASE-1.4.2.md D8).
    private let showPaywall: () -> Void
    /// Counted up by Settings once that paywall, having unlocked Pro or found it, is gone.
    private let turnOnRequests: Int

    init(turnOnRequests: Int, showPaywall: @escaping () -> Void) {
        self.turnOnRequests = turnOnRequests
        self.showPaywall = showPaywall
    }

    var body: some View {
        Section {
            if store.isPro {
                Toggle(isOn: $isOn) {
                    title
                }
                .tint(.green)
                .sweepAnchor("settingsWeeklyReview")
            } else {
                lockedRow
                    .sweepAnchor("settingsWeeklyReview")
            }
        } header: {
            Text("Weekly Review")
        } footer: {
            footer
        }
        // On the Section, not the Toggle: the purchase's continuation sets `isOn` while the switch
        // may not be drawn yet (the row turns from locked to the switch with the entitlement).
        .onChange(of: isOn) { _, newValue in
            // Only the user's change: `refresh` copies the service's value in, and that is no
            // reason to ask for permission or to write it back.
            guard newValue != NotificationService.shared.isReviewNotificationOn else { return }
            toggle(newValue)
        }
        // The paywall opened from this row sold Pro and is gone (Settings' `onDismiss`), so the
        // permission prompt, if iOS never asked, comes over Settings, where the user asked for it.
        // Only for Pro: a paywall closed any other way sets nothing.
        .onChange(of: turnOnRequests) { _, _ in
            guard store.isPro else { return }
            if isOn {
                // Kept on through a lapse, or restored to a new device: nothing changes the switch,
                // so ask here if iOS never has (third review round, T2).
                toggle(true)
            } else {
                isOn = true
            }
        }
        .task(id: isActive) {
            guard isActive else { return }
            await refresh()
        }
        // Back from the Settings app, where the footer sent the user: Settings is still the tab on
        // screen (on the Mac, its window is still open), so `isActive` does not change. Only clears
        // the warning: closing the permission prompt activates the app too, and a whole `refresh`
        // then would put the switch back while `toggle` is still turning it on.
        .onReceive(NotificationCenter.default.publisher(for: Self.didBecomeActive)) { _ in
            guard notificationDenied else { return }
            Task {
                if await NotificationService.shared.checkPermission() != .denied { notificationDenied = false }
            }
        }
    }

    #if os(iOS)
    private static let didBecomeActive = UIApplication.didBecomeActiveNotification
    #else
    private static let didBecomeActive = NSApplication.didBecomeActiveNotification
    #endif

    private var title: some View {
        Label {
            Text("Weekly Review on Mondays")
        } icon: {
            Image(systemName: "calendar.badge.clock")
        }
    }

    /// Free or lapsed: the row with the crown, a button to the paywall. At accessibility sizes the
    /// crown goes above the words, which then get the row's width (the Upgrade row's rule, gate 8).
    private var lockedRow: some View {
        let crown = Image(systemName: "crown.fill")
            .foregroundStyle(.yellow)
            .accessibilityHidden(true)
        return Button {
            showPaywall()
        } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        crown
                        title
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        title
                        Spacer(minLength: 0)
                        crown
                    }
                }
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // VoiceOver: the row's words, and that it is Stride Pro's — the crown says it to the eye.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Weekly Review on Mondays"))
        .accessibilityValue(Text("Stride Pro"))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var footer: some View {
        // Under the switch only: a locked row has nothing that notifications being off would stop.
        if notificationDenied, store.isPro {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text("Notifications are disabled. Go to Settings → Stride to enable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Mondays at 9:00. Opens last week's review.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    private func toggle(_ on: Bool) {
        let container = modelContext.container
        Task {
            let service = NotificationService.shared
            guard on else {
                await service.turnOffReviewNotification(modelContainer: container)
                notificationDenied = false
                return
            }
            if await service.turnOnReviewNotification(modelContainer: container) == .allowed {
                notificationDenied = false
                // Switched off while the permission prompt was up (the Mac's is not modal): that
                // change was dropped, since the service still held off. The switch says off, so off.
                if !isOn { await service.turnOffReviewNotification(modelContainer: container) }
            } else if isOn {
                // Back to what the service holds: off, or on for a switch kept through a lapse. The
                // footer says why, and VoiceOver hears it, since a switch flipping back says nothing
                // by itself. Not for a switch turned off while the prompt was up (the Mac's is not
                // modal): the user no longer wants it.
                notificationDenied = true
                isOn = service.isReviewNotificationOn
                AccessibilityNotification.Announcement(
                    appLocalized("Notifications are disabled. Go to Settings → Stride to enable.")
                ).post()
            }
        }
    }

    /// The switch and the warning, read again each time Settings is shown. Assigned only on a
    /// change, and the switch's `onChange` writes back only what the service does not hold, so
    /// reading never changes anything.
    private func refresh() async {
        let service = NotificationService.shared
        if isOn != service.isReviewNotificationOn { isOn = service.isReviewNotificationOn }
        let status = await service.checkPermission()
        // Both ways: notifications allowed again clear the warning.
        notificationDenied = status == .denied && isOn
    }
}

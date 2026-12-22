import SwiftUI
import SwiftData

/// The shell (RELEASE-1.4.0.md D2): a sidebar and one detail stack at regular width and on the
/// Mac, the tab bar on a compact iPhone, both over this window's `ShellState`.
struct ContentView: View {
    /// This window's shell, above the size-class branch: a crossing between the two layouts
    /// rebuilds the layout, not the date, the anchor, the Stats habit or the selection.
    @State private var shell: ShellState
    @Environment(\.scenePhase) private var scenePhase
    // No StoreService here: what a request presents was decided when it was issued (D8), so the
    // shell never reads `isPro`, and a purchase redraws nothing of it. The one read is a review
    // notification's tap, at the moment it issues its request (`ReviewTapDelivery`), as a press
    // reads it.
    // `-paywall` opens the Pro paywall on launch so scripts/a11y_sweep.sh can capture it at every
    // text size without tapping through a Pro-locked card. DEBUG-only on purpose: launch arguments
    // cannot reach a store build anyway (only Xcode, simctl and XCUITest pass them), but compiling
    // it out keeps release free of any sheet that appears without a user action.
    #if DEBUG
    @State private var showingLaunchPaywall = CommandLine.arguments.contains("-paywall")
    #endif

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #else
    @Environment(\.openSettings) private var openSettings
    @Environment(\.modelContext) private var modelContext
    /// The menu Export's written file while its save panel is up (`writeRequestedExport`).
    @State private var exportPanelFile: URL?
    /// The same file, kept until the panel answers: the panel's close clears `exportPanelFile`
    /// through its binding, and SwiftUI does not say whether that comes before or after
    /// `onCancellation`, which needs the file to delete it. Held from the erases' sweeps while it
    /// is here (`offerToExportPanel`).
    @State private var exportPanelOffered: URL?
    /// The menu Export's write failed: an alert says so — a menu has no row to put the line under.
    @State private var exportFailed = false
    /// This window, for the menu Export's check once its file is written (`writeRequestedExport`).
    @State private var windowProbe = ShellWindowProbe()
    #endif

    /// Where a review notification's tap waits for a window (RELEASE-1.5.1.md D4). Observed: a tap
    /// that arrives while this window is up starts `takeReviewTap` as surely as one a cold launch
    /// left there before the window existed.
    private let inbox: ShellInbox

    /// - Parameter shell: injected by the hosted shell tests; the app starts from the launch
    ///   arguments (`-tab N`). Only the first value counts, as for any `@State`.
    /// - Parameter inbox: the app's (`ShellInbox.shared`), or a hosted test's own.
    init(shell: ShellState? = nil, inbox: ShellInbox? = nil) {
        _shell = State(initialValue: shell ?? ShellState())
        self.inbox = inbox ?? .shared
    }

    var body: some View {
        #if DEBUG
        shellBody.sheet(isPresented: $showingLaunchPaywall) { ProPaywallView(trigger: .settings) }
        #else
        shellBody
        #endif
    }

    /// The Mac always counts as regular (D2): it gets the 680 pt cap and the width-derived
    /// heatmap, and a narrow window falls back to the phone-sized cell on its own.
    private var usesRegularLayout: Bool {
        #if os(macOS)
        return true
        #else
        return sizeClass == .regular
        #endif
    }

    /// Everything that must outlive a size-class crossing hangs here, above `layout`'s branch.
    private var shellBody: some View {
        layout
            .environment(\.shellUsesRegularLayout, usesRegularLayout)
            // What the window was asked to present (W6's menu commands), here so it does not
            // depend on the tab that would otherwise show it: ⇧⌘R before Stats was ever opened
            // has no StatsView to present from. Cleared when dismissed. An export request is not
            // a sheet; it never shows here. Since 1.4.2 it is also Statistics' only presenter
            // (D8): the Weekly Review button and the locked card issue their request here, so the
            // paywall a free user buys in is not torn down when the card under it turns Pro.
            .sheet(item: sheetRequest) { request in
                requestedSheet(request)
                    // What is on screen, for the shell's issue rule and its dismissal
                    // (`ShellState.sheetOnScreen`): set while shown, never merely requested.
                    .onAppear { shell.sheetAppeared(request) }
                    .onDisappear { shell.sheetDisappeared(request) }
            }
            // The window, for `ShellState.issue`: a press is refused while it presents anything.
            .background(WindowPresentation.Reader(presentation: shell.presentation))
            // Re-anchoring Today (`ShellState.reanchor`) — here, never inside a tab and never only
            // while Today shows. Coming back to the app the next morning,
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { shell.reanchor(now: Date()) }
            }
            // midnight passing while it is open (posted on no particular thread, hence the hop),
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                shell.reanchor(now: Date())
            }
            // and Today being opened, as the 1.3.x `switch` did implicitly by recreating TodayView
            // on every visit: a day change neither hook above delivered still never reaches a
            // check-in. Free within the day (`reanchor` writes nothing then).
            .onChange(of: shell.selection) { _, tab in
                if tab == .today { shell.reanchor(now: Date()) }
            }
            // The review notification's tap (RELEASE-1.5.1.md D4, reviews R2, R3): taken by the
            // window that is active when an entry is there — the observer, not "on activation", so a
            // tap while the window is already up is taken too. Keyed on both: a newer tap restarts
            // it, and a window that goes inactive while it waits lets the entry go to expire.
            .task(id: ReviewTapKey(entry: inbox.entry?.id, active: scenePhase == .active)) {
                guard scenePhase == .active, inbox.entry != nil else { return }
                let store = StoreService.shared
                await ReviewTapDelivery.deliver(from: inbox, to: shell,
                                                entitlementsLoaded: { store.entitlementsLoaded > 0 },
                                                isPro: { store.isPro })
            }
            #if os(macOS)
            .onAppear { openSettingsIfTheLaunchAskedForIt() }
            // The menu bar acts on this window while it is in front (D3, `StrideCommands`).
            .modifier(ShellCommandsPublisher(shell: shell))
            .readsShellWindow(into: windowProbe)
            // File → Export Backup… / Export as CSV…: written first, then the save panel.
            .task(id: shell.request) { await writeRequestedExport() }
            .fileMover(isPresented: exportPanelShown, file: exportPanelFile) { result in
                // Moved: nothing is left in tmp. A failed move leaves the file to the sweeps: a move
                // to another volume copies, then deletes, and its error does not say which step
                // failed, so the file in tmp may be the only whole copy.
                offerToExportPanel(nil)
                if case .failure = result { exportFailed = true }
            } onCancellation: {
                // Cancelled: the file was handed to no one, so it goes now rather than at the next
                // launch, which on a Mac can be weeks away (D3: "no tmp copy is left"; W6 review).
                if let offered = exportPanelOffered { DataExportService.removeUnsharedExport(at: offered) }
                offerToExportPanel(nil)
            }
            .alert(appLocalized("Couldn't create the file. Try again."), isPresented: $exportFailed) {}
            #endif
    }

    @ViewBuilder
    private var layout: some View {
        #if os(macOS)
        splitView
        #else
        if sizeClass == .regular {
            // iPad, and a Plus/Pro Max iPhone in landscape.
            splitView
        } else {
            // iPhone: Tab layout. A TabView keeps each tab's state on its own.
            tabView
        }
        #endif
    }

    // MARK: - Regular width and the Mac

    private var splitView: some View {
        NavigationSplitView {
            SidebarView(shell: shell)
        } detail: {
            // ONE NavigationStack, the detail column's root as in 1.3.x, around the kept tabs. A
            // stack per tab would nest navigation containers in the column, and SwiftUI has no way
            // to withdraw a hidden stack's title (design review, "d2-per-tab-stack-title"). So the
            // title is set here, from the shell, once — the tabs set none of their own.
            NavigationStack {
                keptTabs
                    .navigationTitle(title(for: shell.selection))
                    #if os(iOS)
                    // One bar now spans up to three scroll views, and a large title's collapse
                    // would follow whichever registered first — possibly a hidden one.
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            }
        }
        .navigationSplitViewStyle(.balanced)
        // iPad: the default (automatic) column visibility. Forcing `.all` leaves a 424 pt
        // detail beside the sidebar on an iPad mini in portrait.
        #if os(iOS)
        .tint(.green)
        #endif
    }

    /// The places visited so far, each created on its first visit and kept: switching back to one
    /// finds its scroll position, its open group headers and its in-flight work where they were.
    /// The 1.3.x `switch` rebuilt the view on every switch. The `if`s only ever turn true
    /// (`ShellState.visited` only grows), so they create a tab once and never swap one; showing
    /// and hiding is done by modifier values (`shellTab(isActive:)`), never by an `if`/`else` on
    /// the selection, which would rebuild the subtree and lose all of it.
    private var keptTabs: some View {
        ZStack {
            if shell.isCreated(.today) {
                TodayView(shell: shell)
                    .shellTab(isActive: shell.selection == .today)
            }
            if shell.isCreated(.stats) {
                StatsView(shell: shell)
                    .shellTab(isActive: shell.selection == .stats)
            }
            #if os(iOS)
            // The Mac's Settings is its own window (Stride → Settings…), not a place here.
            if shell.isCreated(.settings) {
                SettingsView()
                    .shellTab(isActive: shell.selection == .settings)
            }
            #endif
        }
    }

    // MARK: - Compact iPhone

    #if os(iOS)
    /// The tab bar, bound to the same selection as the sidebar, so a rotation into regular width
    /// lands on the same place. Each stack's root takes its title from the shell, as the kept
    /// tabs' single stack does.
    private var tabView: some View {
        TabView(selection: $shell.selection) {
            NavigationStack {
                TodayView(shell: shell)
                    .navigationTitle(title(for: .today))
            }
            .environment(\.shellTabIsActive, shell.selection == .today)
            .tabItem {
                Label("Today", systemImage: "checkmark.circle.fill")
            }
            .tag(ShellTab.today)

            NavigationStack {
                StatsView(shell: shell)
                    .navigationTitle(title(for: .stats))
            }
            .environment(\.shellTabIsActive, shell.selection == .stats)
            .tabItem {
                Label("Stats", systemImage: "chart.bar.fill")
            }
            .tag(ShellTab.stats)

            NavigationStack {
                SettingsView()
                    .navigationTitle(title(for: .settings))
            }
            .environment(\.shellTabIsActive, shell.selection == .settings)
            .tabItem {
                Label("Settings", systemImage: "gear")
            }
            .tag(ShellTab.settings)
        }
        .tint(.green)
    }
    #endif

    // MARK: - Titles and requests

    /// Every place's title, from the shell. Today's is its date's ("Today", "Yesterday" or the
    /// date), in the picked language.
    private func title(for tab: ShellTab) -> Text {
        switch tab {
        case .today: return Text(verbatim: shell.todayTitle)
        case .stats: return Text("Statistics")
        case .settings: return Text("Settings")
        }
    }

    /// `shell.request` when it is a sheet; dismissing it clears the request — the request that
    /// sheet showed, never one already set in its place (`ShellState.sheetDismissed`).
    private var sheetRequest: Binding<ShellRequest?> {
        Binding(
            get: { shell.request.flatMap { $0.isSheet ? $0 : nil } },
            set: { newValue in
                if newValue == nil { shell.sheetDismissed() }
            })
    }

    /// What was latched when the request was issued (RELEASE-1.4.2.md D8), and nothing decided
    /// here: no read of `isPro`. 1.4.1 picked the review or the paywall in this switch, from the
    /// live entitlement, so a purchase made in the paywall rebuilt the sheet as the review before
    /// "Stride Pro is unlocked" showed, and Continue — with what it resumes — never ran.
    @ViewBuilder
    private func requestedSheet(_ request: ShellRequest) -> some View {
        switch request {
        case .newHabit:
            AddHabitView()
        case .weeklyReview(let week):
            // Issued only for Pro (`ShellState.issue`), opened on the requested week (D8). Its
            // "At risk this week" tap goes back through this shell (`focusOnToday`, 1.5.0 D6).
            WeeklyReviewView(week: week, shell: shell)
        case .paywall(let trigger, let resume):
            // Continue dismisses the paywall, then the review it was opened for takes its place;
            // with nothing to resume it just closes. The same when the paywall closes because the
            // user was entitled all along: Pro at a cold start reads false until entitlements
            // load, so ⇧⌘R pressed then latched the paywall, and its close lost the review.
            shellPaywall(trigger: trigger) { shell.continueAfterUnlock(resume: resume) }
        case .history(let habitID, let day):
            HabitHistoryView(habitID: habitID, day: day)
        case .export:
            EmptyView()
        }
    }

    /// The shell's paywall: the store's, or in DEBUG the fixture a hosted test set on the shell.
    /// `resume` runs on Continue and on the paywall's own close for an entitlement that arrived
    /// from elsewhere (`onEntitled`).
    @ViewBuilder
    private func shellPaywall(trigger: PaywallTrigger, resume: @escaping () -> Void) -> some View {
        #if DEBUG
        if let fixture = shell.paywallFixture {
            ProPaywallView(trigger: trigger, fixture: fixture, onUnlock: resume, onEntitled: resume)
        } else {
            ProPaywallView(trigger: trigger, onUnlock: resume, onEntitled: resume)
        }
        #else
        ProPaywallView(trigger: trigger, onUnlock: resume, onEntitled: resume)
        #endif
    }

    // MARK: - Mac launch

    #if os(macOS)
    /// Once per process, not per window: a second main window parses the same `-tab 2`.
    @MainActor private static var launchOpenedSettings = false

    /// `-tab 2` on the Mac (scripts and the E2E kit): Today in the main window, and the Settings
    /// window opened, since Settings is no longer a place in the sidebar (D2).
    private func openSettingsIfTheLaunchAskedForIt() {
        guard shell.opensSettingsAtLaunch, !Self.launchOpenedSettings else { return }
        Self.launchOpenedSettings = true
        openSettings()
    }

    // MARK: - Mac menu Export

    /// File → Export Backup… / Export as CSV… (D3): the request's file is written first, as every
    /// Export button writes it (`DataExportService.write`, D6), then a save panel (`fileMover`)
    /// moves it where the user picks — no copy stays in tmp. The same file Settings' Export as
    /// JSON / Export as CSV write: the backup naming the store's owner, the CSV.
    ///
    /// Run by `.task(id: shell.request)`: another command replacing the request while the file is
    /// written, or the window closing, cancels this pass, and a cancelled pass presents nothing.
    /// So a second ⇧⌘E during the write is the same request and starts nothing, and the menu's
    /// latest ask is the one answered.
    ///
    /// A pass that drops its file — cancelled, or a sheet in the way — deletes it at once
    /// (`removeUnsharedExport`), as the panel's Cancel does: unlike a share `ExportShareButton`
    /// drops, which a sweep takes, this file was never handed to anything that could still be
    /// reading it (W6 review).
    @MainActor
    private func writeRequestedExport() async {
        // A file still here belongs to a panel that never came up: while one is up, nothing can
        // change the request — the commands that set it beep under the panel, and are disabled
        // with another window in front. Cleared, so this pass's panel is a fresh false → true and
        // is not lost behind a binding that already reads true. Not deleted: that rests on the
        // argument above, and a file deleted under a panel that is up after all would fail the
        // user's Save; the sweeps take it. So its hold is released here too
        // (`offerToExportPanel(nil)`), which leaves the file and gives the sweeps their grace
        // period back. Until the second fix pass only this pass's next offer released it: a pass
        // that then ended without one — cancelled, beeped away by a sheet, failed, or a request
        // that is not an export — left the file held for the life of the process, so Erase,
        // Delete Account and Start never swept that full backup (verification, minor). A panel's
        // own close never reaches this branch: its binding clears the file before the request.
        if exportPanelFile != nil {
            exportPanelFile = nil
            offerToExportPanel(nil)
        }
        guard case .export(let export) = shell.request else { return }
        let asked = shell.request
        let written = try? await DataExportService.write(export.file, container: modelContext.container)
        // Something came up meanwhile on THIS window — New Habit from Today's +, History, an alert
        // — and a panel cannot go over it: the ask is dropped, with the menu's beep for "not now",
        // rather than left as a request no panel will ever answer. This window's sheet, not the key
        // window's (`MenuCommandRules.exportPassEnd` says why; 1.4.0 follow-up).
        let end = MenuCommandRules.exportPassEnd(
            wrote: written != nil, cancelled: Task.isCancelled,
            ownWindowShowsSheet: windowProbe.showsSheet, ownWindowIsOnScreen: windowProbe.isOnScreen)
        if MenuCommandRules.clearsRequest(end), shell.request == asked { shell.request = nil }
        switch end {
        case .cancelled:
            if let written { DataExportService.removeUnsharedExport(at: written.url) }
        case .dropped:
            if let written { DataExportService.removeUnsharedExport(at: written.url) }
            NSSound.beep()
        case .failed:
            exportFailed = true
        case .offerPanel:
            guard let written else { return }
            offerToExportPanel(written.url)
            exportPanelFile = written.url
        }
    }

    /// Sets the file the panel is offered, held from every sweep until the panel answers
    /// (`DataExportService.exportsInUse`): the panel is a sheet on this window, and Settings'
    /// Erase or Delete Account can run in its own window meanwhile, whose deferred sweep would
    /// otherwise take a file left under the panel past ten minutes (verification, minor). The
    /// file it replaces — one whose panel never came up — is let go, to the sweeps.
    private func offerToExportPanel(_ url: URL?) {
        if let offered = exportPanelOffered { DataExportService.exportsInUse.release(offered) }
        exportPanelOffered = url
        if let url { DataExportService.exportsInUse.hold(url) }
    }

    /// The save panel is up while there is a written file to move; its close, saved or cancelled,
    /// clears the file and the request, so the next ⇧⌘E asks again.
    private var exportPanelShown: Binding<Bool> {
        Binding(
            get: { exportPanelFile != nil },
            set: { shown in
                guard !shown else { return }
                exportPanelFile = nil
                if case .export = shell.request { shell.request = nil }
            })
    }
    #endif
}

/// What ContentView's review-tap task is keyed on: the inbox's entry and whether the window is
/// active.
private struct ReviewTapKey: Equatable {
    let entry: Int?
    let active: Bool
}

/// A review notification's tap, from the inbox to a window's shell (RELEASE-1.5.1.md D4, reviews
/// R2, R3, R9). Static and over closures, so the hosted tests drive it with their own inbox, shell
/// and entitlements.
@MainActor
enum ReviewTapDelivery {
    /// How long a tap waits for the first entitlements refresh: at most 5 s, inside the entry's 10.
    nonisolated static let entitlementWait: Duration = .seconds(5)

    /// What one pass did. For the tests; the user sees only the review, or nothing.
    enum Outcome: Equatable {
        /// The review opened on this week's Monday day-key.
        case opened(week: Date)
        /// Not Pro once the entitlements were read (or never read within the wait): nothing opens,
        /// and never the paywall — a notification is not a tap on a locked feature (rule 4).
        case notPro
        /// The window presents something (a sheet, an alert): `issue` refused, the entry is dropped
        /// rather than queued into a later surprise (risk 5).
        case refused
        /// Nothing valid to take: no entry, an expired one, or one a newer tap replaced.
        case nothing
        /// The window's task ended while waiting (it went inactive, or a newer tap restarted it):
        /// the entry stays, to be taken by the next pass or to expire.
        case cancelled
    }

    /// Takes the inbox's entry for `shell`:
    /// 1. an expired entry is dropped (`ShellInbox.current`);
    /// 2. waits until the first entitlements refresh has finished (`entitlementsLoaded`), at most
    ///    `wait` and never past the entry's own expiry — a cold launch from the tap reads `isPro`
    ///    false until then (review R2);
    /// 3. takes it, once; expired meanwhile, nothing;
    /// 4. Pro → `shell.issue(.weeklyReview(week:))` on the week before the delivery day's week
    ///    (`NotificationRouter.reviewedWeek`); not Pro → nothing.
    @discardableResult
    static func deliver(from inbox: ShellInbox, to shell: ShellState,
                        entitlementsLoaded: () -> Bool, isPro: () -> Bool,
                        calendar: Calendar = .current, wait: Duration = entitlementWait,
                        poll: Duration = .milliseconds(50)) async -> Outcome {
        guard let entry = inbox.current() else { return .nothing }
        let deadline = ContinuousClock.now + wait
        while !entitlementsLoaded(), ContinuousClock.now < deadline, inbox.isValid(entry) {
            do { try await Task.sleep(for: poll) } catch { return .cancelled }
        }
        guard !Task.isCancelled else { return .cancelled }
        // No await from here: the take, the entitlement read and the issue are one main-actor turn.
        guard let route = inbox.take(entry.id), case .weeklyReview(let delivered) = route else { return .nothing }
        guard isPro() else { return .notPro }
        let week = NotificationRouter.reviewedWeek(delivered: delivered, calendar: calendar)
        return shell.issue(.weeklyReview(week: week)) ? .opened(week: week) : .refused
    }
}

private extension View {
    /// A kept tab, shown or hidden (D2). Hidden: invisible; untouchable; out of VoiceOver's and
    /// Full Keyboard Access's reach, its shortcuts disabled with it (`.disabled`); and told so,
    /// for its toolbar items and its "when shown" work (`\.shellTabIsActive`). Values only, so
    /// the tab's identity, @State and scroll position never change with the selection.
    func shellTab(isActive: Bool) -> some View {
        opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .disabled(!isActive)
            .environment(\.shellTabIsActive, isActive)
    }
}

/// The sidebar, both platforms (D2). Today and Statistics, and on iOS Settings — the Mac's
/// Settings is its own window.
struct SidebarView: View {
    @Bindable var shell: ShellState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        list
            .navigationTitle("Stride")
            .listStyle(.sidebar)
    }

    @ViewBuilder
    private var list: some View {
        #if os(macOS)
        // The macOS 13 non-optional initializer, "a single row that cannot be deselected", as
        // 1.3.x's SidebarView had. With an optional selection a click in the empty area under the
        // rows, or a ⌘-click on the selected one, writes nil and AppKit drops the highlight —
        // and dropping the nil afterwards would leave the detail beside an unhighlighted sidebar
        // (design review, "d2-mac-sidebar-deselect").
        List(selection: $shell.selection) {
            rows
        }
        #else
        // iOS has only the optional form. A sidebar row is not deselected by a tap, but a nil
        // that ever arrives keeps the place that is showing rather than leaving none.
        List(selection: Binding<ShellTab?>(
            get: { shell.selection },
            set: { if let tab = $0 { shell.selection = tab } })) {
            rows
        }
        #endif
    }

    private var rows: some View {
        ForEach(ShellTab.sidebarRows()) { tab in
            row(tab)
                .tag(tab)
        }
    }

    private func row(_ tab: ShellTab) -> some View {
        label(tab)
            .labelStyle(SidebarRowLabelStyle(stacked: typeSize.isAccessibilitySize))
    }

    @ViewBuilder
    private func label(_ tab: ShellTab) -> some View {
        switch tab {
        case .today: Label("Today", systemImage: "checkmark.circle.fill")
        case .stats: Label("Statistics", systemImage: "chart.bar.fill")
        case .settings: Label("Settings", systemImage: "gear")
        }
    }
}

/// A sidebar row: the system's Label, except at accessibility sizes, where the icon goes above
/// the title and the title gets the row's whole width. Beside the icon, AX5 left the 13-inch
/// iPad's sidebar too little for one word, and "Sta- / tistics" and "Set- / tings" broke inside
/// it, the second line under the icon (gate 8).
///
/// Every sidebar title is one word in all six languages (Today, Statistics, Settings; Hoy,
/// Estadísticas, Ajustes; …), so stacked, the title stays on one line and shrinks to fit rather
/// than breaking inside its word. Spanish's "Estadísticas" is the longest: at AX5 it is about as
/// wide as the 13-inch iPad's sidebar row even with the whole width, and wrapped it would break
/// inside the word, as "Sta- / tistics" did beside the icon (1.4.1's unchecked AX5 follow-up;
/// gate 8's iPad PNG is the check). Half the size is the floor; the shorter titles keep their
/// full size.
private struct SidebarRowLabelStyle: LabelStyle {
    let stacked: Bool

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if stacked {
            VStack(alignment: .leading, spacing: 4) {
                configuration.icon
                configuration.title
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .allowsTightening(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Label(configuration)
        }
    }
}

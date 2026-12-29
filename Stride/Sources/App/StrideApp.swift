import SwiftUI
import SwiftData
import WidgetKit
import Combine

@main
struct StrideApp: App {
    /// The store, or why it could not be opened. Everything that touches data hangs off its
    /// `ready` state (upgrade race, E2E U123: a failed open used to fall back to an empty store).
    private let storeLaunch: AppStoreLaunch
    private var languageManager = LanguageManager.shared
    /// The account screen for a one-tap sign-in with no login sheet open (AccountChoiceRouter).
    private var accountRouter = AccountChoiceRouter.shared
    /// The first run's screens; `prepareStore` decides whether they show.
    private var firstRun = FirstRunModel.shared
    #if os(iOS)
    /// The app's phase — in an `App`, every scene's together: `.background` once the last one is.
    @Environment(\.scenePhase) private var scenePhase
    #endif

    init() {
        #if STRIDE_MAC_VARIANT
        // The Mac test variant (scripts/mac_variant/) traps here unless it is sandboxed, its store
        // is inside its own container and its bundle id is not the real app's — before anything
        // below opens a store or reads the Keychain (RELEASE-1.4.0.md D7).
        MacVariantLaunchCheck.enforce()
        #endif
        SentryBootstrap.start()   // crash/hang reporting; no-op until SentryDSN is set
        // The real store, or the error screen — never another store. The app is the only process
        // that may create or migrate it; once it has, the widget is told it may open it too
        // (SharedModelContainer.openForApp). Blocks up to ~3 s only while a store that exists
        // fails to open.
        self.storeLaunch = AppStoreLaunch(
            open: { SharedModelContainer.openForApp(reloadWidgets: { WidgetCenter.shared.reloadAllTimelines() }) },
            prepare: Self.prepareStore,
            report: AppStoreLaunch.reportToSentry)
        // The reminder actions (RELEASE-1.4.0.md D4): the delegate and the Mark Done / Add 1 /
        // Snooze categories, here and not in a `.task`. A button on a lock-screen banner launches a
        // terminated app in the background with no scene at all, and its response goes to whoever
        // is the delegate when launch finishes. After the store open, which the handler writes to.
        NotificationActionHandler.install()
        // Statistics' cache (RELEASE-1.4.1.md D3): its save, day, zone and activation observers,
        // for the process and not for a window, on both platforms — a scene-less save (that
        // reminder action, Siri) must reach it as surely as a window's.
        StatsCache.shared.installObservers()
        #if os(iOS)
        // The background refresh's launch handler (RELEASE-1.4.0.md D5), here for the same reason:
        // registration must be complete before launch finishes, and a refresh launches the app in
        // the background with no scene. Once per process; the hosted tests run inside this app,
        // and a second registration would get it killed (BackgroundSync.register).
        BackgroundSync.register()
        #if DEBUG
        BackgroundSync.runIfRequestedByLaunchArgument()
        #endif
        #else
        // One main window (RELEASE-1.4.0.md D3). ⌘N is New Habit now, not New Window, and without
        // this the window's tab bar (View → Show Tab Bar) still offered a + that opened a second
        // main window — with its own launch sync, its own copy of every app-level sheet. Before
        // any window exists: AppKit reads it when a window is created.
        NSWindow.allowsAutomaticWindowTabbing = false
        #endif
        // Copies of the user's data that nothing else ever removed, off the main thread: the
        // export files earlier share sheets wrote to tmp — backups, recovered edits, a deleted
        // account's among them (E2E S-DEL) — and the answers and cookies earlier builds left in
        // the shared URL cache and cookie store, the live session token among them (E2E S9). No
        // share sheet is open yet, and this build's requests use neither store.
        Task.detached(priority: .utility) {
            DataExportService.removeExportFiles()
            APIClient.purgeStoredHTTPState()
        }
        #if DEBUG
        // `-demoScenario accountConflict | accountUnknownOwner`: the account screen with fake
        // accounts and no network sign-in, for screenshots (AccountChoiceRouter.demoRequest).
        AccountChoiceRouter.shared.request = AccountChoiceRouter.demoRequest()
        // D14's switches, parsed once, before StoreService reads `-demoPro`; this prints the
        // `[StrideDebugLaunchFlags]` sentinel line.
        _ = StrideDebugLaunchFlags.current
        #endif
        // Instantiate StoreService now so its Transaction.updates listener is running before any
        // network work. It used to be created lazily, and on macOS the default Today tab never
        // touches it, so the listener waited until the launch sync had finished.
        //
        // And give it the Monday review notification's rule (RELEASE-1.5.1.md D4, review R4),
        // before any refresh can run: after each one, `.entitled` keeps or adds the request (switch
        // on, notifications allowed), `.none` removes it and leaves the switch on, `.unverified`
        // changes nothing. Never before the first refresh, so a cold launch's `isPro == false`
        // never removes it (data safety 4). Here and not on a window: a background launch with no
        // scene refreshes on `Transaction.updates` too.
        StoreService.shared.onEntitlementsRefreshed = { outcome in
            Self.applyReviewNotificationRule(after: outcome)
        }
        #if DEBUG
        // `-reviewNotification` (D9): the review notification's tap, delivered now, posted into the
        // inbox before any window exists — the cold launch from the tap, without waiting for a
        // Monday. The window then takes it as it would a real one (`ReviewTapDelivery`).
        if CommandLine.arguments.contains("-reviewNotification") {
            ShellInbox.shared.post(.weeklyReview(delivered: Date()))
        }
        #endif
    }

    /// The hook StoreService calls after each entitlements refresh (D4). `-demoPro` counts as
    /// entitled in DEBUG, as it unlocks every other Pro surface for the sweep.
    @MainActor
    private static func applyReviewNotificationRule(after outcome: EntitlementRefreshOutcome) {
        var entitled: Bool?
        switch outcome {
        case .entitled: entitled = true
        case .none: entitled = false
        case .unverified: entitled = nil
        }
        #if DEBUG
        if StrideDebugLaunchFlags.current.demoPro { entitled = true }
        #endif
        Task { @MainActor in
            await NotificationService.shared.applyReviewRule(entitled: entitled,
                                                             modelContainer: SharedModelContainer.opened)
        }
    }

    /// The launch's data work, once, on the real store and before anything syncs — so only after
    /// the open succeeded (AppStoreLaunch): on a store opened in its place these one-time
    /// migrations would spend their per-install flags (E2E U123). Each also refuses any store but
    /// the real one itself (`SharedModelContainer.isRealStore`).
    @MainActor
    private static func prepareStore(_ modelContainer: ModelContainer) {
        // Re-anchor legacy local-midnight records to UTC day-keys before any
        // streak math or sync runs (idempotent — see SharedModelContainer).
        SharedModelContainer.migrateRecordDayKeysIfNeeded(modelContainer)
        // Then the keys builds before 1.4.1 wrote on a non-Gregorian device, put back on their
        // real days (X2, DayKeyRepair): every launch, before any sync can push them or a widget on
        // such a device opens the store. It runs the delivery-state rule below first when it has
        // something to repair (a 1.3.0 store's rows are "never delivered" until that rule).
        SharedModelContainer.repairDayKeysIfNeeded(modelContainer,
                                                   reloadWidgets: { WidgetCenter.shared.reloadAllTimelines() })
        // Before any sync: the 1.3.1 migrated-rows rule (rows a 1.3.0 snapshot already pushed
        // count as delivered, so a full pull may delete them if another device did) and the
        // owner-unknown note. Once per install each; the Keychain read is the one AuthService
        // makes anyway. See SyncService.prepareLaunch.
        SyncService.prepareLaunch(context: modelContainer.mainContext, defaults: .standard,
                                  hasStoredSession: KeychainSessionTokenStore().read() != nil)
        #if DEBUG
        // DEBUG-only, like `-paywall`: populate() erases the store (habits, check-ins, groups)
        // without queueing tombstones, and this file is compiled into StrideMac too, where
        // `open -a Stride --args -demo` reaches a Release build. There it wiped a real store,
        // and on a signed-in account the next push spread the demo set to every device. Every
        // caller (a11y_sweep.sh) builds Debug.
        if CommandLine.arguments.contains("-demo") {
            // `-demoScenario plurals|weekly` picks the plural acceptance data set.
            DemoData.populate(container: modelContainer, scenario: .fromLaunchArguments())
        }
        #endif
        // The first run, on what the store and the Keychain hold now: never over habits, nor over a
        // session whose sync would bring an account's in behind it.
        FirstRunModel.shared.decide(in: modelContainer.mainContext)
        #if DEBUG
        if let screen = StrideDebugLaunchFlags.current.firstRun { FirstRunModel.shared.show(screen) }
        #endif
        #if os(macOS)
        // The badge's, the snoozes' and the activation's triggers, for the process rather than
        // the window: a Mac app outlives its windows (`installProcessTriggers`).
        installProcessTriggers(over: modelContainer)
        #endif
    }

    var body: some Scene {
        windowGroup
        #if os(macOS)
        Settings {
            StoreGateView(launch: storeLaunch) { modelContainer in
                SettingsView()
                    // The window's title, as 1.3.x's SettingsView set it itself: since 1.4.0 the
                    // shell titles its places, and SettingsView sets none (RELEASE-1.4.0.md D2).
                    .navigationTitle("Settings")
                    .modelContainer(modelContainer)
            }
            .environment(\.locale, languageManager.locale ?? .current)
            // A bare List has no size of its own, and since 1.4.0 this window is the Mac's only
            // Settings (D2): room for the account rows and the export buttons' inline lines
            // without a scroll at first sight (D3).
            .frame(minWidth: 460, idealWidth: 520, minHeight: 520)
        }
        #endif
    }

    private var windowGroup: some Scene {
        #if os(macOS)
        // An id, so Window → Stride ⌘0 can open the main window again when none is left
        // (`MainWindows`, D3). Still a WindowGroup, not a single `Window`, which could change
        // whether closing the window quits the app and what a login link arriving with no window
        // open does; both stay as in 1.3.x this way (design review,
        // "mac-main-window-unrecoverable").
        WindowGroup(id: MainWindows.id) {
            mainWindowContent
                .countsAsMainWindow()
                #if DEBUG
                // `-windowSize <W>x<H>`: the store-screenshot frame (LaunchWindowSize, below).
                .background(LaunchWindowSize.Applier())
                #endif
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 900, height: 650)
        .commands { StrideCommands() }
        #else
        WindowGroup {
            mainWindowContent
        }
        // Leaving the app asks for a background refresh (D5), so what is still unsent — a check-in
        // whose push was cut off by the suspension, or one the widget makes later in its own
        // process, which is not known to be allowed to submit — reaches the server without the
        // app being opened. Once per trip to the background, not per window: the App's phase is
        // every scene's together. Only while a session is stored (`scheduleIfSignedIn`).
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            BackgroundRefresh.scheduleIfSignedIn(reason: .sceneBackground)
        }
        #endif
    }

    /// A main window's content: the app over its store, or the store's error screen.
    private var mainWindowContent: some View {
        StoreGateView(launch: storeLaunch) { modelContainer in
            app(over: modelContainer)
        }
        .environment(\.locale, languageManager.locale ?? .current)
    }

    /// The app itself, over the opened store, in a window of its own: the window's shell is made
    /// here (`WindowShell`) rather than inside ContentView, so a URL the window receives can ask it
    /// to present History (`openURL`), and with it what tells whether the window already shows a
    /// presentation (`WindowPresentation`).
    private func app(over modelContainer: ModelContainer) -> some View {
        WindowShell { shell, presentation in
            window(over: modelContainer, shell: shell, presentation: presentation)
        }
    }

    private func window(over modelContainer: ModelContainer, shell: ShellState,
                        presentation: WindowPresentation) -> some View {
        ContentView(shell: shell)
            .task {
                // Entitlements FIRST. Transaction.currentEntitlements is a local read that works
                // offline and returns in milliseconds. It used to be the last of four awaits,
                // behind notifications, the sync (up to 10 s waiting for session restore, then
                // network with default timeouts) and product loading (up to 30 s of retries),
                // so on a poor connection a Lifetime owner saw Pro locked — "Upgrade to Pro"
                // in Settings, the paywall instead of Weekly Review — for most of a minute.
                await StoreService.shared.refreshPurchasedProducts()
                await setupNotifications(modelContainer)
                await Self.syncIfLoggedIn(modelContainer)
                await StoreService.shared.loadProducts()
            }
            #if DEBUG
            // `-openHistory <habit> [-historyDay <days>]`: History over the launch, for the a11y
            // sweep (`launchHistoryRequest`).
            .task { @MainActor in Self.openLaunchHistory(in: shell, context: modelContainer.mainContext) }
            #endif
            #if os(iOS)
            // The Mac has these two, and its activation pass, once per process instead
            // (`installProcessTriggers`): a Mac app outlives its windows, and its Dock badge with it.
            //
            // Every SwiftData save in the app, not a list of call sites. Only check-ins used to
            // reload the widget, so adding, deleting, archiving, renaming or reordering a habit —
            // or a sync pulling in another device's check-ins — left it stale until its next
            // scheduled refresh at midnight; a deleted habit stayed listed, and tapping it did
            // nothing. A new save site can't forget this.
            //
            // 1.4.0: and the badge, the snoozes and the banners (RELEASE-1.4.0.md D3, D4). A
            // check-in from the widget runs in another process and one from another device
            // arrives by sync; neither passes through `CheckInEffects`, so this pass is what
            // cancels a snooze, withdraws a banner and recounts the badge for them.
            .onReceive(
                NotificationCenter.default.publisher(for: .habitDataChanged)
                    .merge(with: NotificationCenter.default.publisher(for: ModelContext.didSave))
                    .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
            ) { _ in
                WidgetCenter.shared.reloadAllTimelines()
                NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
            }
            // The day changed under a running app (midnight, or the wake after it): yesterday's
            // banners go, the badge counts the new day's habits as remaining again, and a snooze
            // cancelled for "done today" is judged on the new today. Posted on no particular
            // thread, hence the hop.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                NotificationService.shared.pruneDeliveredBeforeToday()
            }
            // The zone or the clock changed (travel, a manual change, a DST night): "today", its
            // quiet days and whether a reminder time is still ahead are read again, so the full
            // reminder plan runs, as on the day change (RELEASE-1.5.0.md D4, Gemini A5).
            .onReceive(
                NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
                    .merge(with: NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification))
                    .receive(on: DispatchQueue.main)
            ) { _ in
                NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                // The widget's entries are keyed by the old zone's days (its midnight entry too),
                // and this pass saves nothing, so the didSave reload never comes (pre-freeze review).
                WidgetCenter.shared.reloadAllTimelines()
            }
            #endif
            // One-tap sign-in: the magic link in the email is a universal link
            // (`https://stride-api.colorarchive.me/login?token=…`, the associated-domains
            // entitlement + the server's AASA file). Which modifier receives it depends on the
            // platform and launch path — macOS delivers universal links as a browsing-web
            // user activity, which `.onOpenURL` never sees — so both are wired, and
            // AuthService ignores a second delivery of the same tap. Links that fail to
            // open the app (Gmail's link proxy, in-app mail browsers) land on the /login
            // page with the token to paste, as before.
            //
            // And since 1.4.1 a checked, noted widget row: `stride://history?…` opens that habit's
            // History (D7). The two never meet (`AppURLRoute`): a history link goes nowhere near
            // AuthService, and only a login link's exact shape reaches it.
            .onOpenURL { url in openURL(url, shell: shell, presentation: presentation, modelContainer) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL else { return }
                openURL(url, shell: shell, presentation: presentation, modelContainer)
            }
            // Deliver links to the window that is already open. Without this, macOS opens a
            // second main window for every incoming URL (WindowGroup's default).
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            // The account screen as the continuation of a one-tap sign-in (handleLoginLink).
            // Never presented by a launch or foreground sync: those block silently.
            .sheet(item: Bindable(accountRouter).request) { request in
                AccountChoiceSheet(request: request) { accountRouter.request = nil }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: Bindable(firstRun).isShowing, onDismiss: { followFirstRun(in: shell) }) {
                OnboardingView(model: firstRun)
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.willEnterForegroundNotification
            )) { _ in
                Task { @MainActor in
                    // The badge, and the snoozes and banners of what the widget or another device
                    // checked in meanwhile; then banners from before today (D4).
                    NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                    NotificationService.shared.pruneDeliveredBeforeToday()
                    // A subscription can lapse, renew or be refunded while backgrounded;
                    // nothing else re-reads entitlements after launch.
                    await StoreService.shared.refreshPurchasedProducts()
                    await Self.syncIfLoggedIn(modelContainer)
                }
            }
            #else
            .sheet(isPresented: Bindable(firstRun).isShowing, onDismiss: { followFirstRun(in: shell) }) {
                OnboardingView(model: firstRun)
            }
            // The Mac's didBecomeActive pass is the process's, not the window's: see
            // `installProcessTriggers`.
            #endif
            .modelContainer(modelContainer)
    }

    /// The first run is gone: New Habit or the login sheet, when that is what it was left for.
    private func followFirstRun(in shell: ShellState) {
        switch firstRun.takeFollowUp() {
        case .newHabit: shell.request = .newHabit
        case .signIn: shell.asksForSignIn = true
        case nil: break
        }
    }

    /// The launch and foreground sync over the app's own services. Static, so the Mac's
    /// process-wide activation pass (`installProcessTriggers`) runs the same one with no window.
    @MainActor
    private static func syncIfLoggedIn(_ modelContainer: ModelContainer) async {
        await syncIfLoggedIn(modelContainer, auth: .shared, sync: .shared) { modelContainer in
            // A pull can change a habit's kind, days or reminder time, and pending requests keep
            // what they were scheduled with: a Mon/Wed/Fri habit made daily on the phone kept its
            // three weekday triggers here, and a kind change kept the other button, until the next
            // cold launch — on iOS, days (RELEASE-1.4.0.md D4; design review,
            // "stale-category-addone-untoggles-binary"). Every habit's requests are replaced
            // whole. No prune: that stays with the launch pass, see `scheduleAllHabitReminders`.
            NotificationService.shared.scheduleAllHabitReminders(modelContainer: modelContainer)
        }
    }

    /// The launch and foreground sync (iOS willEnterForeground, macOS didBecomeActive), with the
    /// services injected for the hosted tests. `afterSync` runs only after a sync that ran to the
    /// end.
    ///
    /// Since 1.4.0 a background launch can leave this process with a stored session and no user —
    /// its one session check failed offline — and the user's next open resumes that process
    /// (RELEASE-1.4.0.md D5; design review, "bg-launch-leaves-currentUser-nil"). 1.3.x's
    /// `guard isLoggedIn` then turned every foreground sync away for the life of the process, while
    /// background runs kept syncing from the remembered account. So, in this order:
    /// 1. ask the server about the stored session again when no user is known
    ///    (`recheckStoredSessionIfNeeded`) — signs the device back in, or finds the session gone;
    /// 2. wait out a sync in flight, so a stale background run cannot turn this one away (it
    ///    returns false to a second caller rather than queueing it);
    /// 3. sync when there is a session to sync with (`currentSyncSession`: the stored token and
    ///    its account, loaded user or not), not only when a user is loaded — the sync resolves the
    ///    session itself, as background runs and Erase's pre-erase sync always have. A recheck
    ///    that got no answer therefore still attempts the push.
    ///
    /// One pass at a time per SyncService: a call that finds one already rechecking, waiting or
    /// syncing returns at once, and that pass's sync covers it. Shipped builds got this from
    /// SyncService turning the second of two overlapping syncs away; step 2's wait queues callers
    /// instead, and passes overlap routinely: the window's `.task` and didBecomeActive at a Mac
    /// launch, each ⌘-Tab back during a slow sync, a willEnterForeground during the iOS launch
    /// sync. Each would have queued a full sync of its own after the one in flight, and sent its
    /// own recheck while no user was loaded (W3 review). Keyed by the instance, so a hosted test's
    /// services never meet the host app's own launch pass.
    @MainActor
    static func syncIfLoggedIn(_ modelContainer: ModelContainer, auth: AuthService, sync: SyncService,
                               afterSync: (ModelContainer) -> Void) async {
        let pass = ObjectIdentifier(sync)
        guard foregroundPasses.insert(pass).inserted else { return }
        defer { foregroundPasses.remove(pass) }
        await auth.recheckStoredSessionIfNeeded()
        await sync.waitUntilIdle()
        guard auth.currentSyncSession() != nil else { return }
        // Automatic: skipped while the server has asked this device to wait, or failures are
        // backing off. Sync Now in Settings still goes at once.
        if await sync.sync(context: modelContainer.mainContext, trigger: .automatic) {
            afterSync(modelContainer)
        }
    }

    /// The SyncServices a foreground pass is under way for (`syncIfLoggedIn`).
    @MainActor private static var foregroundPasses: Set<ObjectIdentifier> = []

    /// A URL handed to this window: History for a history link, the sign-in path for a login
    /// link, nothing for anything else (`AppURLRoute`).
    @MainActor
    private func openURL(_ url: URL, shell: ShellState, presentation: WindowPresentation,
                         _ modelContainer: ModelContainer) {
        switch AppURLRoute.of(url, calendar: .current) {
        case .history:
            if let request = Self.historyRequest(for: url, in: modelContainer.mainContext) {
                Self.present(request, in: shell, presenting: presentation.isPresenting)
            }
        case .signIn:
            handleLoginLink(url, modelContainer)
        case .other:
            break
        }
    }

    /// The shell request a history link asks for (`ShellRequest.history`), or nil: not a history
    /// link, or its habit is not here (deleted, archived, or never synced to this device) — then
    /// the app just opens. A day after today opens on today (History never shows a future day,
    /// D8). Static, for the hosted tests.
    @MainActor
    static func historyRequest(for url: URL, in context: ModelContext, now: Date = Date(),
                               calendar: Calendar = .current) -> ShellRequest? {
        guard case .history(let habitID, let day) = AppURLRoute.of(url, calendar: calendar) else { return nil }
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.id == habitID && !$0.isArchived })
        guard let count = try? context.fetchCount(descriptor), count > 0 else { return nil }
        let opensOn = HabitCalendar.dayKey(forInstant: day, calendar: calendar)
            > HabitCalendar.dayKey(forInstant: now, calendar: calendar) ? now : day
        return .history(habitID: habitID, day: opensOn)
    }

    #if DEBUG
    /// `-openHistory <habit> [-historyDay <days>]`: the request for that habit's History, so
    /// scripts/a11y_sweep.sh can capture it — `simctl` has no touch input, and the sweep can only
    /// capture what a launch argument opens (RELEASE-1.4.1.md gate 8: History at default and AX5
    /// sizes). DEBUG-only like `-paywall` and `-statsScrollTo`; the sweep passes it with `-demo`,
    /// whose set `prepareStore` has written by the time the window asks.
    ///
    /// - `<habit>`: a habit's exact name, or else its index among the habits Stats lists (not
    ///   archived; by `sortOrder`, then creation): `"Read 30 min"` or `1` in the demo set.
    /// - `<days>`: days from today, 0 by default, so `-20` is twenty days back. A day after today
    ///   opens on today, as a history link's does (D8).
    ///
    /// Nil without `-openHistory`, or when no habit matches: the app then just opens.
    @MainActor
    static func launchHistoryRequest(arguments: [String] = CommandLine.arguments, in context: ModelContext,
                                     now: Date = Date(), calendar: Calendar = .current) -> ShellRequest? {
        guard let flag = arguments.firstIndex(of: "-openHistory"), flag + 1 < arguments.count else { return nil }
        let wanted = arguments[flag + 1]
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { !$0.isArchived },
                                                sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])
        guard let habits = try? context.fetch(descriptor),
              let habit = habits.first(where: { $0.name == wanted })
                ?? Int(wanted).flatMap({ habits.indices.contains($0) ? habits[$0] : nil })
        else { return nil }
        var days = 0
        if let dayFlag = arguments.firstIndex(of: "-historyDay"), dayFlag + 1 < arguments.count,
           let asked = Int(arguments[dayFlag + 1]) {
            days = min(asked, 0)
        }
        guard let day = calendar.date(byAdding: .day, value: days, to: now) else { return nil }
        return .history(habitID: habit.id, day: day)
    }

    /// Whether a window has asked yet: once per process, as the Mac's `-tab 2` (a second iPad
    /// window parses the same arguments).
    @MainActor private static var launchHistoryAsked = false

    /// Sets the shell's request straight away, as `-paywall` presents its sheet: the sweep skips
    /// the onboarding (`-stride_onboarding_completed YES`), so nothing else is up at launch.
    @MainActor
    private static func openLaunchHistory(in shell: ShellState, context: ModelContext) {
        guard !launchHistoryAsked else { return }
        launchHistoryAsked = true
        if let request = launchHistoryRequest(in: context) ?? launchReviewRequest() { shell.request = request }
        if let habitID = launchStatsHabitID(in: context) { shell.statsHabitID = habitID }
        if let scope = launchStatsScope(in: context) { shell.statsScope = scope }
        writeLaunchShareReview(in: context)
    }

    /// `-shareReview <path> [-shareReviewNotes] [-shareReviewWeek last]` (RELEASE-1.5.1.md D6,
    /// D9): this week's (or last week's) share image, as the review's share sheet draws it (notes
    /// off unless `-shareReviewNotes`), written
    /// to `<path>` as a PNG for the capture (G6), since `simctl` cannot tap the share button.
    /// DEBUG-only like `-openReview`; it prints what it did. A Release build writes the picture
    /// nowhere but the share sheet (Data safety 5).
    @MainActor
    static func writeLaunchShareReview(arguments: [String] = CommandLine.arguments, in context: ModelContext,
                                       now: Date = Date()) {
        guard let flag = arguments.firstIndex(of: "-shareReview"), flag + 1 < arguments.count else { return }
        let url = URL(fileURLWithPath: arguments[flag + 1])
        let includeNotes = arguments.contains("-shareReviewNotes")
        let weeksBack = arguments.firstIndex(of: "-shareReviewWeek").map { $0 + 1 < arguments.count && arguments[$0 + 1] == "last" ? 1 : 0 } ?? 0
        guard let content = WeeklyReviewShare.currentWeek(in: context, now: now, weeksBack: weeksBack, locale: appLocale),
              let data = WeeklyReviewShare.pngData(content, includeNotes: includeNotes, locale: appLocale)
        else {
            print("[shareReview] nothing to draw (no habits)")
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            print("[shareReview] wrote \(url.path) (notes \(includeNotes ? "on" : "off"))")
        } catch {
            print("[shareReview] could not write \(url.path): \(error)")
        }
    }

    /// `-openReview this|last|<yyyy-mm-dd>` (RELEASE-1.4.2.md W8; the date since 1.5.0, D6): the
    /// Weekly Review on this week, last week, or the week containing that day (a later day opens
    /// this week, as any request does), as a Pro press would issue it, and for anyone else the
    /// paywall that resumes it (D8's `.weeklyReview` trigger), so the sweep and the Mac captures
    /// can draw both (`simctl` has no touch input). DEBUG-only like `-openHistory`.
    @MainActor
    static func launchReviewRequest(arguments: [String] = CommandLine.arguments, now: Date = Date(),
                                    calendar: Calendar = .current, isPro: Bool? = nil) -> ShellRequest? {
        guard let flag = arguments.firstIndex(of: "-openReview"), flag + 1 < arguments.count else { return nil }
        let isPro = isPro ?? StoreService.shared.isPro
        let thisWeek = WeeklyReviewMath.weekRange(containing: now, in: calendar)
        let week: WeeklyReviewMath.WeekRange
        switch arguments[flag + 1] {
        case "this": week = thisWeek
        case "last": week = thisWeek.previous
        default:
            guard let day = reviewDayKey(arguments[flag + 1]) else { return nil }
            week = min(WeeklyReviewMath.weekRange(containing: day, in: calendar), thisWeek)
        }
        let review = MenuCommandRules.ProDestination.review(week: week.monday)
        return ShellRequest(isPro ? review : .paywall(trigger: .weeklyReview, resume: review))
    }

    /// `yyyy-mm-dd` as that day's day-key (its UTC midnight, `HabitCalendar.utc`), so the week is
    /// the same in every zone; nil for anything else, or a day that does not exist (2026-02-30).
    static func reviewDayKey(_ text: String) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let key = HabitCalendar.utc.date(from: DateComponents(year: year, month: month, day: day))
        else { return nil }
        let back = HabitCalendar.utc.dateComponents([.year, .month, .day], from: key)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return key
    }

    /// `-statsHabit <habit name | index>` (W8): the habit Statistics shows, matched as
    /// `-openHistory`'s, so the sweep can draw a habit other than the first. DEBUG-only.
    @MainActor
    static func launchStatsHabitID(arguments: [String] = CommandLine.arguments, in context: ModelContext) -> UUID? {
        guard let flag = arguments.firstIndex(of: "-statsHabit"), flag + 1 < arguments.count else { return nil }
        let wanted = arguments[flag + 1]
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { !$0.isArchived },
                                                sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])
        guard let habits = try? context.fetch(descriptor) else { return nil }
        return (habits.first(where: { $0.name == wanted })
            ?? Int(wanted).flatMap({ habits.indices.contains($0) ? habits[$0] : nil }))?.id
    }

    /// `-openStats all|group:<name>` (RELEASE-1.5.1.md D9): Statistics on All's or that group's
    /// Overview (D1), for the sweep's frames; it selects no tab (`-tab 1` does). Wins over
    /// `-statsHabit` when both are given. A name no group has is nil, and Statistics opens as
    /// it would without the flag; a group with no live member falls back to All there
    /// (`StatsScope.resolve`). DEBUG-only, as `-statsHabit`.
    @MainActor
    static func launchStatsScope(arguments: [String] = CommandLine.arguments, in context: ModelContext) -> StatsScope? {
        guard let flag = arguments.firstIndex(of: "-openStats"), flag + 1 < arguments.count else { return nil }
        let wanted = arguments[flag + 1]
        if wanted == "all" { return .all }
        let prefix = "group:"
        guard wanted.hasPrefix(prefix) else { return nil }
        let name = String(wanted.dropFirst(prefix.count))
        let descriptor = FetchDescriptor<HabitGroup>(sortBy: [SortDescriptor(\.sortOrder)])
        guard let groups = try? context.fetch(descriptor) else { return nil }
        return groups.first(where: { $0.name == name }).map { .group($0.id) }
    }
    #endif

    /// Hands a history link's request to the window's shell — or leaves the shell as it is, and the
    /// app just comes forward, as for a habit that is not here (W2 review, "W2-URL-1"):
    /// - while a menu Export is in progress (the Mac's; the widget that sends these is iOS-only);
    /// - while the window already shows a presentation (`presenting`): a sheet, cover or alert a
    ///   view in it put up — Today's Add Habit, a row's Edit sheet or Note alert, the login sheet,
    ///   the account screen, the onboarding — or the shell's own, History included. SwiftUI cannot
    ///   present the shell's sheet over it ("already presenting"), and the request stayed set:
    ///   measured on the iOS 26.5 simulator, SwiftUI then presents it by itself the moment the
    ///   other one closes — History popping up over Today when the user finishes adding a habit,
    ///   long after the tap — and until then an equal request from the next tap changes nothing.
    ///   What is up is never dismissed for the link either: that would throw away an Add Habit or
    ///   Edit draft, or cut a sign-in short. The Mac's menu commands follow the same rule under a
    ///   sheet (`MenuCommandPress`).
    ///
    /// Otherwise the request is set, replacing any earlier one not yet on screen. Not cleared and
    /// set again on a later turn, either (the review's suggestion for a request SwiftUI had
    /// dropped): measured, that races SwiftUI's own retry of the dropped sheet and can leave the
    /// request set with nothing presented — the dead link itself. Static, for the hosted tests.
    @MainActor
    static func present(_ request: ShellRequest, in shell: ShellState, presenting: Bool) {
        if case .export = shell.request { return }
        guard !presenting else { return }
        shell.request = request
    }

    /// Signs in from a login link when signed out, then syncs — the same sync SettingsView runs
    /// when `isLoggedIn` turns true, needed here because Settings may not be on screen (or, on
    /// macOS, open at all). SyncService ignores the second of two overlapping syncs.
    ///
    /// Between the two, the owner is settled (`SyncService.settleSignIn`) exactly as a typed
    /// code settles it in LoginView: a link into an account that does not own this device's
    /// habits continues with the account screen, and the sync after it is blocked until the
    /// choice (it makes no request). If the login sheet is open — waiting on "Check your email"
    /// — it shows the screen itself, in its own sheet; otherwise it is presented here.
    @MainActor
    private func handleLoginLink(_ url: URL, _ modelContainer: ModelContainer) {
        Task { @MainActor in
            guard await AuthService.shared.handleLoginLink(url) == .signedIn else { return }
            let context = modelContainer.mainContext
            if accountRouter.loginFlowsOpen == 0,
               case .chooseAccountData(let conflict) = SyncService.shared.settleSignIn(in: context) {
                accountRouter.request = AccountChoiceRequest(conflict: conflict)
                return
            }
            await SyncService.shared.sync(context: context)
        }
    }

    @MainActor
    private func setupNotifications(_ modelContainer: ModelContainer) async {
        // The badge on launch, with the snoozes and banners of habits already done today, and the
        // banners delivered before today (RELEASE-1.4.0.md D3, D4).
        NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
        NotificationService.shared.pruneDeliveredBeforeToday()

        // Re-schedule if reminders were previously enabled
        if NotificationService.shared.isReminderEnabled {
            let status = await NotificationService.shared.checkPermission()
            if status == .authorized {
                // Over the store: on a perfect day the evening's overlay (RELEASE-1.5.0.md D4).
                NotificationService.shared.scheduleReminders(modelContainer: modelContainer)
            }
        }

        // Re-schedule per-habit reminders
        NotificationService.shared.rescheduleAllHabitReminders(modelContainer: modelContainer)
    }
}

/// One window's shell, made for the window and handed to its ContentView (which would otherwise
/// make its own, `ContentView.init(shell:)`), so the window's URL handlers can set its request —
/// with the window's `WindowPresentation`, which they ask first. `@State`, so each window has its
/// own and keeps it for the window's life, as ContentView's did.
private struct WindowShell<Content: View>: View {
    @State private var shell = ShellState()
    @State private var presentation = WindowPresentation()
    @ViewBuilder let content: (ShellState, WindowPresentation) -> Content

    var body: some View {
        content(shell, presentation)
            .background(WindowPresentation.Reader(presentation: presentation))
    }
}

/// Whether one window already shows a presentation (`StrideApp.present(_:in:presenting:)`). On
/// iOS: its root view controller has presented one — every sheet, full-screen cover and alert
/// SwiftUI puts up in the window, the shell's or a view's inside it, is a modal presentation
/// there. On the Mac: a sheet is attached to it (an alert is a sheet there too), or it is one.
/// The window is the one `Reader`, a view in the window's content, finds itself in.
@MainActor
final class WindowPresentation {
    #if os(iOS)
    weak var window: UIWindow?

    var isPresenting: Bool { Self.isPresenting(window) }

    static func isPresenting(_ window: UIWindow?) -> Bool {
        window?.rootViewController?.presentedViewController != nil
    }

    /// An empty view that hands its window to `presentation` (as LaunchWindowSize's Applier and
    /// MenuCommands' MainWindowReader do on the Mac). It draws nothing and takes no touches.
    struct Reader: UIViewRepresentable {
        let presentation: WindowPresentation

        func makeUIView(context: Context) -> ProbeView {
            let view = ProbeView()
            view.presentation = presentation
            return view
        }

        func updateUIView(_ view: ProbeView, context: Context) {
            view.presentation = presentation
        }

        final class ProbeView: UIView {
            weak var presentation: WindowPresentation? {
                didSet { presentation?.window = window }
            }

            override init(frame: CGRect) {
                super.init(frame: frame)
                isUserInteractionEnabled = false
                accessibilityElementsHidden = true
            }

            required init?(coder: NSCoder) { nil }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                presentation?.window = window
            }
        }
    }
    #else
    weak var window: NSWindow?

    var isPresenting: Bool { Self.isPresenting(window) }

    static func isPresenting(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return window.attachedSheet != nil || window.sheetParent != nil
    }

    /// An empty view that hands its window to `presentation`. It draws nothing and takes no clicks.
    struct Reader: NSViewRepresentable {
        let presentation: WindowPresentation

        func makeNSView(context: Context) -> ProbeView {
            let view = ProbeView()
            view.presentation = presentation
            return view
        }

        func updateNSView(_ view: ProbeView, context: Context) {
            view.presentation = presentation
        }

        final class ProbeView: NSView {
            weak var presentation: WindowPresentation? {
                didSet { presentation?.window = window }
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                presentation?.window = window
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
    #endif
}

#if os(macOS)
extension StrideApp {
    /// The Mac's process-wide triggers (`installProcessTriggers`), held for the life of the process.
    @MainActor private static var processTriggers: [AnyCancellable] = []

    /// The Mac's three refresh triggers — a save, the day changing, the app becoming active — once
    /// per process (RELEASE-1.4.0.md D3, D4). iOS hangs them on the window (`app(over:)`), and so
    /// did W6's first cut on the Mac (W6 review). But a Mac app outlives its windows: after ⌘W on
    /// the main window Stride stays in the Dock, its badge with it (`setBadgeCount`, since 1.4.0),
    /// for as long as the user leaves it, and every observer the window held went with the window.
    /// So, with the main window closed overnight: midnight passed and nothing heard it, the
    /// morning's ⌘-Tab back was heard by nothing either, and the Dock showed last night's count —
    /// no badge, every habit done — over a day with all of them due. A Sync Now from Settings or
    /// the menu pulled the phone's check-in, and that habit's snooze still fired (D4); yesterday's
    /// banners stayed; Settings, alone on screen, kept its Pro rows and sync state from before.
    /// Nothing caught up until a main window opened again.
    ///
    /// Called by `prepareStore`: only once the real store is open — at launch, or by the error
    /// screen's Try Again — never over one that did not open (AppStoreLaunch), and after the
    /// launch's own data work. A main window's launch pass (its `.task`) still runs when it opens.
    @MainActor
    private static func installProcessTriggers(over modelContainer: ModelContainer) {
        guard processTriggers.isEmpty else { return }
        let center = NotificationCenter.default
        processTriggers = [
            // Every SwiftData save in the process and every `habitDataChanged`, throttled, as iOS's
            // window observer is (its comment says why each of these): the widget, then the
            // badge, the snoozes and the banners of what this pass is the only one to see — the
            // widget's check-ins and another device's, pulled by any sync, Settings' and the
            // menu's Sync Now included.
            center.publisher(for: .habitDataChanged)
                .merge(with: center.publisher(for: ModelContext.didSave))
                .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
                .sink { _ in
                    MainActor.assumeIsolated {
                        WidgetCenter.shared.reloadAllTimelines()
                        NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                    }
                },
            // The day changed under a running app (midnight, or the wake after it): yesterday's
            // banners go, the badge counts the new day's habits as remaining again, and a snooze
            // cancelled for "done today" is judged on the new today. Posted on no particular
            // thread, hence the hop.
            center.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)
                .sink { _ in
                    MainActor.assumeIsolated {
                        NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                        NotificationService.shared.pruneDeliveredBeforeToday()
                    }
                },
            // The zone or the clock changed: the full reminder plan, as on the day change
            // (RELEASE-1.5.0.md D4, Gemini A5).
            center.publisher(for: .NSSystemTimeZoneDidChange)
                .merge(with: center.publisher(for: .NSSystemClockDidChange))
                .receive(on: DispatchQueue.main)
                .sink { _ in
                    MainActor.assumeIsolated {
                        NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                },
            // A Mac app can stay open for days; re-read entitlements when it comes forward so a
            // lapsed or renewed subscription is reflected without a relaunch — and sync, as iOS
            // does on willEnterForeground. Without it nothing on the Mac met a revoked session's
            // 401 or the pause switch's 503 until a relaunch or Sync Now, so Today's "Sign in
            // again" row and "Sync paused" (acceptance (9)) never showed on a Mac left open
            // (review critic-3). Automatic: it waits out the owner's backoff window. First the Dock
            // badge, the snoozes and the banners, as iOS on willEnterForeground (D3, D4).
            center.publisher(for: NSApplication.didBecomeActiveNotification)
                .receive(on: DispatchQueue.main)
                .sink { _ in
                    Task { @MainActor in
                        NotificationService.shared.refreshAfterDataChange(modelContainer: modelContainer)
                        NotificationService.shared.pruneDeliveredBeforeToday()
                        await StoreService.shared.refreshPurchasedProducts()
                        await syncIfLoggedIn(modelContainer)
                    }
                },
        ]
    }
}

#if DEBUG
/// `-windowSize <W>x<H>` (e.g. `-windowSize 1440x900`): the main window's FRAME, title bar
/// included, in points — DEBUG builds on the Mac only (RELEASE-1.4.1.md W0, P3b). It is what
/// `screencapture -o -l <window id>` captures, so at @2x a 1440x900 frame is exactly the
/// 2880×1800 the Mac App Store's APP_DESKTOP slot takes; scripts/mac_variant/capture.sh asserts
/// that size. `.defaultSize` (900×650) is only a first-launch default that a restored frame
/// overrides, and it sizes the content rather than the frame, so the frame is set on the
/// NSWindow itself, once per process, on the first main window: a window ⌘0 opens later keeps
/// its own size. Centred on that window's screen; a frame larger than the screen's visible area
/// is set anyway and macOS may shrink it, which capture.sh's size check then reports.
///
/// Compiled out of Release, so no shipping build reads the flag (the variant is always Debug:
/// mac_variant/build.sh); iOS has no such code at all. A missing or malformed value changes
/// nothing. AppKit
/// also reads `-windowSize 1440x900` as a `windowSize` argument-domain default, which nothing
/// uses.
enum LaunchWindowSize {
    /// The requested frame size, or nil.
    static let requested: CGSize? = parse(CommandLine.arguments)

    /// `<W>x<H>`, whole points, each 200…10000.
    static func parse(_ arguments: [String]) -> CGSize? {
        guard let flag = arguments.firstIndex(of: "-windowSize") else { return nil }
        let valueIndex = arguments.index(after: flag)
        guard valueIndex < arguments.endIndex else {
            print("[LaunchWindowSize] -windowSize needs a value such as 1440x900; ignored")
            return nil
        }
        let parts = arguments[valueIndex].lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              (200...10_000).contains(width), (200...10_000).contains(height) else {
            print("[LaunchWindowSize] -windowSize \(arguments[valueIndex]) is not <W>x<H>; ignored")
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// Once per process.
    @MainActor private static var applied = false

    @MainActor fileprivate static func apply(to window: NSWindow) {
        guard let size = requested, !applied else { return }
        applied = true
        // After SwiftUI has finished placing the new window (its default size, or a restored
        // frame), so this frame is the last word.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
                let origin = NSPoint(x: (visible.midX - size.width / 2).rounded(),
                                     y: (visible.midY - size.height / 2).rounded())
                window.setFrame(NSRect(origin: origin, size: size), display: true)
                print("[LaunchWindowSize] main window frame \(Int(window.frame.width))x\(Int(window.frame.height)) pt, backing scale \(window.backingScaleFactor)")
            }
        }
    }

    /// An empty view that hands its window to `apply` (as MenuCommands' MainWindowReader does).
    struct Applier: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { WindowSizingView() }
        func updateNSView(_ view: NSView, context: Context) {}

        private final class WindowSizingView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let window { LaunchWindowSize.apply(to: window) }
            }

            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
    }
}
#endif
#endif

#if DEBUG
/// RELEASE-1.4.2.md D14: the launch switches the Pro sweep and the paywall fixtures use, DEBUG-only
/// like `-paywall` (ContentView) and `-demo` (`prepareStore`). Launch arguments cannot reach a
/// store build (only Xcode, simctl and XCUITest pass them), but the Mac app can be started with
/// `open --args`, so none of this is compiled into Release at all.
///
/// - `-demoPro`: `StoreService.isPro` is true. W8 adds `DemoData.Scenario.pro` under `-demo`;
///   the free `.standard` set stays as it is.
/// - `-paywallFixture <state>`: the paywall drawn from a `PaywallModel` fixture (W2 names the
///   states, W3 draws them). Parsed and inert until then.
/// - `-paywallScrollTo cta|terms|plans`: scrolls the paywall on launch, as `-statsScrollTo` does
///   (W3's anchors). Parsed and inert until then.
/// - `-inlineCard none|week|missed|reminder`: fixes Today's inline card (W7; `missed` and
///   `reminder` since RELEASE-1.5.0.md V5, the D5 cards).
///
/// The guards: StrideTests' DebugLaunchFlagScanTests checks that each flag's literal appears only
/// inside `#if DEBUG`, and parsing prints the 24-byte sentinel `[StrideDebugLaunchFlags]`, which
/// W8's `verify_archive.sh` looks for in a Release binary. The flags themselves cannot be that
/// probe: Swift keeps literals of up to 15 bytes inside the instructions, where no text search
/// finds them (mac_variant/build.sh), and `-demoPro`, `-inlineCard` and `-paywallFixture` are all
/// that short.
struct StrideDebugLaunchFlags: Equatable {
    enum PaywallScrollTarget: String {
        case cta, terms, plans
    }

    enum InlineCard: String {
        /// `none`: no inline card, whatever the day (the sweeps' default).
        case off = "none"
        /// `week`: the "Your week" card, whatever the day.
        case week
        /// `missed`: the missed-yesterday card, with yesterday's real count (1.5.0 D5).
        case missed
        /// `reminder`: the reminder offer, whatever the permission says (1.5.0 D5).
        case reminder
    }

    var demoPro = false
    /// The raw state name; W2 turns it into a fixture.
    var paywallFixture: String?
    var paywallScrollTo: PaywallScrollTarget?
    var inlineCard: InlineCard?
    /// `-firstRun habits|reminder`: that screen of the first run, whatever the store holds.
    var firstRun: FirstRun.Screen?

    /// The line this parser prints, and what a Release binary must not contain (24 bytes).
    static let sentinel = "[StrideDebugLaunchFlags]"

    /// This process's switches, parsed once (StrideApp.init forces it, so the sentinel line is
    /// printed at launch).
    static let current: StrideDebugLaunchFlags = {
        let flags = parse(CommandLine.arguments)
        print("\(sentinel) demoPro=\(flags.demoPro) paywallFixture=\(flags.paywallFixture ?? "-") paywallScrollTo=\(flags.paywallScrollTo?.rawValue ?? "-") inlineCard=\(flags.inlineCard?.rawValue ?? "-")")
        return flags
    }()

    /// The switches in `arguments`. A value that is missing or unknown leaves its switch off.
    static func parse(_ arguments: [String]) -> StrideDebugLaunchFlags {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        var flags = StrideDebugLaunchFlags()
        flags.demoPro = arguments.contains("-demoPro")
        flags.paywallFixture = value(after: "-paywallFixture")
        flags.paywallScrollTo = value(after: "-paywallScrollTo").flatMap(PaywallScrollTarget.init(rawValue:))
        flags.inlineCard = value(after: "-inlineCard").flatMap(InlineCard.init(rawValue:))
        flags.firstRun = value(after: "-firstRun").flatMap(FirstRun.Screen.init(rawValue:))
        return flags
    }
}
#endif

extension Notification.Name {
    static let habitDataChanged = Notification.Name("habitDataChanged")
}

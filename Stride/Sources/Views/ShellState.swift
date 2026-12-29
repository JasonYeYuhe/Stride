import SwiftUI
import Observation

/// One window's shell (RELEASE-1.4.0.md D2): which place is showing, Today's day, the Stats habit,
/// and the one thing the window was asked to present.
///
/// `@State` in ContentView, so each scene has its own and two iPad windows do not mirror each
/// other — never a singleton. It sits ABOVE the size-class branch: a compact↔regular crossing
/// (a Pro Max rotated, iPad Split View or Stage Manager resizing) builds the other layout from
/// scratch, and in 1.3.x that crossing — like every sidebar switch at regular width and on the
/// Mac, where the detail was a `switch` that rebuilt the view — reset Today to today and Stats to
/// its first habit. A sheet a tab presented is still dismissed by the crossing, as in 1.3.x; one
/// the shell presents (`request`) is not.
@MainActor
@Observable
final class ShellState {
    /// Never optional: a shell with no place selected draws a blank detail with no title and no
    /// toolbar (design review, "d2-mac-sidebar-deselect"). The sidebars and the compact TabView
    /// bind to it directly; the iOS List's optional selection drops a nil (`SidebarView`).
    var selection: ShellTab {
        didSet {
            // Nothing in 1.4.0 assigns a place the platform has no row for, but the Mac's
            // keep-alive stack has no Settings slot (Settings is its own window there): landing on
            // one would leave no tab active, so it is Today instead, as `-tab 2` is.
            if !ShellTab.sidebarRows(on: platform).contains(selection) { selection = .today }
            visited.insert(selection)
        }
    }

    /// The places created so far. At regular width and on the Mac a tab is created on its first
    /// visit and then kept, hidden while another one shows (ContentView's keep-alive stack), so
    /// Stats' queries and Settings' refreshes cost nothing until someone opens them. Only grows.
    private(set) var visited: Set<ShellTab>

    /// Whether `tab`'s view exists: visited, or selected this moment.
    func isCreated(_ tab: ShellTab) -> Bool {
        tab == selection || visited.contains(tab)
    }

    /// The day Today shows and checks in to. Was TodayView's `@State selectedDate`.
    var todayDate: Date
    /// The day it was "today" when `todayDate` was last re-anchored (`TodaySelection`). Was
    /// TodayView's `@State selectionAnchor`.
    var todayAnchor: Date

    /// What Statistics shows (RELEASE-1.5.1.md D1): All, a group, or a habit; nil until a chip is
    /// picked, and Stats then shows the first habit, as before 1.5.1 — so a launch with no pick
    /// (the sweep's `-statsScrollTo` anchors, the free baselines) lands on a habit's detail as it
    /// did. Ids, not models: holding the @Model object kept it alive outside the @Query result
    /// set, and nothing cleared it when that habit was deleted — in Settings, or with no user
    /// action at all by a sync tombstone from another device. The next render then read
    /// properties of an invalidated model. StatsView resolves the scope against its live queries
    /// (`StatsScope.resolve`), which can't do that.
    var statsScope: StatsScope?

    /// The habit Stats shows, through `statsScope` (D1's shim): the id of a `.habit` scope, nil
    /// for none or for All or a group. Setting an id picks that habit, nil goes back to the
    /// default (the first habit). `-statsHabit`, the hosted tests and every caller from before
    /// 1.5.1 read and write the habit this way.
    var statsHabitID: UUID? {
        get {
            if case .habit(let id)? = statsScope { return id }
            return nil
        }
        set { statsScope = newValue.map(StatsScope.habit) }
    }

    /// The habit Today is asked to bring into view (RELEASE-1.5.0.md D6): set by the Weekly
    /// Review's "At risk this week" tap (`focusOnToday`), consumed by Today. An id, never the
    /// model object, for the reason `statsScope` gives.
    ///
    /// Today reads it with `.task(id: shell.todayFocusHabitID)` — Today may be created after it
    /// is set (a first visit), and a kept-alive Today sees it change — then:
    /// - expands the habit's group if it is collapsed (Today owns that UI preference; writing it
    ///   is allowed, it is not the store);
    /// - scrolls the row into view and moves VoiceOver focus to it;
    /// - calls `consumeTodayFocus()`, which clears it, so the next visit does not scroll again.
    /// A habit Today does not show (deleted or archived meanwhile) is consumed all the same.
    /// Nothing here writes to the store.
    var todayFocusHabitID: UUID?

    /// The first run was left for "Sign in": Today opens its login sheet and clears this.
    var asksForSignIn = false

    /// What this window was asked to present (the Mac's menu commands, W6). An item, cleared when
    /// its presentation is dismissed — never a Bool that can stick at true and swallow the next
    /// ask (D2). ContentView presents it above the size-class branch.
    var request: ShellRequest?

    /// Asks for the review or the paywall on behalf of `issuer` (RELEASE-1.4.2.md D8): which one
    /// is decided here, from `isPro` as it is at the press, and latched in the request
    /// (`MenuCommandRules.destination`). ContentView presents what was latched and never decides
    /// again, so a purchase in the paywall ends on its own "Stride Pro is unlocked" rather than the
    /// sheet turning into the review under it.
    ///
    /// - Returns: whether a request was set: not for Pro on the locked card (nothing to sell), nor
    ///   while the window presents something (`issue(_:)`).
    @discardableResult
    func issue(_ issuer: MenuCommandRules.ProIssuer, isPro: Bool) -> Bool {
        guard let destination = MenuCommandRules.destination(for: issuer, isPro: isPro) else { return false }
        return issue(ShellRequest(destination))
    }

    /// Sets `new` as the window's request — replacing one still set but not on screen — unless
    /// one of the shell's sheets is on screen or the window presents anything else (a view's own
    /// sheet, the account screen, an alert): then the press is refused and nothing is left behind
    /// to pop up later (`MenuCommandRules.takesIssuedRequest`).
    @discardableResult
    func issue(_ new: ShellRequest) -> Bool {
        guard MenuCommandRules.takesIssuedRequest(shellSheetOnScreen: sheetOnScreen != nil,
                                                  windowPresenting: presentation.isPresenting)
        else { return false }
        request = new
        return true
    }

    /// The shell's paywall's Continue, once Pro is unlocked (D8), and its close when the user
    /// turns out to be entitled already (a cold start's late entitlement): the request it carries
    /// replaces it — the review that was asked for — or, with none, the paywall just closes. The
    /// paywall dismisses itself first, and that dismissal clears the request (`sheetDismissed`),
    /// so this sets the resume after it, never under it.
    func continueAfterUnlock(resume: ShellRequest?) {
        request = resume
    }

    // MARK: - The review's at-risk tap (RELEASE-1.5.0.md D6)

    /// The Weekly Review's "At risk this week" tap: the review goes (its request is cleared, so
    /// the shell's sheet binding reads nil and dismisses it), Today is selected and re-anchored
    /// to today — a day picked in Today's week strip is let go, since the at-risk words show only
    /// on today (D7) — and `todayFocusHabitID` names the habit for Today to bring into view.
    ///
    /// Expanding the habit's group when it is collapsed is Today's (it owns that preference); see
    /// `todayFocusHabitID`. Nothing here writes to the store.
    ///
    /// - Parameter now: the review's clock (its DEBUG `now` in hosted tests), so Today lands on
    ///   the day the review judged "this week" from.
    func focusOnToday(habitID: UUID, now: Date = Date(), calendar: Calendar = .current) {
        request = nil
        selection = .today
        // Today, today: as `reanchor` after a day change, and also when a day picked in the
        // strip is still showing. Within the same day with today showing, nothing is written.
        if !calendar.isDate(todayDate, inSameDayAs: now) || !calendar.isDate(todayAnchor, inSameDayAs: now) {
            todayDate = now
            todayAnchor = now
        }
        todayFocusHabitID = habitID
    }

    /// Today has brought `todayFocusHabitID` into view (or found it gone): returns it and clears
    /// it, so it is acted on once. Nil when nothing was asked for. Today may call it first and
    /// then act on the id it returns, or act and then call it; either way a later tap on another
    /// at-risk habit sets a new id, which starts Today's `.task(id:)` again.
    @discardableResult
    func consumeTodayFocus() -> UUID? {
        guard let id = todayFocusHabitID else { return nil }
        todayFocusHabitID = nil
        return id
    }

    // MARK: - What is on screen (ContentView reports it)

    /// The window this shell is in, for `issue`: whether it presents anything at all.
    /// ContentView hands it the window (`WindowPresentation.Reader`).
    let presentation = WindowPresentation()

    /// The shell request whose sheet is on screen now: set when its content appears, cleared when
    /// it goes. Never a request merely set — one SwiftUI could not present must not block the
    /// next press.
    @ObservationIgnored private(set) var sheetOnScreen: ShellRequest?
    /// The last shell request whose sheet appeared, kept after it goes, for `sheetDismissed`.
    @ObservationIgnored private var lastShownSheet: ShellRequest?

    /// ContentView: `request`'s sheet appeared.
    func sheetAppeared(_ shown: ShellRequest) {
        sheetOnScreen = shown
        lastShownSheet = shown
    }

    /// ContentView: `request`'s sheet went (dismissed or replaced). Only its own: a replacement's
    /// sheet can appear before the old one's disappearance is reported.
    func sheetDisappeared(_ gone: ShellRequest) {
        if sheetOnScreen == gone { sheetOnScreen = nil }
    }

    /// ContentView's sheet binding was set to nil: a shell sheet was dismissed. It clears the
    /// request that sheet showed, never one already set in its place: Continue dismisses the
    /// paywall and then sets the review it resumes, and should the dismissal's nil ever arrive
    /// after that it would clear the review before it showed. A request whose sheet never
    /// appeared yet is the dismissed one (nothing else was shown).
    func sheetDismissed() {
        guard let current = request, current.isSheet else { return }
        if lastShownSheet == nil || lastShownSheet == current { request = nil }
    }

    #if DEBUG
    /// The shell paywall drawn from this fixture rather than the store (ShellTests): its
    /// "Stride Pro is unlocked" and Continue with no StoreKit purchase. Nil draws the store, or
    /// `-paywallFixture`, as everywhere else.
    @ObservationIgnored var paywallFixture: PaywallFixture?
    #endif

    /// `-tab 2` on the Mac: Settings is a window there, not a place in this one, so the launch
    /// selects Today and ContentView opens the Settings window (`ShellTab.launchSelection`).
    let opensSettingsAtLaunch: Bool

    private let platform: ShellPlatform

    #if DEBUG
    /// How many times SwiftUI created each tab's root view for this shell (`ShellTabLifetime`). A
    /// hosted test reads it: keep-alive means one creation per tab however often the selection
    /// moves. Not observed — it is written while SwiftUI builds the view.
    @ObservationIgnored var tabCreations: [ShellTab: Int] = [:]
    #endif

    /// - Parameters:
    ///   - launchArguments: read for `-tab N` (scripts/a11y_sweep.sh and the E2E kit pass it).
    ///   - platform: whose rows apply — the Mac has no Settings place.
    ///   - now: Today's first day, and its anchor.
    init(launchArguments: [String] = CommandLine.arguments, platform: ShellPlatform = .current,
         now: Date = Date()) {
        let launch = ShellTab.launchSelection(launchArguments, on: platform)
        self.platform = platform
        self.selection = launch.selection
        self.visited = [launch.selection]
        self.opensSettingsAtLaunch = launch.opensSettingsWindow
        self.todayDate = now
        self.todayAnchor = now
    }

    /// Moves Today to the new day once the calendar day has changed under it, by the
    /// `TodaySelection` rule: today stays today, a day picked in the week strip stays picked
    /// while the strip still shows it.
    ///
    /// ContentView calls it above the size-class branch — the scene becoming active, the
    /// calendar day changing, Today becoming the selected place — and never only while Today is
    /// showing. The 1.3.x `switch` shell re-anchored implicitly by recreating TodayView on every
    /// visit; a kept-alive Today is not recreated, and a Today that was never created, or that a
    /// size-class crossing tore down, has no hooks of its own to run. Without this it would open
    /// on yesterday at the next visit and credit check-ins to it — the bug TodaySelection exists
    /// for.
    ///
    /// Within the same day it writes nothing, so the scene's every activation does not redraw
    /// every view that reads the date (Observation reports every assignment, equal or not).
    func reanchor(now: Date, calendar: Calendar = .current) {
        guard !calendar.isDate(now, inSameDayAs: todayAnchor) else { return }
        todayDate = TodaySelection.reanchored(selected: todayDate, shownOn: todayAnchor, now: now, calendar: calendar)
        todayAnchor = now
    }

    /// Today's title: "Today", "Yesterday" or the date. Judged against the anchor, not the clock:
    /// the anchor is what re-anchoring moves, so the title is redrawn exactly when the day it
    /// names changes (the clock moving past midnight redraws nothing by itself), and it can never
    /// say "Yesterday" over a date the screen still treats as today.
    ///
    /// The ContentView title of every layout; 1.3.x's TodayView set it from its own state. In the
    /// picked language (`appLocalized`, `appLocale`): a Japanese-picked app on an English device
    /// drew an English title over a Japanese screen.
    var todayTitle: String {
        let calendar = Calendar.current
        if calendar.isDate(todayDate, inSameDayAs: todayAnchor) {
            return appLocalized("Today")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayAnchor),
           calendar.isDate(todayDate, inSameDayAs: yesterday) {
            return appLocalized("Yesterday")
        }
        let formatter = DateFormatter()
        formatter.locale = appLocale
        formatter.dateStyle = .medium
        return formatter.string(from: todayDate)
    }
}

/// What Statistics shows (RELEASE-1.5.1.md D1): every active habit's Overview, one group's, or
/// one habit's detail, exactly as before 1.5.1. Held by the shell (`ShellState.statsScope`), so a
/// size-class crossing or a kept-alive Stats keeps it.
enum StatsScope: Hashable {
    case all
    case group(UUID)
    case habit(UUID)

    /// The groups Statistics offers a chip for, in order: each group with at least one live
    /// (non-archived) member — `memberGroupIDs`, the `groupId`s of the habits Stats lists — by
    /// `sortOrder`, then `id` (D3's tie-break, so two groups created offline with the same
    /// `sortOrder` are in the same order on every device). A group with no live member has no
    /// Overview to show, and no chip.
    static func chipGroupIDs(groups: [(id: UUID, sortOrder: Double)], memberGroupIDs: Set<UUID>) -> [UUID] {
        groups.filter { memberGroupIDs.contains($0.id) }
            .sorted { a, b in
                a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.id.uuidString < b.id.uuidString
            }
            .map(\.id)
    }

    /// What Statistics draws for `scope`, given the habits it lists (in order) and the groups it
    /// has chips for (`chipGroupIDs`):
    /// - no pick yet (nil), or a habit that is gone (deleted or archived): the first habit, as
    ///   before 1.5.1;
    /// - All: All;
    /// - a group with no chip — its last member left, was archived or deleted, or the group was
    ///   deleted — falls back to All (D1);
    /// - nil only when there is no habit at all (Stats then shows its empty state).
    static func resolve(_ scope: StatsScope?, habitIDs: [UUID], groupChipIDs: [UUID]) -> StatsScope? {
        guard let first = habitIDs.first else { return nil }
        switch scope {
        case nil:
            return .habit(first)
        case .all:
            return .all
        case .group(let id):
            return groupChipIDs.contains(id) ? .group(id) : .all
        case .habit(let id):
            return .habit(habitIDs.contains(id) ? id : first)
        }
    }
}

/// What a window can be asked to present (RELEASE-1.4.0.md D2, D3). Identifiable so the shell
/// presents it with `.sheet(item:)`, which clears it on dismiss.
enum ShellRequest: Hashable, Identifiable {
    /// File → New Habit ⌘N.
    case newHabit
    /// The Weekly Review, always: issued only for Pro (RELEASE-1.4.2.md D8), by Statistics'
    /// toolbar button, View → Weekly Review ⇧⌘R, Today's card, or the paywall's Continue — whether
    /// or not Stats was ever opened. `week`: the Monday of the week to open on, or nil for the
    /// review's own choice (`WeeklyReviewMath.openingWeek`); ContentView passes it to the review.
    case weeklyReview(week: Date?)
    /// The paywall, latched when the request is issued (D8, `ShellState.issue`): `trigger` says
    /// why it opened (D4), and `resume` is the request its Continue sets once Pro is unlocked
    /// (the review that was asked for), or nil to just close.
    indirect case paywall(trigger: PaywallTrigger, resume: ShellRequest?)
    /// File → Export Backup… / Export as CSV…: written first, then a save panel (D3, D6).
    case export(Export)
    /// A habit's History, opened on `day` (RELEASE-1.4.1.md D6): the detail card's Edit history
    /// button, a heatmap cell (D5), the grid's VoiceOver action, and a noted widget row (D7). A
    /// shell sheet, so it survives a size-class crossing and never pushes into the shared
    /// stack. The habit's id, never the model object (as `statsScope`): HabitHistoryView
    /// re-resolves it at commit and dismisses when the habit is gone.
    case history(habitID: UUID, day: Date)

    enum Export: Hashable {
        case json
        case csv

        /// Settings' rows write the same files: the backup naming the store's owner, the CSV.
        var file: ExportFile {
            switch self {
            case .json: return .ownerBackup
            case .csv: return .csv
            }
        }
    }

    var id: Self { self }

    /// The request for what an issuer decided (`MenuCommandRules.destination`, D8).
    init(_ destination: MenuCommandRules.ProDestination) {
        switch destination {
        case .review(let week):
            self = .weeklyReview(week: week)
        case .paywall(let trigger, let resume):
            self = .paywall(trigger: trigger, resume: resume.map(ShellRequest.init))
        }
    }

    /// Whether the shell presents it as a sheet. An export is not one: its file is written
    /// before anything is presented, and then it is a save panel (`fileMover`), which the Mac's
    /// menu Export brings with it (W6).
    var isSheet: Bool {
        switch self {
        case .newHabit, .weeklyReview, .paywall, .history: return true
        case .export: return false
        }
    }
}

/// The 680 pt reading width of Today and Stats at regular width and on the Mac (D2).
enum ShellLayout {
    static let readableWidth: CGFloat = 680
}

extension EnvironmentValues {
    /// False for a tab the shell keeps alive but hides (D2). Its toolbar items are gated on it
    /// inside the builder, and "when shown" work (Settings' refreshes) keys a `.task(id:)` on
    /// it. True everywhere outside the shell — the Mac's Settings window, a sheet, a test hosting
    /// a view on its own — where the view is only ever on screen when it is shown.
    var shellTabIsActive: Bool {
        get { self[ShellTabIsActiveKey.self] }
        set { self[ShellTabIsActiveKey.self] = newValue }
    }

    /// The shell's regular-width layout: the iPad (and a Pro Max in landscape) at regular width,
    /// and the Mac, which always counts as regular (D2). ContentView sets it from the size class
    /// it branches on, so the tabs follow the shell's own decision rather than reading a size
    /// class of their own in a split view column. False outside the shell.
    var shellUsesRegularLayout: Bool {
        get { self[ShellRegularLayoutKey.self] }
        set { self[ShellRegularLayoutKey.self] = newValue }
    }
}

private struct ShellTabIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

private struct ShellRegularLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension View {
    /// Today's and Stats' content at regular width and on the Mac: at most 680 pt, centred. The
    /// cap goes INSIDE the ScrollView (the AccountSwitchView pattern), so the whole detail width
    /// still scrolls and the indicator stays at the window's edge; capping the ScrollView itself
    /// leaves dead, non-scrolling margins on a 13-inch iPad. A no-op at compact width, where
    /// phones keep their layout exactly.
    func shellReadableWidth(_ regular: Bool) -> some View {
        frame(maxWidth: regular ? ShellLayout.readableWidth : nil)
            .frame(maxWidth: regular ? .infinity : nil)
    }

    /// A sheet's root on iPad (iOS 18 and later): the page size, nearly the screen's height,
    /// instead of the form sheet's, about 580 × 650 pt even on a 13-inch iPad — which cut History's
    /// day editor and the account screen's last button in half at the default size (gate 8). An
    /// iPhone's sheet is the page size already; iOS 17 and the Mac keep their sheets as they were.
    @ViewBuilder
    func pageSizedSheet() -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG
/// Counts each creation of a tab's root view into its shell's `tabCreations`, for the hosted
/// shell tests. Held as a `@StateObject`, whose initializer SwiftUI runs once per view lifetime
/// — unlike `@State`'s initial value, which is built again on every init of the struct and then
/// thrown away — so the count is creations, not redraws.
final class ShellTabLifetime: ObservableObject {
    init(_ tab: ShellTab, shell: ShellState) {
        MainActor.assumeIsolated { shell.tabCreations[tab, default: 0] += 1 }
    }
}
#endif

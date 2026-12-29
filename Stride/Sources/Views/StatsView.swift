import SwiftUI
import SwiftData

struct StatsView: View {
    @Query(filter: #Predicate<Habit> { !$0.isArchived },
           sort: \Habit.sortOrder)
    private var habits: [Habit]
    /// The groups, for the chips (RELEASE-1.5.1.md D1); ordered again with the `id` tie-break
    /// (`StatsScope.chipGroupIDs`).
    @Query(sort: \HabitGroup.sortOrder)
    private var groups: [HabitGroup]

    /// What is shown is the window's shell's (`ShellState.statsScope`: All, a group or a habit,
    /// ids resolved against the live queries above — see there why never a model): at regular
    /// width and on the Mac this view is created on the first visit and kept, and a size-class
    /// crossing rebuilds it, so it cannot own the pick (RELEASE-1.4.0.md D2).
    let shell: ShellState
    /// False while the shell keeps this tab hidden; its toolbar item is withdrawn then.
    @Environment(\.shellTabIsActive) private var isActive
    @Environment(\.shellUsesRegularLayout) private var regularLayout

    // No sheets of its own (RELEASE-1.4.2.md D8): the Weekly Review button and the locked cards
    // issue the shell's request (`ShellState.issue`), decided from `isPro` at the tap, and the
    // shell presents it. A paywall presented from here was torn down with the locked card the
    // moment a purchase in it turned Statistics Pro.
    private var store = StoreService.shared
    /// Every number on this screen comes from here (RELEASE-1.4.1.md D3), read once per render
    /// (`readStats`) and handed down — never kept across renders.
    @Environment(\.statsCache) private var cache
    /// The chip with keyboard focus, so the row can scroll to it (RELEASE-1.5.2.md S3.2).
    @FocusState private var focusedChip: StatsScope?
    private static let focusRingRoom: CGFloat = 4
    #if DEBUG
    /// Counts this view's creations for the hosted shell tests (`ShellTabLifetime`).
    @StateObject private var lifetime: ShellTabLifetime
    /// A hosted test's entitlement (StatsOverviewRenderTests); nil reads the store, as in a
    /// release build.
    private let injectedIsPro: Bool?
    #endif

    init(shell: ShellState) {
        self.shell = shell
        #if DEBUG
        _lifetime = StateObject(wrappedValue: ShellTabLifetime(.stats, shell: shell))
        injectedIsPro = nil
        #endif
    }

    #if DEBUG
    /// Statistics as a free (`isPro: false`) or Pro user sees it (hosted tests only).
    init(shell: ShellState, isPro: Bool?) {
        self.shell = shell
        _lifetime = StateObject(wrappedValue: ShellTabLifetime(.stats, shell: shell))
        injectedIsPro = isPro
    }

    /// How many times Statistics drew its content and how many times it read the cache, for the
    /// hosted test of D1's "one read per render" (StatsOverviewRenderTests). StatsCache keeps no
    /// count of its reads, only of its rebuilds; these count at the one place this view reads it.
    @MainActor static var contentRenders = 0
    @MainActor static var cacheReads = 0
    #endif

    private var isPro: Bool {
        #if DEBUG
        injectedIsPro ?? store.isPro
        #else
        store.isPro
        #endif
    }

    /// The groups with a chip: each with a live member, by `sortOrder`, then `id` (D1, D3).
    private var chipGroups: [HabitGroup] {
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = StatsScope.chipGroupIDs(groups: groups.map { (id: $0.id, sortOrder: $0.sortOrder) },
                                          memberGroupIDs: Set(habits.compactMap(\.groupId)))
        return ids.compactMap { byID[$0] }
    }

    /// The render's one read of the cache (D1): every listed habit's stats as of `today`, a
    /// day-key (`DailyProgress.today(now:calendar:)`, as Today keys it, never the raw instant).
    /// OverallStatsCard and the Overview take the array, a habit's cards their element.
    private func readStats(today: Date) -> [HabitStats] {
        #if DEBUG
        Self.cacheReads += 1
        #endif
        return cache.stats(for: habits, today: today, calendar: .current)
    }

    #if DEBUG
    private func countContentRender() -> Bool {
        Self.contentRenders += 1
        return true
    }
    #endif

    private func pick(_ scope: StatsScope) {
        withAnimation { shell.statsScope = scope }
    }

    var body: some View {
        #if DEBUG
        let _ = lifetime
        ScrollViewReader { proxy in
            statsContent
                .task { await scrollToLaunchAnchor(proxy) }
        }
        #else
        statsContent
        #endif
    }

    #if DEBUG
    @State private var didScrollToLaunchAnchor = false

    /// `-statsScrollTo detail|insights|trend|strength|beststreaks|weekday|heatmap|overview` scrolls
    /// to that card once, on launch, so scripts/a11y_sweep.sh can capture what sits below the fold.
    /// `simctl` has no touch input, and at accessibility-XXXL the charts this release made scale
    /// (acceptance (4)) start two screens down — the first sweep's PNGs proved the top of the
    /// screen only. DEBUG-only for the same reason as ContentView's `-paywall`, and it draws
    /// nothing: the anchors are `.id`s that a release build never compiles.
    ///
    /// Insights, the trend, strength and the best streaks (1.4.1, D10) are Pro-only. Without Pro
    /// each of those anchors lands on the locked card that replaces them, so a sweep on a
    /// simulator with no purchase shows that card four times. `overview` (RELEASE-1.5.1.md D1) is
    /// All's or a group's Overview (`-openStats all|group:<name>`), or the locked card in its place.
    ///
    /// "On launch" means when this view is created. With `-tab 1` that is the launch on every
    /// layout; since 1.4.0 the regular-width shell creates Stats on its first visit, and this
    /// `.task` runs then.
    private func scrollToLaunchAnchor(_ proxy: ScrollViewProxy) async {
        let arguments = CommandLine.arguments
        guard !didScrollToLaunchAnchor,
              let idx = arguments.firstIndex(of: "-statsScrollTo"), idx + 1 < arguments.count
        else { return }
        didScrollToLaunchAnchor = true
        var anchor = arguments[idx + 1]
        if !isPro, ["insights", "trend", "strength", "beststreaks"].contains(anchor) { anchor = "analytics" }
        // After the first layout pass (and the @Query's first fetch): a scrollTo issued before
        // the target has a frame does nothing, silently.
        try? await Task.sleep(for: .milliseconds(500))
        proxy.scrollTo(anchor, anchor: .top)
    }
    #endif

    private var statsContent: some View {
        ScrollView {
            Group {
                if habits.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.bar")
                            .scaledSystemFont(size: 50, relativeTo: .largeTitle)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                            // Decoration: past .accessibility2 it would only push the text that
                            // explains the empty screen below the fold.
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        Text("No habits yet")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text("Add a habit to start seeing statistics.")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 100)
                } else {
                    #if DEBUG
                    let _ = countContentRender()
                    #endif
                    // The render's one read (D1): today as a day-key, as Today keys it.
                    let todayKey = DailyProgress.today(now: Date(), calendar: .current)
                    let all = readStats(today: todayKey)
                    let chipGroups = self.chipGroups
                    let scope = StatsScope.resolve(shell.statsScope, habitIDs: habits.map(\.id),
                                                   groupChipIDs: chipGroups.map(\.id))
                    VStack(spacing: 20) {
                        // Free, every habit, whatever the scope (D1).
                        OverallStatsCard(stats: all, today: todayKey)
                            .padding(.horizontal)

                        chipRow(groups: chipGroups, scope: scope)

                        switch scope {
                        case .habit(let id)?:
                            if let index = habits.firstIndex(where: { $0.id == id }) {
                                habitDetail(habits[index], stats: all[index])
                            }
                        case .all?:
                            overview(of: Array(habits.indices), group: nil, stats: all, today: todayKey)
                        case .group(let id)?:
                            overview(of: habits.indices.filter { habits[$0].groupId == id },
                                     group: chipGroups.first { $0.id == id }, stats: all, today: todayKey)
                        case nil:
                            EmptyView()
                        }
                    }
                    .padding(.vertical)
                }
            }
            .shellReadableWidth(regularLayout)
        }
        .background(Color.appBackground)
        // No title of its own: the shell sets it (ContentView.title).
        .toolbar {
            // With no habits the review has nothing to show, and for a free user the button
            // opened the paywall to sell a feature that would then be empty. And only while this
            // tab shows: every kept tab's toolbar lands in the shell's one navigation bar (D2).
            if isActive && !habits.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    weeklyReviewButton
                }
            }
        }
    }

    // MARK: - The chips (RELEASE-1.5.1.md D1)

    /// All, then each group with a live member (its colour dot), then each habit; scrolling
    /// horizontally as before 1.5.1 (no ⌘1…⌘9).
    private func chipRow(groups: [HabitGroup], scope: StatsScope?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    StatsScopeChip(title: appLocalized("All"), dot: nil, tint: Color(hex: OverviewCard.allTintHex) ?? .green,
                                   isSelected: scope == .all) { pick(.all) }
                        .accessibilityIdentifier(StatsScopeChip.allIdentifier)
                        .focused($focusedChip, equals: .all)
                        .id(StatsScope.all)
                    ForEach(groups) { group in
                        StatsScopeChip(title: group.name, dot: group.color, tint: group.color,
                                       isSelected: scope == .group(group.id)) { pick(.group(group.id)) }
                            .accessibilityIdentifier(StatsScopeChip.groupIdentifier(group.id))
                            .focused($focusedChip, equals: .group(group.id))
                            .id(StatsScope.group(group.id))
                    }
                    ForEach(habits) { habit in
                        HabitChip(
                            habit: habit,
                            isSelected: scope == .habit(habit.id)
                        ) { pick(.habit(habit.id)) }
                            .focused($focusedChip, equals: .habit(habit.id))
                            .id(StatsScope.habit(habit.id))
                    }
                }
                .padding(.horizontal)
                // Room for the focus ring, which the scroll view clips; taken back below.
                .padding(.vertical, Self.focusRingRoom)
            }
            .padding(.vertical, -Self.focusRingRoom)
            // Tab reaches chips past the edge, and the scroll view does not follow by itself.
            .onChange(of: focusedChip) { _, chip in
                guard let chip else { return }
                withAnimation { proxy.scrollTo(chip, anchor: .center) }
            }
        }
    }

    // MARK: - A habit (unchanged by 1.5.1)

    /// One habit's cards, exactly as before 1.5.1 (D1), from its element of the render's read.
    /// A commit bumps the cache before it returns, so the render after a check-in — in History, on
    /// Today — already reads the new numbers.
    private func habitDetail(_ habit: Habit, stats: HabitStats) -> some View {
        VStack(spacing: 16) {
            HabitDetailStatsCard(habit: habit, stats: stats, shell: shell)
                .statsLaunchAnchor("detail")
            if isPro {
                InsightsCard(habit: habit, stats: stats)
                    .statsLaunchAnchor("insights")
                TrendCard(habit: habit, stats: stats)
                    .statsLaunchAnchor("trend")
                StrengthCard(habit: habit, stats: stats)
                    .statsLaunchAnchor("strength")
                BestStreaksCard(habit: habit, stats: stats)
                    .statsLaunchAnchor("beststreaks")
            } else {
                // D12: a blurred preview of this habit's own strength, and how many insights
                // Pro has about it.
                analyticsLockedCard(habitPreview: stats, weeks: nil)
                    .statsLaunchAnchor("analytics")
            }
            WeeklyBarChart(habit: habit, stats: stats)
                .statsLaunchAnchor("weekday")
            HeatmapView(habit: habit, stats: stats, shell: shell)
                .statsLaunchAnchor("heatmap")
        }
        .padding(.horizontal)
    }

    // MARK: - All, a group: the Overview (D1)

    /// The Overview of `indices` (positions in `habits` and in the render's `stats`): All's
    /// (Advanced Analytics) or a group's (Habit Groups). A free or lapsed user sees the locked
    /// card of the feature that holds it instead, over a blurred shape of the set's real 8-week
    /// trend and no number (O6); the free OverallStatsCard above stays.
    @ViewBuilder
    private func overview(of indices: [Int], group: HabitGroup?, stats: [HabitStats], today: Date) -> some View {
        let members = OverviewCard.members(of: indices.map { habits[$0] }, stats: indices.map { stats[$0] })
        Group {
            if isPro {
                OverviewCard(outcome: OverviewMath.overview(of: members, today: today),
                             habits: Dictionary(indices.map { (habits[$0].id, habits[$0]) },
                                                uniquingKeysWith: { first, _ in first }),
                             tintHex: group?.colorHex ?? OverviewCard.allTintHex) { pick(.habit($0)) }
            } else {
                // Levels of the trend's shape only (`StrengthShapePreview`): a week no member
                // counted is drawn as nothing yet.
                let weeks = OverviewMath.trend(of: members, today: today).map { $0.rate ?? 0 }
                if group == nil {
                    analyticsLockedCard(habitPreview: nil, weeks: weeks)
                } else {
                    // Habit Groups' card, in the paywall row's words (D11; D7 changed both in
                    // one commit). A paywall opened for `.groups`, resuming nothing: the
                    // Overview is here, under the sheet, once Pro is unlocked.
                    ProLockedCard(
                        title: "Habit Groups",
                        message: "Create groups and see an Overview of each in Statistics",
                        previewWeeks: weeks
                    ) {
                        guard !isPro else { return }
                        shell.issue(.paywall(trigger: .groups, resume: nil))
                    }
                }
            }
        }
        .statsLaunchAnchor("overview")
        .padding(.horizontal)
    }

    /// Advanced Analytics' locked card: a habit's (its strength's shape and its insight count,
    /// D12) or All's Overview (the trend's shape). One call for both, so the claim is written
    /// once: exactly what Advanced Analytics holds (D11). Weekly Review is Pro too, but it is not
    /// behind this card: its toolbar button sells it. The paywall's row says the same
    /// (LocalizationSourceScanTests.testProClaimsNameExactlyD11sSet).
    private func analyticsLockedCard(habitPreview: HabitStats?, weeks: [Double]?) -> some View {
        ProLockedCard(
            title: "Advanced Analytics",
            message: "Insights, the 8-week trend, the strength chart, your top 5 streaks and an Overview of all your habits",
            preview: habitPreview,
            previewWeeks: weeks
        ) { shell.issue(.lockedAnalyticsCard, isPro: isPro) }
    }

    /// D12's Weekly Review button: the review for Pro, the paywall resuming it for anyone else,
    /// decided at the tap and latched in the shell's request (D8). A crown beside the icon for a
    /// free user, as the locked card and Today's card mark what Pro opens. Its name is the same
    /// for both: the crown is decoration, and the paywall says what it sells.
    private var weeklyReviewButton: some View {
        Button {
            shell.issue(.weeklyReviewButton, isPro: isPro)
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "calendar.badge.clock")
                if !isPro {
                    Image(systemName: "crown.fill")
                        .imageScale(.small)
                        .foregroundStyle(.yellow)
                }
            }
        }
        .accessibilityLabel("Weekly Review")
        // The Mac's pointer tooltip; the menu's View → Weekly Review ⇧⌘R is its shortcut there.
        .help("Weekly Review")
        #if os(iOS)
        // An iPad keyboard's ⇧⌘R (D12). Not on the Mac, whose menu owns it (a second binding
        // would be a duplicate), nor on an iPhone. The shell refuses a press that arrives while the
        // window presents anything — Share below, a shell sheet, an alert (`ShellState.issue`).
        .keyboardShortcut(UIDevice.current.userInterfaceIdiom == .pad
                          ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
        #endif
    }
}

private extension View {
    /// A scroll target for `-statsScrollTo` (see StatsView.scrollToLaunchAnchor). Release builds
    /// return the view untouched, so the anchor cannot change identity or layout there.
    @ViewBuilder
    func statsLaunchAnchor(_ name: String) -> some View {
        #if DEBUG
        id(name)
        #else
        self
        #endif
    }
}

// MARK: - The cache

extension EnvironmentValues {
    /// The `StatsCache` Statistics reads (RELEASE-1.4.1.md D3): the app's one cache, which
    /// `HabitEntryCommit` bumps. A hosted test puts its own here (StatsRenderTests), over a store
    /// of its own, so it never fills or empties the host app's.
    var statsCache: StatsCache {
        get { self[StatsCacheKey.self] }
        set { self[StatsCacheKey.self] = newValue }
    }
}

private struct StatsCacheKey: EnvironmentKey {
    // SwiftUI reads the environment on the main actor, where the cache lives.
    static var defaultValue: StatsCache { MainActor.assumeIsolated { StatsCache.shared } }
}

// MARK: - Overall Stats
struct OverallStatsCard: View {
    /// Every listed habit's stats, from Statistics' one read of the cache in this render
    /// (RELEASE-1.5.1.md D1; one read since 1.4.1's D3: after a clear-all, ONE store fetch refills
    /// them all). Until 1.5.1 the card read the cache itself, a second read beside the detail's.
    let stats: [HabitStats]
    /// The day-key those stats are as of (`DailyProgress.today(now:calendar:)`).
    let today: Date

    private struct Summary {
        /// Today's done and due by `DailyProgress` (RELEASE-1.5.0.md D1), the numbers Today's card,
        /// the badge and the widget show: a habit resting today, met for its week or not started is
        /// in neither. Until 1.5.0 this was "done of every habit", so a met 3×/week habit made
        /// Statistics say 2/6 beside Today's 2/5.
        let today: DailyProgress
        let bestStreak: (value: Int, inWeeks: Bool)
        /// The mean of the habits' non-nil `countedRate(days: 30)`, the Overview's 30-day rule
        /// (RELEASE-1.5.1.md Q10): until 1.5.1 the mean of `completionRate`, which counts an open
        /// today as missed and a habit with nothing due as 0 %, so on All it differed from the
        /// Overview's "30-Day Rate" just under it. Nil when no habit has a counted day yet.
        let avgCompletion: Double?
    }

    private var summary: Summary {
        let all = stats
        let today = DailyProgress(of: all, on: self.today)
        // The longest streak across habits. This was the maximum CURRENT streak under a "Best
        // Streak" label, so the moment a long streak broke the tile dropped to 0 as if the record
        // were erased. Times-per-week habits count streaks in weeks, so they are only compared
        // with each other.
        let dayUnit = all.filter { $0.schedule != .timesPerWeek }
        let bestStreak = dayUnit.isEmpty
            ? (all.map(\.bestStreak).max() ?? 0, true)
            : (dayUnit.map(\.bestStreak).max() ?? 0, false)
        let rates = all.compactMap { $0.countedRate(days: 30) }
        let avgCompletion = rates.isEmpty ? nil : rates.reduce(0, +) / Double(rates.count)
        return Summary(today: today, bestStreak: bestStreak, avgCompletion: avgCompletion)
    }

    private func todaySpoken(_ today: DailyProgress) -> LocalizedStringKey {
        today.isRestDay ? "Rest day" : "\(today.done) of \(today.due) habits completed"
    }

    var body: some View {
        let summary = self.summary
        let today = summary.today
        let bestStreak = summary.bestStreak
        let avgCompletion = summary.avgCompletion
        // The three values on one baseline (`statValue`): centred, a column whose caption wraps
        // ("Best / Streak" at AX5) sat higher than one whose caption does not, "5/5" about 50 pt
        // below "7" (gate 8). The dividers stay centred on their columns, as before.
        HStack(alignment: .statValue, spacing: 0) {
            // Nothing due today: a dash, spoken "Rest day", as Today's card says it.
            StatItem(value: today.isRestDay ? "–" : "\(today.done)/\(today.due)", label: "Today",
                     icon: "checkmark.circle", a11yValue: todaySpoken(today))
            StatItem(value: "\(bestStreak.value)", label: bestStreak.inWeeks ? "Best Streak (weeks)" : "Best Streak", icon: "flame")
                .overlay(alignment: .leading) { Divider().frame(height: 40) }
            StatItem(value: avgCompletion.map { "\(StatsInsights.percent($0))%" } ?? "–", label: "30d Avg",
                     icon: "chart.line.uptrend.xyaxis", a11yLabel: "30-day average",
                     a11yValue: avgCompletion == nil ? "No rate yet" : nil)
                .overlay(alignment: .leading) { Divider().frame(height: 40) }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.appSecondaryBackground)
        )
    }
}

struct StatItem: View {
    let value: String
    let label: LocalizedStringKey
    let icon: String
    /// Spoken instead of the visible ones where the glyph form doesn't survive being read aloud:
    /// "30d Avg" becomes "thirty d avg", and "3/5" becomes "three fifths".
    var a11yLabel: LocalizedStringKey?
    var a11yValue: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(verbatim: value)
                .font(.title3.bold())
                .alignmentGuide(.statValue) { $0[.firstTextBaseline] }
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(a11yLabel ?? label)
        .accessibilityValue(a11yValue.map { Text($0) } ?? Text(verbatim: value))
    }
}

private extension VerticalAlignment {
    /// OverallStatsCard's row: each column's value baseline.
    enum StatValue: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    static let statValue = VerticalAlignment(StatValue.self)
}

extension View {
    /// A tap area that reaches past a small label by `horizontal` and `vertical` on each side,
    /// with the layout unchanged: the padding is taken back right after the content shape, so the
    /// parent still places and draws the label at its own size. SwiftUI hit-tests the shape where
    /// it lies, past the parent's frame too, and VoiceOver's frame for the control is the same
    /// area (measured in StatsRenderTests).
    func tapTargetOutset(horizontal: CGFloat = 0, vertical: CGFloat = 0) -> some View {
        padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .contentShape(Rectangle())
            .padding(.horizontal, -horizontal)
            .padding(.vertical, -vertical)
    }
}

// MARK: - Habit Chip
/// A Button, not a tap gesture: Tab stops on it and Space picks it (RELEASE-1.5.2.md S3.2).
struct HabitChip: View {
    let habit: Habit
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(habit.emoji)
                Text(habit.name)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? habit.color.opacity(0.2) : Color.appSecondaryBackground)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? habit.color : .clear, lineWidth: 1.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "\(habit.name), selected" : "\(habit.name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - All and group chips (RELEASE-1.5.1.md D1)

/// All's chip and a group's (with its colour dot), in HabitChip's shape beside the habits'.
/// VoiceOver: a button, "<name>, selected" with the selected trait when it is the pick, as
/// HabitChip says it.
struct StatsScopeChip: View {
    /// Already in the picked language (All) or the user's own (a group's name).
    let title: String
    /// A group's colour; nil for All.
    let dot: Color?
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    /// Handles for the hosted tests and the sweep.
    static let allIdentifier = "stats.chip.all"
    static func groupIdentifier(_ id: UUID) -> String { "stats.chip.group.\(id.uuidString)" }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot {
                    Circle()
                        .fill(dot)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? tint.opacity(0.2) : Color.appSecondaryBackground)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? tint : .clear, lineWidth: 1.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "\(title), selected" : "\(title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Habit Detail Stats
struct HabitDetailStatsCard: View {
    let habit: Habit
    /// This render's stats for `habit`, from StatsCache (StatsView reads it once per render).
    let stats: HabitStats
    /// The window's shell: Edit history opens History through it (D6), as a shell sheet that
    /// survives a size-class crossing and never pushes into the shared stack.
    let shell: ShellState
    @State private var showShareSheet = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme

    /// The sim kit's handle on the Edit history button (RELEASE-1.4.1.md D6, E2E H1).
    static let editHistoryIdentifier = "stats.editHistory"
    /// How far each button's tap area reaches past its label (`tapTargetOutset`), so both are
    /// 44 pt tall and Share 44 pt wide at the default size (gate 8: 18 pt of text and a
    /// 19 × 22 pt glyph before). Edit history's is vertical only; Share's is on every side, and
    /// its 13 pt to the leading side still leaves 3 pt of `DetailCardHeaderLayout.rowSpacing`
    /// before Edit history's label. Their accessibility frames are these areas too
    /// (StatsRenderTests takes them back off to measure the drawn header).
    static let editHistoryTapOutset: CGFloat = 13
    static let shareTapOutset = CGSize(width: 13, height: 11)

    /// The unit drawn beside a streak number, which is drawn separately and larger.
    ///
    /// This was `Text(habit.streakUnit == "week" ? "weeks" : "days")`: "weeks" existed in no
    /// catalog, so every language showed English beside a times-per-week habit's streaks, and
    /// "days" had no singular, so English read "1 days". The key now carries the count so the
    /// plural rules pick the form, and the forms are the unit alone. One key per unit, chosen
    /// outside the interpolation — a ternary inside one is never looked up.
    private func streakUnit(_ count: Int) -> Text {
        habit.streakUnit == "week"
            ? Text("weeks (unit after \(count))")
            : Text("days (unit after \(count))")
    }

    /// History, opened on today (D6). The heatmap's tap opens it on the tapped day instead.
    private func openHistory() {
        shell.request = .history(habitID: habit.id, day: Date())
    }

    /// The two buttons' colour: the habit's, as text on this card — a darker shade of it where the
    /// colour itself does not read there (gate 8: Green measured 1.99:1 on the light card, and
    /// Yellow, 1.35:1, all but hid the button D6 makes the way into History).
    private var buttonTint: Color {
        Color.readableText(hex: habit.colorHex, in: colorScheme)
    }

    /// Edit history is a visible, titled button — the one keyboard and Full Keyboard Access path
    /// into History, since the heatmap's cells are not focusable.
    private var editHistoryButton: some View {
        Button(action: openHistory) {
            Label("Edit history", systemImage: "calendar")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(buttonTint)
                // 18 pt of text: a 44 pt tall target, the layout unchanged (gate 8).
                .tapTargetOutset(vertical: Self.editHistoryTapOutset)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(Self.editHistoryIdentifier)
    }

    private var shareButton: some View {
        Button {
            showShareSheet = true
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.body)
                .foregroundStyle(buttonTint)
                // A 19 × 22 pt glyph: 45 × 44 pt to tap.
                .tapTargetOutset(horizontal: Self.shareTapOutset.width, vertical: Self.shareTapOutset.height)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share streak")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The buttons beside the name while it keeps its widest word, under it otherwise —
            // by what fits, at every text size (DetailCardHeaderLayout).
            DetailCardHeaderLayout {
                HStack {
                    Text(habit.emoji)
                        .font(.title2)
                    Text(habit.name)
                        .font(.title3.bold())
                }
                editHistoryButton
                shareButton
                // The narrowest the title above can be without breaking a word: the same emoji
                // and font, the name's unbreakable runs one per line. Measured, never drawn.
                HStack {
                    Text(habit.emoji)
                        .font(.title2)
                    Text(verbatim: DetailCardHeaderLayout.unbreakableRuns(of: habit.name).joined(separator: "\n"))
                        .font(.title3.bold())
                }
                .hidden()
                .accessibilityHidden(true)
            }

            // Four tiles side by side leave each about 70 pt: at accessibility sizes "100%" in
            // .title2 no longer fits one and the captions break mid-word. Stacked there instead.
            // Side by side they share their bottom edge, so the values stay on one line when a
            // caption wraps ("30-Day / Rate" at xLarge, all but "Strength" at xxxLarge); centred,
            // the wrapped tiles' values sat lower than the rest (gate 8).
            let tiles = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .bottom, spacing: 20))
            tiles {
                let current = stats.currentStreak()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current Streak")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text("\(current)")
                            .font(.title2.bold())
                        streakUnit(current)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)

                let best = stats.bestStreak
                VStack(alignment: .leading, spacing: 4) {
                    Text("Best Streak")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text("\(best)")
                            .font(.title2.bold())
                        streakUnit(best)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)

                VStack(alignment: .leading, spacing: 4) {
                    Text("30-Day Rate")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // The Overview's rule (Q10): the row this detail was opened from prints the same.
                    if let rate = stats.countedRate(days: 30) {
                        Text(verbatim: "\(StatsInsights.percent(rate))%")
                            .font(.title2.bold())
                    } else {
                        Text(verbatim: "–")
                            .font(.title2.bold())
                            .accessibilityLabel("No rate yet")
                    }
                }
                .accessibilityElement(children: .combine)

                // Was "Total", `records.count`: it counted partial count days and records a
                // deletion elsewhere had left behind. The check-in count is History's header
                // now (D10, O7); the tile stays the fourth, so the layout does not move.
                let strength = HabitScore.displayValue(stats.strength)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Strength")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(strength, format: .number)
                        .font(.title2.bold())
                }
                .accessibilityElement(children: .combine)
                .help("Strength grows with every check-in and recovers after a miss.")

                if !typeSize.isAccessibilitySize {
                    Spacer()
                }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.appSecondaryBackground)
        )
        .sheet(isPresented: $showShareSheet) {
            ShareStreakView(habit: habit)
        }
    }
}

/// The detail card's header (D6): the emoji and name, then Edit history and Share. They share
/// one row while the name keeps at least its widest word beside the buttons; otherwise the
/// buttons get a row of their own under the name.
///
/// Chosen by what fits, at every text size and width. The buttons used to move only at the
/// accessibility sizes, and below them they kept their full width beside the name whatever was
/// left of it. At xxxLarge on a 375 pt iPhone the Spanish buttons ("Editar historial") left the
/// name about 50 pt, so "Meditación" broke inside the word, a few letters a line (W3-1,
/// W3-A11Y-1; StatsRenderTests measures it). A name that is only long, not wide, still wraps at
/// its spaces beside the buttons, as before.
///
/// The content is four views, in this order, which is also VoiceOver's:
/// 1. the title (emoji and name);
/// 2. Edit history;
/// 3. Share;
/// 4. a hidden probe: the same emoji and font with the name's unbreakable runs one per line, so
///    its width is the narrowest the title can take without breaking a word.
///
/// On one row the buttons keep their full width ("Edit hi…" never), as the `.fixedSize()` they
/// had. On their own row they get the card's width, and "Edit history" wraps only when even that
/// is too narrow (accessibility sizes in a compact iPad window).
struct DetailCardHeaderLayout: Layout {
    /// Between the name and the buttons, and between the two buttons, on one row.
    static let rowSpacing: CGFloat = 16
    /// Between the buttons on a row of their own, as at the accessibility sizes before.
    static let stackedButtonSpacing: CGFloat = 24
    /// Between the name and the buttons' row under it: the card's own spacing.
    static let lineSpacing: CGFloat = 12

    /// The runs of `name` that a line never breaks inside: its words, with the punctuation and
    /// symbols that touch them ("(30", "min)", "30%"). A line may break between two runs.
    /// Japanese and Chinese have no spaces, so their words come from the system's dictionary
    /// segmentation; there a line may break anywhere, so a run is the cautious bound.
    static func unbreakableRuns(of name: String) -> [String] {
        var runs: [String] = []
        name.enumerateSubstrings(in: name.startIndex..<name.endIndex,
                                 options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            var lower = range.lowerBound, upper = range.upperBound
            while lower > name.startIndex, sticks(name[name.index(before: lower)]) {
                lower = name.index(before: lower)
            }
            while upper < name.endIndex, sticks(name[upper]) {
                upper = name.index(after: upper)
            }
            runs.append(String(name[lower..<upper]))
        }
        // No word at all (only emoji or punctuation): the name is one run.
        return runs.isEmpty ? [name] : runs
    }

    private static func sticks(_ character: Character) -> Bool {
        !character.isWhitespace && (character.isPunctuation || character.isSymbol)
    }

    private struct Arrangement {
        var frames: [CGRect]
        var size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrangement(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(width proposed: CGFloat?, subviews: Subviews) -> Arrangement {
        guard subviews.count == 4 else {
            assertionFailure("DetailCardHeaderLayout takes the title, Edit history, Share and the probe")
            return Arrangement(frames: [], size: .zero)
        }
        let title = subviews[0], edit = subviews[1], share = subviews[2], probe = subviews[3]
        let editSize = edit.sizeThatFits(.unspecified)
        let shareSize = share.sizeThatFits(.unspecified)
        let probeSize = probe.sizeThatFits(.unspecified)
        let probeFrame = CGRect(origin: .zero, size: probeSize)
        let buttons = editSize.width + Self.rowSpacing + shareSize.width

        // No width proposed (an ideal-size query): one row, the name on one line.
        guard let width = proposed, width.isFinite else {
            let titleSize = title.sizeThatFits(.unspecified)
            return oneRow(width: titleSize.width + Self.rowSpacing + buttons, title: titleSize,
                          edit: editSize, share: shareSize, probe: probeFrame)
        }

        let room = width - Self.rowSpacing - buttons
        if room >= probeSize.width.rounded(.up) {
            let titleSize = title.sizeThatFits(ProposedViewSize(width: room, height: nil))
            return oneRow(width: width, title: CGSize(width: room, height: titleSize.height),
                          edit: editSize, share: shareSize, probe: probeFrame)
        }

        // The buttons under the name, which gets the whole width. "Edit history" gives way only
        // if the two buttons are wider than the card.
        let titleSize = title.sizeThatFits(ProposedViewSize(width: width, height: nil))
        var editFits = editSize
        if editSize.width + Self.stackedButtonSpacing + shareSize.width > width {
            let editRoom = max(0, width - Self.stackedButtonSpacing - shareSize.width)
            editFits = edit.sizeThatFits(ProposedViewSize(width: editRoom, height: nil))
            editFits.width = min(editFits.width, editRoom)
        }
        let top = titleSize.height + Self.lineSpacing
        let rowHeight = max(editFits.height, shareSize.height)
        return Arrangement(
            frames: [
                CGRect(x: 0, y: 0, width: width, height: titleSize.height),
                CGRect(x: 0, y: top + (rowHeight - editFits.height) / 2,
                       width: editFits.width, height: editFits.height),
                CGRect(x: editFits.width + Self.stackedButtonSpacing, y: top + (rowHeight - shareSize.height) / 2,
                       width: shareSize.width, height: shareSize.height),
                probeFrame,
            ],
            size: CGSize(width: width, height: top + rowHeight))
    }

    /// Title at the leading edge, the buttons at the trailing one, all centred on the row.
    private func oneRow(width: CGFloat, title: CGSize, edit: CGSize, share: CGSize, probe: CGRect) -> Arrangement {
        let height = max(title.height, edit.height, share.height)
        let shareX = width - share.width
        let editX = shareX - Self.rowSpacing - edit.width
        return Arrangement(
            frames: [
                CGRect(x: 0, y: (height - title.height) / 2, width: title.width, height: title.height),
                CGRect(x: editX, y: (height - edit.height) / 2, width: edit.width, height: edit.height),
                CGRect(x: shareX, y: (height - share.height) / 2, width: share.width, height: share.height),
                probe,
            ],
            size: CGSize(width: width, height: height))
    }
}

// MARK: - Pro Locked Card
struct ProLockedCard: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    /// D12's preview: this habit's stats, for the blurred shape of its own 8-week strength and
    /// the count of insights Pro has about it. Nil draws the card without them.
    var preview: HabitStats?
    /// The Overview's locked card (RELEASE-1.5.1.md D1, O6): the shape of the set's 8-week trend,
    /// each week 0…1, drawn as `preview`'s is (levels, blurred, no number), with no insight count
    /// (those are a habit's). Used only when `preview` is nil.
    var previewWeeks: [Double]?
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: LocalizedStringKey, message: LocalizedStringKey, preview: HabitStats? = nil,
         previewWeeks: [Double]? = nil, action: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.preview = preview
        self.previewWeeks = previewWeeks
        self.action = action
    }

    /// How many lines InsightsCard draws for these stats — its own function, so the number
    /// cannot drift from the card it stands for (D12).
    static func insightCount(_ stats: HabitStats) -> Int {
        InsightsCard.lines(for: stats).count
    }

    /// The preview's height, at every text size: decoration, so it never grows with the type.
    static let previewHeight: CGFloat = 44

    /// A capsule while the label is one line. At accessibility sizes it wraps ("Unlock / with Pro"
    /// at AX5), and a capsule's half-height ends ran into both lines (gate 8).
    private var buttonShape: AnyShape {
        typeSize.isAccessibilitySize
            ? AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            : AnyShape(Capsule())
    }

    var body: some View {
        // `count`: a name LocalizationSourceScanTests types as an integer (`%lld`).
        let count = preview.map(Self.insightCount) ?? 0
        Button(action: action) {
            VStack(spacing: 10) {
                if let weeks = preview?.weeklyStrength ?? previewWeeks {
                    StrengthShapePreview(weeks: weeks)
                }
                Image(systemName: "crown.fill")
                    .font(.title2)
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // Only with something to say: "0 insights" would sell nothing.
                if count >= 1 {
                    Text("Stride Pro has \(count) insights about this habit")
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.center)
                }
                Text("Unlock with Pro")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    // Centred like the rest of the card when it wraps.
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(buttonShape.fill(Color.filledGreen))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.appSecondaryBackground))
        }
        .buttonStyle(.plain)
    }
}

/// D12's locked-card preview: the shape of the user's own 8-week strength (StrengthCard's bars,
/// `HabitStats.weeklyStrength`), with no numbers, no dates and no axis, drawn so that no week's
/// value can be read off it:
/// - **relative, not absolute:** each week against the series' own highest, so the tallest bar
///   is always full height and the free Strength tile cannot calibrate the scale;
/// - **three levels** (`levels`), never the score itself: a week reads as low, middle or high;
/// - **one colour**, the same opacity for every bar (opacity would encode the score again);
/// - **heavily blurred**, wider than a bar, so no edge can be measured.
/// VoiceOver skips it: it is a picture of what Pro shows, and what it would say is the numbers
/// it hides.
struct StrengthShapePreview: View {
    /// Each week's score, 0…1, oldest first.
    let weeks: [Double]

    /// The number of heights a bar can take above 0.
    static let levelCount = 3

    /// Each week as a level: 0 for a week with no strength (before the habit, or nothing yet),
    /// else 1…`levelCount` by its share of the series' highest week, rounded up. Every week 0
    /// draws every bar at level 0.
    static func levels(_ weeks: [Double]) -> [Int] {
        guard let top = weeks.max(), top > 0 else { return weeks.map { _ in 0 } }
        return weeks.map { score in
            guard score > 0 else { return 0 }
            // Less a hair, so a share that is exactly a step (a third, two thirds) does not round up
            // to the next one through floating-point noise (0.1 / 0.3 × 3 is 1.0000000000000002).
            let steps = score / top * Double(levelCount) - 1e-9
            return min(levelCount, max(1, Int(steps.rounded(.up))))
        }
    }

    var body: some View {
        let height = ProLockedCard.previewHeight
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(Self.levels(weeks).enumerated()), id: \.offset) { _, level in
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.green.opacity(0.45))
                    .frame(width: 14, height: level == 0 ? 6 : height * CGFloat(level) / CGFloat(Self.levelCount))
            }
        }
        .frame(height: height, alignment: .bottom)
        .padding(8)
        // Wider than a bar and its gap: neighbouring bars run together and every top edge is a
        // gradient; only the rise and fall stay.
        .blur(radius: 10, opaque: false)
        .accessibilityHidden(true)
    }
}

/// The Monday-anchored weeks the 8-week cards draw (TrendCard, StrengthCard), as day-keys, and
/// their labels.
enum StatsWeeks {
    static let count = 8

    /// The Mondays of the `count` weeks ending with the one holding `today` (a day-key, as
    /// `HabitStats.today`), oldest first — the weeks `HabitStats.weeklyStrength` buckets.
    static func mondays(endingWithWeekOf today: Date, count: Int = count) -> [Date] {
        let thisMonday = HabitStats.monday(ofWeekContaining: HabitStats.dayNumber(ofKey: today))
        return (0..<count).reversed().map { HabitStats.key(ofDay: thisMonday - 7 * $0) }
    }

    /// "M/d" in UTC (day-keys are UTC midnights), under each bar. Built once: TrendCard made a
    /// DateFormatter on every render (D10).
    static let label: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    /// What VoiceOver says instead of `label`: the visible "M/d" is a fixed field order it reads
    /// as "nine slash eight". UTC like `label`, and in the picked language, since it is spoken
    /// inside a picked-language sentence. A FormatStyle is a value, not a formatter to cache.
    @MainActor
    static var spoken: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month().day()
        style.timeZone = HabitCalendar.utc.timeZone
        style.locale = appLocale
        return style
    }
}

// MARK: - Weekly Bar Chart
struct WeeklyBarChart: View {
    let habit: Habit
    /// This render's stats (StatsView).
    let stats: HabitStats
    @Environment(\.dynamicTypeSize) private var typeSize
    /// See TrendCard: 30 at the default size keeps the chart at its 110 pt there.
    @ScaledMetric(relativeTo: .caption2) private var labelRoom: CGFloat = 30
    private var weekdayData: [(symbol: String, fullSymbol: String, count: Int, maxCount: Int)] {
        let counts = stats.completionsPerWeekday
        let maxCount = counts.values.max() ?? 1
        let calendar = appCalendar
        let symbols = calendar.shortWeekdaySymbols
        // The abbreviations are for the axis only — VoiceOver mangles "Mon"/"Tue".
        let fullSymbols = calendar.weekdaySymbols

        return (1...7).map { weekday in
            let index = weekday - 1
            return (
                symbol: symbols[index],
                fullSymbol: fullSymbols[index],
                count: counts[weekday] ?? 0,
                maxCount: maxCount
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("By Weekday")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            // Same breakpoint as TrendCard: seven ~41 pt columns cannot hold "Mon" at accessibility
            // sizes, so those draw one row per weekday — with room for the full name.
            let rows = typeSize.isAccessibilitySize
            let layout = rows
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
            layout {
                ForEach(weekdayData, id: \.symbol) { data in
                    let fill = data.count > 0 ? habit.color : Color.gray.opacity(0.2)
                    let fraction = data.maxCount > 0 ? Double(data.count) / Double(data.maxCount) : 0
                    Group {
                        if rows {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(data.fullSymbol)
                                    Spacer()
                                    Text("\(data.count)")
                                }
                                .scaledSystemFont(size: 10)
                                .foregroundStyle(.secondary)
                                HorizontalBar(fraction: fraction, fill: fill)
                            }
                        } else {
                            VStack(spacing: 4) {
                                Text("\(data.count)")
                                    .scaledSystemFont(size: 10)
                                    .foregroundStyle(.secondary)

                                RoundedRectangle(cornerRadius: 4)
                                    .fill(fill)
                                    .frame(height: max(4, CGFloat(fraction) * 80))

                                Text(data.symbol)
                                    .scaledSystemFont(size: 10)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(data.fullSymbol)
                    .accessibilityValue("\(data.count) check-ins")
                }
            }
            .frame(height: rows ? nil : 80 + labelRoom)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.appSecondaryBackground)
        )
    }
}

// MARK: - Heatmap
struct HeatmapView: View {
    let habit: Habit
    /// This render's stats (StatsView), passed on to the grid: its 84 cells, its note dots and
    /// its summary read this one cached set (D3) instead of 84 `isCompletedOn` lookups.
    let stats: HabitStats
    /// The window's shell, for the grid's tap and its VoiceOver action (D5).
    let shell: ShellState
    private var calendar: Calendar { appCalendar }
    /// The legend's swatches grow with the "Less"/"More" beside them; 12 at the default size.
    @ScaledMetric(relativeTo: .caption2) private var swatch: CGFloat = 12

    /// Twelve weeks ending today as week columns of seven cells, each day in the row of its own
    /// weekday and the oldest week padded at the TOP (`HeatmapLayout`, RELEASE-1.4.0.md D2). The
    /// grid used to split the days at `firstWeekday` and pad every short column at the bottom, so
    /// the oldest, partial week was drawn from the top row down — Thursday beside "S" — whenever
    /// the twelve weeks did not start on the first day of a week, six days in seven.
    private var weekColumns: [[Date?]] {
        let calendar = self.calendar
        return HeatmapLayout.columns(of: HeatmapLayout.days(endingOn: Date(), calendar: calendar), calendar: calendar)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Activity")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            HeatmapGrid(habit: habit, stats: stats, shell: shell, columns: weekColumns, calendar: calendar)
                // The cells scale with the weekday letters. Past .accessibility2 that only makes
                // the grid taller than the screen while showing fewer weeks, and VoiceOver reads
                // the grid as one summary anyway.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)

            HStack(spacing: 4) {
                Spacer()
                Text("Less")
                    .scaledSystemFont(size: 9)
                    .foregroundStyle(.secondary)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.gray.opacity(0.15))
                    .frame(width: swatch, height: swatch)
                RoundedRectangle(cornerRadius: 2)
                    .fill(habit.color)
                    .frame(width: swatch, height: swatch)
                Text("More")
                    .scaledSystemFont(size: 9)
                    .foregroundStyle(.secondary)
            }
            // A colour ramp legend; the grid's summary states the count outright.
            .accessibilityHidden(true)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.appSecondaryBackground)
        )
    }
}

/// The weekday letters and the 12-week grid. Its own view so that the `@ScaledMetric` cell size
/// reads the Dynamic Type size HeatmapView caps, not the uncapped one.
///
/// Compact width (phones): the `@ScaledMetric` cell, 14 pt at the default size, as in 1.3.x. The
/// 12 or 13 columns (at most 218 pt) fit beside the letters with room to spare. The cells scale
/// with the letters, and from the first accessibility size the grid is wider than a phone: it
/// becomes a horizontally scrolling strip that opens on the CURRENT week (the trailing end) with
/// its indicator shown, instead of overflowing the card or opening on the oldest week.
///
/// Regular width and the Mac (D2): the fixed cell drew the grid across about a quarter of an
/// iPad's card. There the cell grows until 13 columns and the letters fill the row
/// (`HeatmapLayout.cellSize`; 41 pt at the 680 pt cap, 99.5 % of the card), never below the
/// scaled cell, so a narrow window or the accessibility strip still scrolls as on a phone. The
/// row is measured here, OUTSIDE the horizontal ScrollView, which proposes unlimited width to
/// what is inside it. The grid hugs its columns at the row's trailing edge: on the one day in
/// seven with only 12 columns the spare width sits on the leading side and the current week
/// still ends at the card's edge, and the cell, sized for 13, does not change from day to day.
///
/// **A tap opens History on that day, at every width (RELEASE-1.4.1.md D5).** No cell toggles:
/// a phone's cell is 14 pt, a regular-width one can be too (`cellSize` never goes below the
/// scaled cell), and an untick tombstones on every device. One tap gesture over the columns
/// finds the day through `HeatmapLayout.day(at:in:cell:)`, so the 3 pt gaps are not dead and no
/// cell is a Button: on the Mac nothing here takes keyboard focus (no 84 Tab stops). The Edit
/// history button on the detail card is the keyboard path.
///
/// **Accessibility (a D5 decision).** The grid is ONE element: "Activity", its value the
/// completed days of the 84 and the current streak, and an "Edit history" action — VoiceOver's
/// double-tap does the same — that opens History on today. History's month grid is the
/// per-day accessible equivalent; 84 stops here told no more than its summary does.
private struct HeatmapGrid: View {
    let habit: Habit
    let stats: HabitStats
    let shell: ShellState
    /// Seven cells each, top to bottom in the letters' order; nil is an empty cell.
    let columns: [[Date?]]
    let calendar: Calendar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.shellUsesRegularLayout) private var regularLayout
    @ScaledMetric(relativeTo: .caption2) private var scaledCell: CGFloat = 14
    /// The row's width (the card's inside), 0 until the first layout pass has measured it.
    @State private var rowWidth: CGFloat = 0

    /// History on `day` (a local midnight from the columns, or now): a shell sheet (D6).
    private func openHistory(on day: Date) {
        shell.request = .history(habitID: habit.id, day: day)
    }

    /// The grid's VoiceOver value: "N of 84 days completed", then the current streak in the
    /// habit's unit. One key per unit, chosen outside the interpolation; the counts are locals,
    /// so the source scan can type them.
    private var summary: Text {
        let tally = HeatmapLayout.tally(columns) { stats.isCompleted(on: $0) }
        let completed = tally.completed
        let total = tally.total
        let streak = stats.currentStreak()
        return habit.schedule == .timesPerWeek
            ? Text("\(completed) of \(total) days completed, \(streak) week streak")
            : Text("\(completed) of \(total) days completed, \(streak) day streak")
    }

    var body: some View {
        let strip = typeSize.isAccessibilitySize
        let cell = HeatmapLayout.cellSize(scaled: scaledCell, availableWidth: rowWidth, regular: regularLayout)
        HStack(alignment: .top, spacing: HeatmapLayout.spacing) {
            // Row labels that only mean anything through visual alignment with the grid.
            VStack(alignment: .trailing, spacing: HeatmapLayout.spacing) {
                ForEach(0..<7, id: \.self) { i in
                    let symbols = calendar.veryShortWeekdaySymbols
                    let index = (calendar.firstWeekday - 1 + i) % 7
                    Text(symbols[index])
                        .scaledSystemFont(size: 9)
                        .foregroundStyle(.secondary)
                        .frame(width: cell, height: cell)
                }
            }
            .accessibilityHidden(true)

            ScrollView(.horizontal, showsIndicators: strip) {
                HStack(spacing: HeatmapLayout.spacing) {
                    ForEach(columns.indices, id: \.self) { weekIndex in
                        VStack(spacing: HeatmapLayout.spacing) {
                            ForEach(0..<7, id: \.self) { row in
                                dayCell(columns[weekIndex][row], side: cell)
                            }
                        }
                    }
                }
                // The whole block, gaps included, takes the tap; the location is in the columns'
                // own space, so it scrolls with the strip.
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in
                    if let day = HeatmapLayout.day(at: location, in: columns, cell: cell) { openHistory(on: day) }
                }
            }
            // nil (the system default) below the breakpoint, where the grid is narrower than the
            // scroll view: an anchor can also position content like that, and at the default
            // size nothing may move (store screenshots are diffed).
            .defaultScrollAnchor(strip ? .trailing : nil)
            .frame(width: scrollWidth(cell: cell))
        }
        .frame(maxWidth: .infinity, alignment: regularLayout ? .trailing : .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            rowWidth = width
        }
        #if os(macOS)
        // Said outright, although nothing inside is a control: a Tab never stops in the grid.
        .focusable(false)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity")
        .accessibilityValue(summary)
        .accessibilityHint("Opens History")
        .accessibilityAddTraits(.isButton)
        // VoiceOver's double-tap: without a default action it would tap the element's centre — a
        // day about six weeks back, picked by geometry.
        .accessibilityAction { openHistory(on: Date()) }
        .accessibilityAction(named: "Edit history") { openHistory(on: Date()) }
    }

    /// At regular width, once measured: the columns' own width, or what the row leaves beside the
    /// letters when they are wider (the strip, a narrow Mac window) — so the grid can sit at the
    /// trailing edge. Otherwise nil, and the scroll view takes the row, as in 1.3.x.
    private func scrollWidth(cell: CGFloat) -> CGFloat? {
        guard regularLayout, rowWidth > 0, !columns.isEmpty else { return nil }
        let spacing = HeatmapLayout.spacing
        let columnsWidth = CGFloat(columns.count) * cell + CGFloat(columns.count - 1) * spacing
        return min(columnsWidth, max(0, rowWidth - cell - spacing))
    }

    @ViewBuilder
    private func dayCell(_ day: Date?, side: CGFloat) -> some View {
        if let day {
            let model = HeatmapLayout.Cell(completed: stats.isCompleted(on: day), hasNote: stats.hasNote(on: day))
            let completed = model.fill == .completed
            RoundedRectangle(cornerRadius: 2)
                .fill(completed ? habit.color : Color.gray.opacity(0.15))
                .frame(width: side, height: side)
                .overlay {
                    // The day carries a note (D5, D7): a dot that contrasts with either fill — on
                    // the habit's colour white, or black where white would not show (Yellow,
                    // Green, Orange, Teal; `Color.content(onFillHex:)`). A count day below its
                    // target can carry one too, on the empty fill.
                    if model.hasNote {
                        Circle()
                            .fill(completed ? Color.content(onFillHex: habit.colorHex) : habit.color)
                            .frame(width: HeatmapLayout.noteDot, height: HeatmapLayout.noteDot)
                    }
                }
        } else {
            // Before the twelve weeks, or after today: room, not a day.
            Color.clear.frame(width: side, height: side)
        }
    }
}

// MARK: - Dynamic Type helpers

/// `.font(.system(size:))` that grows with Dynamic Type. SwiftUI has
/// `Font.custom(_:size:relativeTo:)` but no system-font equivalent, and moving the 8–10 pt chart
/// labels to `.caption2` (11 pt) would shift every chart at the default size, where the store
/// screenshots are diffed against the previous release. `@ScaledMetric` returns the base size
/// exactly at the default (`.large`) size, so only the other sizes change.
struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight?

    init(size: CGFloat, weight: Font.Weight?, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    /// A fixed-size system font that scales like `style`. To cap it (decorative symbols), put
    /// `.dynamicTypeSize(...)` AFTER this modifier: the cap has to be in the environment the
    /// scaled metric reads.
    func scaledSystemFont(size: CGFloat, weight: Font.Weight? = nil,
                          relativeTo style: Font.TextStyle = .caption2) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, relativeTo: style))
    }
}

/// A left-to-right bar for the accessibility-size rows of the bar charts; `fraction` in 0...1.
/// Never shorter than the 4 pt stub the columns draw for zero, and drawn over a faint full-width
/// track, so an empty week still reads as a value on a scale and not as missing data. Also
/// StrengthCard's (StatsProCards.swift).
struct HorizontalBar: View {
    let fraction: Double
    let fill: Color

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 4)
                .fill(fill)
                .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
        }
        .frame(height: 12)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.1)))
    }
}

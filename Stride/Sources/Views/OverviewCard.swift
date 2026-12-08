import SwiftUI

/// Statistics' Overview of a set of habits (RELEASE-1.5.1.md D1): All (every active habit) or
/// one group (its active members), for Pro. Every number is `OverviewMath.overview(of:today:)`
/// over the stats StatsView read from StatsCache once in this render; the card reads nothing
/// itself and keeps nothing across renders.
///
/// - **The 30-day rate** and **mean strength**, each with its change when OverviewMath has one
///   (signed points, a rise in the palette's Green and a drop in its Orange as text on the card,
///   `Color.readableText`, as StrengthCard's change tiles).
/// - **The members, strongest first,** each with its strength and its own 30-day counted rate,
///   so the rate above is the mean of the rates printed under it (gate 2; printed percents
///   truncate, `StatsInsights.percent`, so the printed mean can differ from the printed rows'
///   mean by a point: gate 2 compares the raw values). A row's tap selects that habit's chip.
/// - **The 8-week trend:** the members' mean weekly counted rate, in TrendCard's bars (no Swift
///   Charts; StrengthCard draws its own the same way). A week no member counted draws no bar.
/// - **Nothing counted yet** (`.empty`): one line instead of numbers.
struct OverviewCard: View {
    let outcome: OverviewMath.Outcome
    /// The members by id: each ranked row's emoji and name.
    let habits: [UUID: Habit]
    /// The bars' colour: the group's, or the app's green for All (`allTintHex`).
    let tintHex: String
    /// A ranked row's tap: that habit's chip (StatsView sets `ShellState.statsScope`).
    let select: (UUID) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    /// Room for the value and date labels around the bars, as TrendCard: 30 at the default size.
    @ScaledMetric(relativeTo: .caption2) private var labelRoom: CGFloat = 30

    /// All's bars: the palette's Green, a new group's default colour too (`HabitGroup.init`).
    static let allTintHex = "#34C759"

    /// Handles for the hosted tests (StatsOverviewRenderTests).
    static let rateIdentifier = "stats.overview.rate"
    static let strengthIdentifier = "stats.overview.strength"
    static let emptyIdentifier = "stats.overview.empty"
    static func memberIdentifier(_ id: UUID) -> String { "stats.overview.member.\(id.uuidString)" }

    /// The set's members, paired with their stats (OverviewMath needs the id and the name).
    static func members(of habits: [Habit], stats: [HabitStats]) -> [OverviewMath.Member] {
        zip(habits, stats).map { OverviewMath.Member(habit: $0, stats: $1) }
    }

    /// A rate as every card prints it: whole percent, truncated.
    static func percentText(_ rate: Double) -> String { "\(StatsInsights.percent(rate))%" }

    /// The rate's change in points, truncated as the percents are (a change of 5.9 points
    /// reads +5, as 62.9 % reads 62 %) — but not below a whole point the subtraction only just
    /// missed: 0.6 − 0.4 is 0.19999999999999996, which truncated read +19 beside 60 % and 40 %
    /// (Gemini N7).
    static func ratePoints(_ change: Double) -> Int {
        let points = change * 100
        return Int(points + (points < 0 ? -1e-9 : 1e-9))
    }

    /// The strength's change in points of the 0–100 score, rounded as the score is
    /// (`HabitScore.displayValue`).
    static func strengthPoints(_ change: Double) -> Int { Int((change * 100).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProCardHeader(title: "Overview")
            switch outcome {
            case .empty:
                Text("Nothing to count yet: the Overview starts with the first day a habit is due")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(Self.emptyIdentifier)
            case .overview(let overview):
                tiles(overview)
                // `-statsScrollTo overviewMembers|overviewTrend` (DEBUG, the sweep's AX frames: the
                // card runs several screens there). Release builds carry no id.
                #if DEBUG
                ranking(overview).id("overviewMembers")
                trend(overview).id("overviewTrend")
                #else
                ranking(overview)
                trend(overview)
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.appSecondaryBackground))
    }

    // MARK: - The two numbers

    /// Side by side, or stacked at accessibility sizes, as the detail card's tiles.
    private func tiles(_ overview: OverviewMath.Overview) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        return layout {
            tile(title: "30-Day Rate", value: Self.percentText(overview.rate),
                 change: overview.rateChange.map(Self.ratePoints), caption: "vs the 30 days before")
                .accessibilityIdentifier(Self.rateIdentifier)
            tile(title: "Strength", value: "\(HabitScore.displayValue(overview.strength))",
                 change: overview.strengthChange.map(Self.strengthPoints), caption: "vs 30 days ago")
                .accessibilityIdentifier(Self.strengthIdentifier)
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
        }
    }

    /// A number, and under it its change ("+5", "−3" or "0", signed in the locale's way) with
    /// what it is measured against. No change line when OverviewMath has none (D1: a member
    /// without both windows, or too young, never makes one up).
    private func tile(title: LocalizedStringKey, value: String, change: Int?, caption: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.title2.bold())
            if let change {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(change, format: .number.sign(strategy: .always(includingZero: false)))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(changeColor(change))
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func changeColor(_ change: Int) -> Color {
        change > 0 ? Color.readableText(hex: StrengthCard.riseHex, in: colorScheme)
            : change < 0 ? Color.readableText(hex: StrengthCard.dropHex, in: colorScheme)
            : Color.secondary
    }

    // MARK: - The members

    private func ranking(_ overview: OverviewMath.Overview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The columns' names, over the rows; VoiceOver hears both in each row's value.
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    strengthColumn(Text("Strength"))
                    rateColumn(Text("30-Day Rate"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            ForEach(overview.ranking, id: \.id) { member in
                if let habit = habits[member.id] {
                    memberRow(member, habit: habit)
                }
            }
        }
    }

    private func memberRow(_ member: OverviewMath.RankedMember, habit: Habit) -> some View {
        // `current` and `percent`: names LocalizationSourceScanTests types as integers (`%lld`).
        let current = HabitScore.displayValue(member.strength)
        let strength = current
        let percent = member.rate.map(StatsInsights.percent) ?? 0
        let rate = member.rate.map(Self.percentText) ?? "–"
        // One sentence, visible at accessibility sizes and spoken at every size.
        let spoken: Text = member.rate == nil
            ? Text("Strength \(current), no 30-day rate yet")
            : Text("Strength \(current), 30-day rate \(percent)%")
        return Button {
            select(member.id)
        } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        name(habit)
                        spoken
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        name(habit)
                        Spacer(minLength: 8)
                        strengthColumn(Text(verbatim: "\(strength)")
                            .font(.subheadline.monospacedDigit()))
                        rateColumn(Text(verbatim: rate)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary))
                    }
                }
            }
            .padding(.vertical, 6)
            // A 44-pt target at every size (rule 6); the row's whole width takes the tap.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The Button is one element; its name is the habit's, its value the two numbers.
        .accessibilityLabel(Text(verbatim: habit.name))
        .accessibilityValue(spoken)
        .accessibilityHint("Shows this habit's statistics")
        .accessibilityIdentifier(Self.memberIdentifier(member.id))
    }

    /// The two number columns, as wide in the header as in every row: the wider of the column's
    /// name and its widest value, each right-aligned. Sized each to its own text, a row's strength
    /// sat under "30-Day Rate" and nothing under "Strength".
    private func strengthColumn(_ content: some View) -> some View {
        column(Text("Strength"), widest: "100", content)
    }

    private func rateColumn(_ content: some View) -> some View {
        column(Text("30-Day Rate"), widest: "100%", content)
    }

    private func column(_ title: Text, widest: String, _ content: some View) -> some View {
        ZStack(alignment: .trailing) {
            title.font(.caption).hidden()
            Text(verbatim: widest).font(.subheadline.monospacedDigit()).hidden()
            content
        }
        .fixedSize()
    }

    private func name(_ habit: Habit) -> some View {
        HStack(spacing: 6) {
            Text(habit.emoji)
            Text(habit.name)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - The 8 weeks

    /// TrendCard's bars of the members' mean weekly counted rate: eight columns, or one row per
    /// week at accessibility sizes (eight ~37 pt columns cannot hold "12/28" there).
    private func trend(_ overview: OverviewMath.Overview) -> some View {
        let spoken = StatsWeeks.spoken
        let tint = Color(hex: tintHex) ?? .green
        let rows = typeSize.isAccessibilitySize
        let layout = rows
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
        return VStack(alignment: .leading, spacing: 8) {
            Text("8-Week Trend")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            layout {
                ForEach(overview.trend, id: \.week) { week in
                    let label = StatsWeeks.label.string(from: week.week.monday)
                    // `point.spokenDate`, as TrendCard names it (and the source scan types it).
                    let point = (spokenDate: week.week.monday.formatted(spoken), rate: week.rate)
                    let fill = week.rate.map { $0 > 0 ? tint.opacity(0.4 + 0.6 * $0) : Color.gray.opacity(0.2) }
                    Group {
                        if rows {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(verbatim: label)
                                        .scaledSystemFont(size: 8)
                                    Spacer()
                                    if let rate = week.rate {
                                        Text(verbatim: "\(StatsInsights.percent(rate))")
                                            .scaledSystemFont(size: 9)
                                    }
                                }
                                .foregroundStyle(.secondary)
                                if let rate = week.rate, let fill {
                                    HorizontalBar(fraction: rate, fill: fill)
                                }
                            }
                        } else {
                            VStack(spacing: 4) {
                                // Bottom-aligned, as TrendCard: a week no member counted keeps
                                // only its date, under an empty slot.
                                if let rate = week.rate, let fill {
                                    Text(verbatim: "\(StatsInsights.percent(rate))")
                                        .scaledSystemFont(size: 9)
                                        .foregroundStyle(.secondary)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(fill)
                                        .frame(height: max(4, CGFloat(rate) * 80))
                                }
                                Text(verbatim: label)
                                    .scaledSystemFont(size: 8)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Week of \(point.spokenDate)")
                    // The bar's own label truncates; the spoken value is the same number.
                    .accessibilityValue(point.rate.map { Text(verbatim: Self.percentText($0)) } ?? Text(verbatim: ""))
                }
            }
            // The tallest bar is 80 pt; the rest is the two labels, so only that part scales.
            .frame(height: rows ? nil : 80 + labelRoom)
        }
    }
}

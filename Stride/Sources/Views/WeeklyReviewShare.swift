import SwiftUI
import SwiftData
import ImageIO
import UniformTypeIdentifiers

/// Share the week as an image (RELEASE-1.5.1.md D6, X6; cut first at the freeze if not green).
///
/// The review's toolbar button opens `WeeklyReviewShareSheet`: a preview of the picture, "Include
/// notes" (off by default) when the week has notes, and the ShareLink. The picture is the week's
/// title, the ring and rate, the change in points, the perfect days, and each habit's name, strip
/// and rate by section; the notes only when asked for. It is drawn with `ImageRenderer` exactly as
/// ShareStreakView draws its card (scale 2, a fixed 380-pt width, the picked language handed over
/// in `.environment(\.locale)`, a UIImage or an NSImage), once per week, setting and store state
/// (`Renderer`), at the default text size whatever the UI's (it is a picture, not the UI), in the
/// light scheme. Nothing is uploaded: no account, no URL, only the image the share sheet hands
/// where the user sends it. Nothing is written to the store.
enum WeeklyReviewShare {

    /// Everything the picture shows, as plain values: built once at the button's tap from the
    /// review's cached stats and its notes, never holding a model object.
    struct Content: Identifiable, Hashable {
        let week: WeeklyReviewMath.WeekRange
        let relation: WeeklyReviewMath.Relation
        /// The week's dates, as the review's header writes them.
        let dates: String
        /// The ring's rate; nil when nothing in the week counts (no ring, as the review).
        let rate: Double?
        /// The change in points against the previous week (`Review.changePoints`).
        let changePoints: Int?
        let perfectDays: Int
        /// Whether the sections have headers: only for a user with groups, as the review.
        let showsSectionHeaders: Bool
        let sections: [Section]
        /// The week's notes, kept record's first (D5); drawn only with "Include notes".
        let notes: [Note]
        /// StatsCache's `generation` the stats and the notes were read at: after a save (a sync
        /// pull, a note edited in another window) the week is drawn again, as the page shows it.
        let generation: Int

        var id: Int { week.mondayNumber }
    }

    struct Section: Hashable {
        let title: String
        let color: Color
        let rate: Double?
        let rows: [Row]
    }

    struct Row: Hashable {
        let id: UUID
        let emoji: String
        let name: String
        let color: Color
        let strip: [WeeklyReviewMath.DayState]
        let rate: Double?
        let endsBeforeStart: Bool
    }

    struct Note: Hashable {
        let id: String
        /// "Mon, Nov 3" (`WeeklyReviewView.noteDay`).
        let day: String
        /// The habit's emoji and name.
        let habit: String
        let kept: String?
        let others: [String]
    }

    /// The picture of `week` for `habits` (the review's: not archived, in its order) with their
    /// `stats` (StatsCache's, built for `today`, a day-key, at `generation`), in `groups`' order:
    /// the same `WeeklyReviewMath` the page draws from.
    @MainActor
    static func content(habits: [Habit], groups: [HabitGroup], stats: [HabitStats], week: WeeklyReviewMath.WeekRange,
                        today: Date, calendar: Calendar, notes: [WeeklyReviewNotes.DayNotes],
                        generation: Int, locale: Locale) -> Content {
        let inputs = zip(habits, stats).map { WeeklyReviewMath.HabitInput(habit: $0, stats: $1) }
        let review = WeeklyReviewMath.review(of: inputs, week: week, groupOrder: groups.map(\.id))
        let thisWeek = WeeklyReviewMath.weekRange(containing: today, in: calendar)
        let relation: WeeklyReviewMath.Relation = week == thisWeek ? .thisWeek
            : week == thisWeek.previous ? .lastWeek : .earlier
        let rows = Dictionary(uniqueKeysWithValues: review.rows.map { ($0.index, $0) })
        let sections = review.sections.map { section -> Section in
            let group = section.groupID.flatMap { id in groups.first { $0.id == id } }
            return Section(
                title: group?.name ?? appLocalized("Ungrouped"), color: group?.color ?? .gray, rate: section.rate,
                rows: section.members.compactMap { index in
                    guard let row = rows[index] else { return nil }
                    let habit = habits[index]
                    return Row(id: habit.id, emoji: habit.emoji, name: habit.name, color: habit.color,
                               strip: WeeklyReviewMath.dayStates(of: stats[index], week: week),
                               rate: row.rate, endsBeforeStart: row.endsBeforeStart)
                })
        }
        let byID = Dictionary(habits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = notes.compactMap { note -> Note? in
            guard let habit = byID[note.habitID] else { return nil }
            return Note(id: "\(note.habitID.uuidString).\(HabitStats.dayNumber(ofKey: note.day))",
                        day: WeeklyReviewView.noteDay(note.day, locale: locale),
                        habit: "\(habit.emoji) \(habit.name)", kept: note.kept, others: note.others)
        }
        return Content(week: week, relation: relation,
                       dates: WeeklyReviewView.dates(of: week, today: today, locale: locale),
                       rate: review.overall, changePoints: review.changePoints,
                       perfectDays: WeeklyReviewMath.perfectDayCount(of: inputs, week: week),
                       showsSectionHeaders: !groups.isEmpty, sections: sections, notes: listed,
                       generation: generation)
    }

    // MARK: - Rendering

    /// The fixed width the card is drawn at, as ShareStreakView's.
    static let width: CGFloat = 380

    /// The card as it is rendered: padded, 380 pt wide, at the default text size and in the light
    /// scheme whatever the UI's, in `locale` (ImageRenderer draws outside the window's hierarchy,
    /// so the picked language has to be handed over, or its words follow the device's).
    @MainActor
    static func renderedView(_ content: Content, includeNotes: Bool, locale: Locale) -> some View {
        WeeklyReviewShareCard(content: content, includeNotes: includeNotes)
            .padding(20)
            .frame(width: width)
            .background(Color(white: 0.94))
            .environment(\.locale, locale)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .light)
    }

    /// ImageRenderer at scale 2, as ShareStreakView.
    @MainActor
    private static func renderer(_ content: Content, includeNotes: Bool, locale: Locale) -> ImageRenderer<some View> {
        let renderer = ImageRenderer(content: renderedView(content, includeNotes: includeNotes, locale: locale))
        renderer.scale = 2
        return renderer
    }

    /// The picture as an `Image` for ShareLink: a UIImage or an NSImage, as ShareStreakView hands
    /// over (an Image made from either exports as a picture).
    @MainActor
    static func render(_ content: Content, includeNotes: Bool, locale: Locale) -> Image {
        let renderer = renderer(content, includeNotes: includeNotes, locale: locale)
        #if os(macOS)
        if let nsImage = renderer.nsImage {
            return Image(nsImage: nsImage)
        }
        #else
        if let uiImage = renderer.uiImage {
            return Image(uiImage: uiImage)
        }
        #endif
        return Image(systemName: "photo")
    }

    /// The renderings of one open review: each (content, include notes) drawn once, then kept. The
    /// sheet asks again whenever "Include notes" changes or it is opened again on a week already
    /// drawn; neither redraws until a save changed the store. Keyed by everything drawn, since a
    /// group renamed, recoloured or moved does not bump StatsCache's `generation` (third round, T4).
    @MainActor
    final class Renderer {
        private struct Key: Hashable {
            let content: Content
            let includeNotes: Bool
        }

        private var images: [Key: Image] = [:]
        /// How many pictures were drawn (the hosted tests read it: once per week and setting).
        private(set) var renderCount = 0
        /// The setting of the last picture asked for (the hosted tests: notes off by default).
        private(set) var lastIncludeNotes: Bool?

        func image(for content: Content, includeNotes: Bool, locale: Locale) -> Image {
            lastIncludeNotes = includeNotes
            let key = Key(content: content, includeNotes: includeNotes)
            if let image = images[key] { return image }
            let image = WeeklyReviewShare.render(content, includeNotes: includeNotes, locale: locale)
            renderCount += 1
            images[key] = image
            return image
        }
    }

    #if DEBUG
    /// The picture as PNG data, for `-shareReview` (D9; the capture's file). DEBUG only: a Release
    /// build never writes the picture anywhere but the share sheet (Data safety 5).
    @MainActor
    static func pngData(_ content: Content, includeNotes: Bool, locale: Locale) -> Data? {
        guard let image = renderer(content, includeNotes: includeNotes, locale: locale).cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// This week's picture from the store, as the review would share it: the habits it lists, the
    /// groups in its order, StatsCache's stats for today, the week's notes (`-shareReview`).
    /// `weeksBack` 1 is last week's (`-shareReviewWeek last`: the demo's notes are on last week).
    @MainActor
    static func currentWeek(in context: ModelContext, now: Date = Date(), calendar: Calendar = .current,
                            weeksBack: Int = 0, locale: Locale) -> Content? {
        let habitsDescriptor = FetchDescriptor<Habit>(predicate: #Predicate { !$0.isArchived },
                                                      sortBy: [SortDescriptor(\.sortOrder)])
        let groupsDescriptor = FetchDescriptor<HabitGroup>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.id)])
        guard let habits = try? context.fetch(habitsDescriptor), !habits.isEmpty,
              let groups = try? context.fetch(groupsDescriptor) else { return nil }
        let today = WeeklyReviewMath.today(now: now, calendar: calendar)
        let day = calendar.date(byAdding: .day, value: -7 * weeksBack, to: today) ?? today
        let week = WeeklyReviewMath.weekRange(containing: day, in: calendar)
        let stats = StatsCache.shared.stats(for: habits, today: today, calendar: calendar)
        let fetched = (try? context.fetch(WeeklyReviewNotes.fetchDescriptor(for: week))) ?? []
        return content(habits: habits, groups: groups, stats: stats, week: week, today: today, calendar: calendar,
                       notes: WeeklyReviewNotes.notes(of: habits, fetched: fetched, week: week, through: today),
                       generation: StatsCache.shared.generation, locale: locale)
    }
    #endif
}

// MARK: - The sheet

/// The share button's sheet (D6): the picture as it will be sent, "Include notes" (off by
/// default, and only when the week has notes), and the ShareLink. Opened only by the button's tap
/// (rule 4). The picture comes from the review's `Renderer`, so turning notes on and off again, or
/// opening the sheet again, draws nothing twice.
struct WeeklyReviewShareSheet: View {
    let content: WeeklyReviewShare.Content
    let renderer: WeeklyReviewShare.Renderer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// Off by default (D6): a note is private until its writer chooses to share it.
    @State private var includeNotes = false
    @State private var image: Image?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    preview
                    if !content.notes.isEmpty {
                        Toggle("Include notes", isOn: $includeNotes)
                            .accessibilityIdentifier("review.share.includeNotes")
                    }
                    shareLink
                }
                .frame(maxWidth: WeeklyReviewShare.width)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .background(Color.appBackground)
            .navigationTitle("Share Week")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            // The first picture, then one per setting the toggle reaches (each drawn once).
            .task(id: includeNotes) {
                image = renderer.image(for: content, includeNotes: includeNotes, locale: locale)
            }
        }
        #if os(macOS)
        // A Mac sheet sized to a ScrollView is a sliver (the review's own sheet says why).
        .frame(minWidth: 420, idealWidth: 460, minHeight: 520, idealHeight: 680)
        #endif
    }

    @ViewBuilder
    private var preview: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
            } else {
                // Before the first picture: the same place, so nothing jumps when it arrives.
                Color.secondary.opacity(0.1)
                    .aspectRatio(0.6, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Weekly Review"))
        .accessibilityValue(Text(verbatim: content.dates))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("review.share.preview")
    }

    @ViewBuilder
    private var shareLink: some View {
        if let image {
            // The receiving app keeps this title, so it is in the picked language (as ShareStreakView's).
            let title: String = "\(appLocalized("Weekly Review")) · \(content.dates)"
            ShareLink(item: image, preview: SharePreview(title, image: image)) {
                shareLabel
            }
            #if os(macOS)
            // The Mac draws a bordered bezel round the label: a grey frame around the green button.
            .buttonStyle(.plain)
            #endif
            .accessibilityIdentifier("review.share.link")
        } else {
            shareLabel
                .opacity(0.5)
                .accessibilityHidden(true)
        }
    }

    private var shareLabel: some View {
        Label("Share Week", systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.filledGreen)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - The card

/// The picture itself: drawn only through `WeeklyReviewShare.renderedView` (fixed width, default
/// text size, light scheme), so nothing here adapts to the UI's settings.
struct WeeklyReviewShareCard: View {
    let content: WeeklyReviewShare.Content
    let includeNotes: Bool

    var body: some View {
        VStack(spacing: 16) {
            header
            if let rate = content.rate {
                WeeklyRateRing(rate: rate)
            }
            if let points = content.changePoints {
                change(points)
            }
            if content.perfectDays > 0 {
                let count = content.perfectDays
                Label("\(count) perfect days", systemImage: "star.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(content.sections.enumerated()), id: \.offset) { _, section in
                    if content.showsSectionHeaders {
                        sectionHeader(section)
                    }
                    ForEach(section.rows, id: \.id) { row in
                        rowView(row)
                    }
                }
            }
            if includeNotes, !content.notes.isEmpty {
                Divider()
                notes
            }
            Text("Stride")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 24).fill(Color.white))
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("Weekly Review")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Group {
                switch content.relation {
                case .thisWeek: Text("This week so far")
                case .lastWeek: Text("Last week")
                case .earlier: Text(verbatim: content.dates)
                }
            }
            .font(.title3.bold())
            if content.relation != .earlier {
                Text(verbatim: content.dates)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
    }

    /// The review's change line, in its colours on the light scheme.
    private func change(_ points: Int) -> some View {
        let color = points > 0 ? Color.readableText(hex: StrengthCard.riseHex, in: .light)
            : points < 0 ? Color.readableText(hex: StrengthCard.dropHex, in: .light) : Color.secondary
        return HStack(spacing: 4) {
            if points != 0 {
                Image(systemName: points > 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.bold())
            }
            Group {
                if points > 0 {
                    Text("+\(points) points vs previous week")
                } else if points < 0 {
                    // A drop is passed as a positive number after "−", as the review's change line.
                    let points = -points
                    Text("−\(points) points vs previous week")
                } else {
                    Text("Level with the previous week")
                }
            }
            .font(.caption)
        }
        .foregroundStyle(color)
    }

    private func sectionHeader(_ section: WeeklyReviewShare.Section) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(section.color)
                .frame(width: 8, height: 8)
            Text(verbatim: section.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let percent = section.rate.map(StatsInsights.percent) {
                Text("\(percent)%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func rowView(_ row: WeeklyReviewShare.Row) -> some View {
        HStack(spacing: 10) {
            Text(row.emoji)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                DayStrip(states: row.strip, color: row.color)
            }
            // Before the spacer: at equal priority the two halve the row and a short name wraps.
            .layoutPriority(1)
            Spacer(minLength: 8)
            Group {
                if let percent = row.rate.map(StatsInsights.percent) {
                    Text("\(percent)%")
                } else if row.endsBeforeStart {
                    Text("Not started")
                } else {
                    Text(verbatim: "–")
                }
            }
            .font(.subheadline.bold())
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes")
                .font(.headline)
            ForEach(content.notes, id: \.id) { note in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(note.day) · \(note.habit)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let kept = note.kept {
                        Text(verbatim: kept)
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                    ForEach(note.others, id: \.self) { other in
                        Text(verbatim: other)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

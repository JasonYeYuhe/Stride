import StoreKit
import SwiftUI

// MARK: - Pro Paywall View

/// The paywall (RELEASE-1.4.2.md D4): what Stride Pro is, three plan cards, and one buy button
/// with the selected plan's terms beside it.
///
/// - **Values, not words, come from the model.** `StoreService.paywallModel` (or, in DEBUG, a
///   `PaywallFixture`) gives the plan order (Yearly, Monthly, Lifetime: by kind, never price), the
///   selection, the CTA and terms kinds, Yearly's per-month figure and the savings badge. This
///   view owns every catalog key; only prices come from StoreKit.
/// - **Selection.** Yearly is selected first; tapping a card selects it; the one CTA under the
///   cards buys the selection.
/// - **The bar.** The CTA, the selected plan's terms, Restore Purchases and the Terms and Privacy
///   links sit in a bar pinned to the bottom (`safeAreaInset`), so they are on the first screen.
///   At accessibility sizes, or wherever the bar would take more than `barShareLimit` of the
///   height (a probe `ViewThatFits` decides), the bar is the end of the scroll content instead.
/// - **States** (`PaywallPhase`): loading, load failed, ready, purchasing, pending, restore's
///   answer inline, a failed purchase through the alert, unlocked with Continue.
/// - **Dismissal.** An entitlement that arrives while this paywall's own purchase or restore is
///   not running (another device, a cold start's late read) closes it: there is nothing left to
///   sell. Its own purchase ends on "Stride Pro is unlocked" with Continue instead.
struct ProPaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    let store = StoreService.shared

    /// Why it was opened (D4): the header's subtitle and which feature row comes first.
    let trigger: PaywallTrigger
    /// What the presenter resumes once Stride Pro is unlocked. Continue dismisses the paywall and
    /// then calls it, in that order, so a presenter that swaps the sheet for the request it
    /// resumes (the shell, D8) ends on that request, and one that passes nothing just closes.
    let onUnlock: () -> Void
    /// What the presenter resumes when the paywall closes itself because the user is entitled
    /// already — an entitlement from elsewhere, or a cold start's late read (`autoDismisses`) —
    /// called after the dismissal, as `onUnlock` is. Nil: it just closes, as before 1.4.2's W4.
    /// The shell passes its resume (D8): Pro pressed ⇧⌘R before the entitlements loaded, the
    /// paywall was latched, and the review it carried was lost when the paywall closed.
    let onEntitled: (() -> Void)?

    /// This paywall's own step, when it has one: a purchase, Ask to Buy, Restore's answer, a
    /// failed purchase, unlocked. Nil follows the store: loading, load failed or ready.
    @State private var action: PaywallPhase?
    /// The card the user tapped; nil keeps the model's default (Yearly).
    @State private var selectedPlanID: String?
    @State private var showError = false
    @State private var errorMessage = ""
    /// Restore granted Pro: the unlocked state says so.
    @State private var unlockedByRestore = false
    /// The probe's answer (`barFitProbe`): the bar fits in `barShareLimit` of the height.
    @State private var barFits = true
    /// This appearance's `preparePaywall()` returned: its load, or its eligibility re-read. Until
    /// then the paywall is loading, so neither a load error left by an earlier, cancelled load nor
    /// an eligibility answer from an earlier appearance is ever drawn.
    @State private var prepared = false
    #if os(macOS)
    /// The pinned bar's measured height, 0 until its first layout (RELEASE-1.5.1.md D8.3): the
    /// scroll content's bottom inset on the Mac (`body`).
    @State private var pinnedBarHeight: CGFloat = 0
    #endif

    #if DEBUG
    /// `-paywallFixture <state>` (D14), or PaywallRenderTests' fixture: the paywall drawn from
    /// pure data, with no StoreKit read, no purchase and no auto-dismiss.
    private let fixture: PaywallFixture?
    #endif

    /// Every presenter passes its trigger (W0); `.settings` is the default only so that a new
    /// presenter compiles before it picks one.
    init(trigger: PaywallTrigger = .settings, onUnlock: @escaping () -> Void = {},
         onEntitled: (() -> Void)? = nil) {
        self.trigger = trigger
        self.onUnlock = onUnlock
        self.onEntitled = onEntitled
        #if DEBUG
        fixture = PaywallFixture(launchValue: StrideDebugLaunchFlags.current.paywallFixture)
        #endif
    }

    #if DEBUG
    /// A fixture's paywall (PaywallRenderTests); nil draws the store, as in the app.
    init(trigger: PaywallTrigger = .settings, fixture: PaywallFixture?, onUnlock: @escaping () -> Void = {},
         onEntitled: (() -> Void)? = nil) {
        self.trigger = trigger
        self.onUnlock = onUnlock
        self.onEntitled = onEntitled
        self.fixture = fixture
    }
    #endif

    // MARK: - What it shows

    /// The plans as values, with the user's selection applied.
    private var model: PaywallModel {
        var model: PaywallModel
        #if DEBUG
        model = fixture?.model ?? store.paywallModel
        #else
        model = store.paywallModel
        #endif
        if let selectedPlanID { model.select(selectedPlanID) }
        return model
    }

    private var isFixture: Bool {
        #if DEBUG
        fixture != nil
        #else
        false
        #endif
    }

    private var phase: PaywallPhase {
        #if DEBUG
        if let fixture {
            if let action { return action }
            // Drawn as a store build reaches it: a restore that finds a purchase unlocks Pro.
            return fixture == .restored ? .unlocked : fixture.phase
        }
        #endif
        // This paywall's own step wins while it is under way or has its own screen: the purchase
        // overlay, Ask to Buy's line, unlocked.
        if let action, !Self.yieldsToEligibilityRead(action) { return action }
        // Loading until this appearance's load or eligibility re-read returns (`prepared`), and
        // while entitlements that just changed have eligibility read again: no stale trial, and
        // the plan area waits for the answer even under Restore's answer or a failed purchase
        // (pre-freeze review B2).
        guard prepared, !store.isCheckingEligibility else { return .loading }
        if let action { return action }
        if !model.plans.isEmpty { return .ready }
        // Between retries `loadError` holds the last attempt's failure while `isLoading` stays
        // true: still loading. Before the first load starts, neither is set: loading too.
        if !store.isLoading, let loadError = store.loadError { return .loadFailed(loadError) }
        return .loading
    }

    /// The steps of this paywall's own that only sit beside the plans — Restore's answer and a
    /// failed purchase — and so give way to `.loading` while eligibility is read again: the plans
    /// and the CTA they show would otherwise be drawn without the answer.
    static func yieldsToEligibilityRead(_ action: PaywallPhase) -> Bool {
        switch action {
        case .restore, .purchaseFailed: return true
        case .loading, .loadFailed, .ready, .purchasing, .pending, .unlocked: return false
        }
    }

    /// This paywall's purchase, or any purchase or restore the store is running: the CTA, Restore
    /// and the close button wait, so two `product.purchase()` calls never overlap and the sheet
    /// cannot close under a purchase.
    private var isBusy: Bool { isPurchaseRunning || store.isRestoring }

    private var isPurchaseRunning: Bool { phase == .purchasing || store.isPurchasing }

    /// The unlocked state says "Purchases restored" when Restore unlocked it.
    private var showsRestoredLine: Bool {
        #if DEBUG
        if fixture == .restored { return true }
        #endif
        return unlockedByRestore
    }

    /// The bar is the end of the scroll content: at accessibility sizes (D4), or where it would
    /// take more than `barShareLimit` of the height (a phone in landscape at a large size).
    private var barInline: Bool { dynamicTypeSize.isAccessibilitySize || !barFits }

    /// The most of the paywall's height the pinned bar may take before it moves into the scroll
    /// content: the plan cards keep the rest.
    static let barShareLimit: CGFloat = 0.45

    /// The paywall's sheet on an iPad (`PaywallSheetSizing`): room for the header, the three
    /// features, all three plan cards and the pinned bar (Ask to Buy's line included) on the
    /// first screen at the default size, about 830 pt of it on iOS 27. The ideal size: on an iPad
    /// Pro 13" with iOS 27 the sheet measured 704 x 1020 pt with it (2026-11-18). PaywallRenderTests
    /// draws the iPad's paywall at this size.
    static let padSheetSize = CGSize(width: 704, height: 1000)

    // MARK: - Colours (release gate 8: 4.5:1 for text, 3:1 for marks)

    /// The app's green: the AccentColor and the palette's Green.
    static let greenHex = "#34C759"

    /// The fill of the paywall's one prominent button (the CTA, Continue, Try Again): the PRO
    /// chip's #23863C (`StatsInsights.proChipFill`), the app's green darkened until its white
    /// label reads 4.62:1, in light and dark alike. The system green the button had read 2.22:1
    /// in light and 2.0:1 in dark (#30D158) under white (gate 8, 2026-11-18).
    static let ctaFill = StatsInsights.proChipFill
    /// The CTA's label on `ctaFill`, as `.borderedProminent` draws it there. The label sets no
    /// colour of its own, so the style's disabled look (a pale fill, a dimmed label) still shows
    /// while a purchase or a restore runs; a white label set on it stayed white on the pale
    /// disabled fill (W13 review).
    static let ctaText = ColorContrast.RGB.white

    /// Restore Purchases and the Terms and Privacy links, as text: the app's green where it
    /// reads at 4.5:1, darkened until it does. #34C759 itself read 2.09:1 on the light bar.
    /// - iOS: on the light card (`Color.readableText`, as TodayCards' link): #217F39, 4.52:1
    ///   there and more on the lighter bar and page.
    /// - macOS: on the Mac's own page (`macLinkRGB`), darker than the iOS card in light mode:
    ///   #217F39 read 4.27:1 on macOS 14's window background (W13 review).
    static func linkColor(in scheme: ColorScheme) -> Color {
        #if os(macOS)
        macLinkRGB(in: scheme).color
        #else
        Color.readableText(hex: greenHex, in: scheme)
        #endif
    }

    /// The Mac page the links sit on, at its darkest in light mode and lightest in dark mode:
    /// `NSColor.windowBackgroundColor` on macOS 14 and 15 (#ECECEC, #323232). macOS 26 and later
    /// resolve it to #FFFFFF and #1E1E1E (measured 2026-11-18), which only raise the contrast;
    /// the bar's material is drawn over the same page.
    static let macLightPage = ColorContrast.macLightPage
    static let macDarkPage = ColorContrast.RGB(0x323232)

    /// The links' colour on the Mac: the app's green darkened on `macLightPage` to 4.6:1, a margin
    /// for the bar's material and 8-bit rounding (#207936, 4.62:1 there, 5.46:1 on white);
    /// unchanged on `macDarkPage` (5.78:1). Not `#if os(macOS)`, so the iOS-hosted tests check it.
    static func macLinkRGB(in scheme: ColorScheme) -> ColorContrast.RGB {
        ColorContrast.readable(ColorContrast.RGB(hex: greenHex) ?? .fallback,
                               on: scheme == .dark ? macDarkPage : macLightPage,
                               minimum: ColorContrast.textMinimum + 0.1)
    }

    /// The selected plan's ring and check, a mark: the app's green where it reaches 3:1 on the
    /// card, darkened on the light card until it does (#34C759 was 1.99:1 on #F2F2F7). Aimed at
    /// 3.1 so that it still clears 3:1 once drawn in 8 bits per channel: #299E47, 3.10:1 on the
    /// light card and 3.46:1 on the white page (aimed at 3.0 it rounded to 2.99, as the PRO chip
    /// did, StatsInsights.proChipFill). Unchanged on the dark card (7.66:1).
    static func selectionMark(in scheme: ColorScheme) -> ColorContrast.RGB {
        ColorContrast.readable(ColorContrast.RGB(hex: greenHex) ?? .fallback,
                               on: scheme == .dark ? ColorContrast.darkCard : ColorContrast.lightCard,
                               minimum: ColorContrast.markMinimum + 0.1)
    }

    /// The anchor the inline bar's Restore answer scrolls to (accessibility sizes).
    static let restoreAnswerAnchor = "paywall.restoreAnswerAnchor"

    /// Restore's answer while it is drawn beside the plans; nil otherwise, and for a cancel,
    /// which says nothing.
    private var shownRestoreOutcome: RestoreOutcome? {
        guard case .restore(let outcome) = phase, outcome != .cancelled else { return nil }
        return outcome
    }

    /// What VoiceOver hears when Restore answers: the line the bar shows. `Announcement` takes a
    /// verbatim String, so each is localized here (as LoginView's).
    static func restoreAnnouncement(_ outcome: RestoreOutcome) -> String? {
        switch outcome {
        case .restored: return appLocalized("Purchases restored")
        case .nothingFound: return appLocalized("No purchases found for this Apple ID")
        case .failed: return appLocalized("Couldn't reach the App Store")
        case .cancelled: return nil
        }
    }

    // MARK: - Body

    var body: some View {
        navigationContainer {
            GeometryReader { geometry in
                page
                    #if os(macOS)
                    // D8.3: in the Mac sheet the Lifetime card sat under the pinned bar's top edge
                    // at the minimum width (1.5.0's gate 5 captures, en, es and ja). The bar is laid
                    // over the page here, and the scroll content (and its scroll bar) end its
                    // measured height above the bottom, so the end of the scroll — the last plan,
                    // then the legal lines — always scrolls clear of the bar, whether or not the
                    // Mac's ScrollView honours a safe-area inset. iOS keeps its `safeAreaInset`.
                    .contentMargins(.bottom, barInline ? 0 : pinnedBarHeight, for: .scrollContent)
                    .contentMargins(.bottom, barInline ? 0 : pinnedBarHeight, for: .scrollIndicators)
                    .overlay(alignment: .bottom) {
                        if !barInline {
                            bar(.pinned)
                                .onGeometryChange(for: CGFloat.self) { proxy in
                                    proxy.size.height
                                } action: { height in
                                    pinnedBarHeight = height
                                }
                        }
                    }
                    #else
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !barInline { bar(.pinned) }
                    }
                    #endif
                    .background(alignment: .bottom) {
                        if !dynamicTypeSize.isAccessibilitySize {
                            barFitProbe(height: geometry.size.height * Self.barShareLimit)
                        }
                    }
            }
            .background(Color.appBackground)
            .navigationTitle("")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
            }
            #else
            // The Mac: in the page's corner, not a `.cancellationAction`, which a Mac sheet puts
            // in a bottom bar of its own (~63 pt holding only this button) under the pinned bar
            // (see `navigationContainer`). Esc still presses it.
            .overlay(alignment: .topTrailing) {
                closeButton
                    .buttonStyle(.borderless)
                    .font(.title2)
                    .keyboardShortcut(.cancelAction)
                    .padding(14)
            }
            #endif
            // A swipe down waits for a purchase as well; unlocked, the sheet closes as any other.
            .interactiveDismissDisabled(isPurchaseRunning)
            .task {
                if isFixture {
                    showFixtureAlert()
                    return
                }
                // Entitled already when it appears: the entitlement landed between the press and
                // the sheet, which no `onChange` below will ever see, or a Pro user opened it from
                // where it is always offered (onboarding's "What's in Stride Pro" after a
                // reinstall). There is nothing to sell: close, and resume what the presenter
                // carried (`onEntitled`, the shell's, D8), as an entitlement from elsewhere does.
                // Until the pre-freeze review (B4) a presenter without `onEntitled` kept it open,
                // selling a Lifetime owner a subscription, and a cancel there read "Stride Pro is
                // unlocked".
                if store.isPro {
                    dismiss()
                    onEntitled?()
                    return
                }
                await store.preparePaywall()
                prepared = true
                await store.refreshPurchasedProducts()
            }
            .onChange(of: store.isPro) { _, isPro in
                guard isPro, !isFixture else { return }
                switch Self.entitlementArrived(phase: phase, isPurchasing: store.isPurchasing,
                                               isRestoring: store.isRestoring) {
                case .unlockInPlace:
                    // The Ask to Buy this paywall started was approved while it stayed open.
                    action = .unlocked
                case .closeAndResume:
                    // A Lifetime owner can land here from a feature that was still locked on a
                    // cold start, or Pro arrives from another device: stop selling what they own,
                    // and resume what the presenter opened this for (`onEntitled`, nil: just close).
                    dismiss()
                    onEntitled?()
                case .stay:
                    break
                }
            }
            .alert("Purchase Error", isPresented: $showError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .overlay {
                if phase == .purchasing {
                    Color.black.opacity(0.3)
                        .ignoresSafeArea()
                    ProgressView("Processing...")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        #if os(iOS)
        .modifier(PaywallSheetSizing())
        #endif
        #if os(macOS)
        // A ScrollView has no ideal height, and a Mac sheet sized to it is a sliver. Here, not at
        // the call sites: Stats, Weekly Review's menu item, New Habit's groups and Settings all
        // present it (sheet audit, 2026-10-22). minHeight 520, as History's and New Habit's
        // (2026-11-09): at a hard 620 History's sheet was taller than a minimum-size (700-pt)
        // main window below its title bar, its Done bar half off the bottom edge; a larger window
        // lets the sheet grow (min, not fixed).
        //
        // idealHeight 634: the whole sheet, which has no title bar or bottom bar of its own any
        // more (`navigationContainer`, the close button's overlay), as tall as 1.4.2's was with
        // both at the default window size (570 + its ~63-pt bottom bar). Below the ideal the
        // sheet gives way to its window: in a 700-pt window it measured 628 pt, 20 pt inside
        // (2026-11-27; 1.4.2's measured 608). There the header, the three features and their
        // spacing end Yearly's card (~90 pt with its badges and subtitle) at ~430 pt, and the
        // pinned bar starts at ~497 with Ask to Buy's or Restore's line (~520 without), so the
        // card is whole on the first screen in every state, in English and Japanese. With 1.4.2's
        // band and bottom bar the bar started at ~414 and covered it. Gate 10 measures both: the
        // sheet inside a 700-pt window, and the cards on the first screen.
        .frame(minWidth: 460, idealWidth: 520, minHeight: 520, idealHeight: 634)
        #endif
    }

    /// iOS: a NavigationStack, for the inline bar that holds the close button.
    /// macOS: none. In a Mac sheet a NavigationStack adds a title bar of its own, and with the
    /// paywall's empty title that was a blank ~48-pt band over the crown. With the bottom bar the
    /// close button had, it took ~111 pt of the 608 a sheet gets in a minimum-size (700-pt)
    /// window, so at that size the pinned bar covered the Yearly card's price (gate 10, 1.4.2;
    /// X4 and V6 of 1.5.0).
    @ViewBuilder
    private func navigationContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(macOS)
        content()
        #else
        NavigationStack(root: content)
        #endif
    }

    /// Closes the paywall: the iOS bar's `.cancellationAction`, the Mac page's corner.
    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        // Not while a purchase runs: the sheet would close under it (Esc on the Mac presses this
        // button, so it waits too).
        .disabled(isPurchaseRunning)
    }

    /// The scrolling page: header, features, plans (or a state), Restore, and the legal lines.
    private var page: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    header
                    features
                    switch phase {
                    case .loading:
                        ProgressView()
                            .padding()
                    case .loadFailed:
                        loadFailed
                    case .unlocked:
                        unlocked
                    case .ready, .purchasing, .pending, .restore, .purchaseFailed:
                        plans
                    }
                    if barInline { bar(.inline) }
                    if phase != .unlocked { legal }
                }
                .padding(.bottom, 20)
            }
            // Restore's answer is in the bar. Pinned, it is on screen already; inline (accessibility
            // sizes) it is the end of the scroll, so the page goes to it. Before W13 it appeared
            // under the pinned bar, off screen, and a tap on Restore seemed to do nothing
            // (gate 8, 2026-11-18). On a new answer (a repeat of the last one is new too: a
            // restore clears the answer when it starts), and should the bar move into the scroll
            // under one; the probe reserves the answer's line, so an answer never moves it itself.
            .onChange(of: shownRestoreOutcome) { _, outcome in
                if outcome != nil { revealRestoreAnswer(proxy) }
            }
            .onChange(of: barInline) { _, inline in
                if inline, shownRestoreOutcome != nil { revealRestoreAnswer(proxy) }
            }
            #if DEBUG
            .task { await scrollToLaunchAnchor(proxy) }
            #endif
        }
        // VoiceOver hears each answer once, when Restore gives it, wherever the bar is: a restore
        // clears the last answer when it starts, so the same answer twice is two changes.
        .onChange(of: action) { _, action in
            guard case .restore(let outcome) = action, let line = Self.restoreAnnouncement(outcome) else { return }
            AccessibilityNotification.Announcement(line).post()
        }
    }

    /// Scrolls the inline bar's Restore answer into view, after the layout pass that draws it
    /// (a `scrollTo` before the target has a frame does nothing). Pinned, it is on screen.
    private func revealRestoreAnswer(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            guard barInline, shownRestoreOutcome != nil else { return }
            withAnimation { proxy.scrollTo(Self.restoreAnswerAnchor, anchor: .bottom) }
        }
    }

    // MARK: - Header and features

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "crown.fill")
                .scaledSystemFont(size: 56, relativeTo: .largeTitle)
                .foregroundStyle(.yellow.gradient)
                .accessibilityHidden(true)
                // Decoration: uncapped it pushes the feature list off the first
                // screen at the largest sizes.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)

            Text("Stride Pro")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)

            triggerSubtitle
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("paywall.subtitle")
        }
        .padding(.top, 20)
        .padding(.horizontal, 24)
    }

    /// The header's subtitle, by why the paywall opened (D4). LocalizationSourceScanTests pins
    /// these with D11's claims: W12 changes them in the same commit as the rest.
    @ViewBuilder
    private var triggerSubtitle: some View {
        switch trigger {
        case .analytics: Text("See what's changing, not just where you are")
        case .weeklyReview, .today: Text("Look back at any week")
        case .groups: Text("Create groups and see an Overview of each")
        case .settings, .onboarding: Text("Almost everything is free. Pro adds three things.")
        case .lapsed: Text("Welcome back")
        }
    }

    /// D11's three things, in D11's order: the case order is the source order of the rows below.
    enum ProFeature: CaseIterable {
        case habitGroups, advancedAnalytics, weeklyReview
    }

    /// The trigger's row first, the other two in D11's order; no lead for Settings, onboarding
    /// and the lapsed row.
    static func featureOrder(for trigger: PaywallTrigger) -> [ProFeature] {
        let lead: ProFeature?
        switch trigger {
        case .groups: lead = .habitGroups
        case .analytics: lead = .advancedAnalytics
        case .weeklyReview, .today: lead = .weeklyReview
        case .settings, .onboarding, .lapsed: lead = nil
        }
        guard let lead else { return ProFeature.allCases }
        return [lead] + ProFeature.allCases.filter { $0 != lead }
    }

    // Features: exactly what Pro is (RELEASE-1.4.1.md D11), the same three things as Settings'
    // upsell and the store's STRIDE PRO block, and the same Advanced Analytics sentence as
    // Statistics' locked card. "Your top 5 streaks", never "your best streaks": the free detail
    // card keeps its Best Streak tile. Everything else — habits, reminders, widgets, sync,
    // measurable and flexible habits, the Strength tile, History — is free.
    // LocalizationSourceScanTests.testProClaimsNameExactlyD11sSet pins the rows: each literal is
    // written once, in D11's order; the trigger only permutes them at run time.
    private var features: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Self.featureOrder(for: trigger), id: \.self) { feature in
                switch feature {
                case .habitGroups:
                    ProFeatureRow(icon: "folder.fill", color: .blue, title: "Habit Groups", subtitle: "Create groups and see an Overview of each in Statistics")
                case .advancedAnalytics:
                    ProFeatureRow(icon: "chart.line.uptrend.xyaxis", color: .green, title: "Advanced Analytics", subtitle: "Insights, the 8-week trend, the strength chart, your top 5 streaks and an Overview of all your habits")
                case .weeklyReview:
                    ProFeatureRow(icon: "calendar.badge.clock", color: .orange, title: "Weekly Review", subtitle: "Any week at a glance: what improved, what is at risk and your notes, plus a Monday notification if you want one")
                }
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Plans

    private var plans: some View {
        let model = self.model
        return VStack(spacing: 12) {
            ForEach(model.plans) { plan in
                planCard(plan, isSelected: plan.id == model.selectedPlanID)
            }
        }
        .padding(.horizontal, 24)
        .paywallAnchor("plans")
    }

    /// One card. Lifetime keeps its title and subtitle but no badge and no highlight of its own:
    /// the highlight is the selection's.
    @ViewBuilder
    private func planCard(_ plan: PaywallModel.Plan, isSelected: Bool) -> some View {
        let select = { selectedPlanID = plan.id }
        switch plan.kind {
        case .yearly:
            PricingCard(title: "Yearly", price: plan.displayPrice + appLocalized("/yr"),
                        perMonth: perMonthPrice(plan), badge: savingsBadge(plan), trialBadge: trialBadge(plan),
                        subtitle: "Billed annually", isSelected: isSelected, action: select)
        case .monthly:
            PricingCard(title: "Monthly", price: plan.displayPrice + appLocalized("/mo"),
                        isSelected: isSelected, action: select)
        case .lifetime:
            PricingCard(title: "Lifetime", price: plan.displayPrice,
                        subtitle: "One-time purchase — yours forever", isSelected: isSelected, action: select)
        }
    }

    /// "SAVE 44%": typed as a LocalizedStringKey here, so the runtime key is "SAVE %lld%%" —
    /// never a pre-formatted String.
    private func savingsBadge(_ plan: PaywallModel.Plan) -> LocalizedStringKey? {
        guard let percent = plan.savingsPercent else { return nil }
        return "SAVE \(percent)%"
    }

    /// "7-day free trial", only when the model states the trial (eligible, a free-trial offer,
    /// not Pro). The day count comes from the offer, through the stringsdict.
    private func trialBadge(_ plan: PaywallModel.Plan) -> LocalizedStringKey? {
        guard let days = plan.trialDays else { return nil }
        return "\(days)-day free trial"
    }

    /// Yearly's price / 12, rounded up by the model, formatted as the product's own price
    /// (`priceFormatStyle`); a fixture formats it for the US storefront its prices stand in for.
    private func perMonthPrice(_ plan: PaywallModel.Plan) -> String? {
        guard let amount = plan.perMonthPrice else { return nil }
        #if DEBUG
        if isFixture {
            return amount.formatted(.currency(code: plan.currencyCode).locale(Locale(identifier: "en_US")))
        }
        #endif
        return store.formattedPrice(amount, productID: plan.id)
    }

    // MARK: - Restore

    /// Restore Purchases, beside the Terms and Privacy links in the bar (W13). In the scroll it sat
    /// wherever the plans ended: half under the pinned bar on a 6.9" iPhone, its label cut in
    /// Japanese and Korean, and its answer below the bar, off screen.
    private func restoreButton(_ id: String) -> some View {
        Button("Restore Purchases", action: restorePurchases)
            .buttonStyle(.borderless)
            // Secondary while it waits: an explicit green stays green when disabled (W13 review).
            .foregroundStyle(isBusy ? AnyShapeStyle(.secondary) : AnyShapeStyle(Self.linkColor(in: colorScheme)))
            .disabled(isBusy)
            .accessibilityIdentifier("\(id).restore")
    }

    /// Room for Restore's longest answer in this language: the three, one over another (the probe).
    private var restoreAnswerReserve: some View {
        ZStack {
            restoreAnswer(.restored)
            restoreAnswer(.nothingFound)
            restoreAnswer(.failed)
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Restore's answer, inline (D6). A cancelled Apple Account sheet says nothing.
    @ViewBuilder
    private func restoreAnswer(_ outcome: RestoreOutcome) -> some View {
        switch outcome {
        case .restored: Text("Purchases restored")
        case .nothingFound: Text("No purchases found for this Apple ID")
        case .failed: Text("Couldn't reach the App Store")
        case .cancelled: EmptyView()
        }
    }

    // MARK: - States

    /// Both `ProductLoadError` kinds read the same: the raw detail went to Sentry.
    private var loadFailed: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Stride Pro options couldn't load. Check your connection and try again.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                guard !isFixture else { return }
                Task { await store.retryLoadProducts() }
            }
            .buttonStyle(.borderedProminent)
            .tint(Self.ctaFill.color)
            // The state's one action, where `-paywallScrollTo cta` lands (AX5 sweeps).
            .paywallAnchor("cta")
        }
        .padding(.horizontal, 24)
    }

    private var unlocked: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.largeTitle)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Stride Pro is unlocked")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            if showsRestoredLine {
                Text("Purchases restored")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
    }

    // MARK: - The bar

    enum BarPlacement {
        /// Pinned to the bottom (`safeAreaInset`).
        case pinned
        /// The end of the scroll content.
        case inline
        /// The invisible copy `barFitProbe` measures.
        case probe

        /// The accessibility identifiers' prefix, for the hosted render tests and the sweeps.
        var identifierPrefix: String {
            switch self {
            case .pinned: return "paywall.bar"
            case .inline: return "paywall.scroll"
            case .probe: return "paywall.probe"
            }
        }
    }

    /// The CTA, the selected plan's terms right under it, and the Terms and Privacy links; while
    /// Ask to Buy waits, its line above the CTA. Unlocked, it holds Continue alone.
    /// The space between the bar's top edge (its divider, pinned) and its first line.
    static let barTopPadding: CGFloat = 12

    @ViewBuilder
    private func bar(_ placement: BarPlacement) -> some View {
        let model = self.model
        let phase = self.phase
        let id = placement.identifierPrefix
        VStack(spacing: 10) {
            if phase == .unlocked {
                Button {
                    dismiss()
                    onUnlock()
                } label: {
                    Text("Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Self.ctaFill.color)
                .controlSize(.large)
                .accessibilityIdentifier("\(id).continue")
                .paywallAnchor(placement == .inline ? "cta" : nil)
            } else {
                if phase == .pending {
                    Text("Waiting for approval. Stride Pro unlocks when it's approved.")
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("\(id).pending")
                }
                // Only beside the plans (B1): while loading, the model's products can be loaded
                // with an eligibility answer that is being read again.
                if phase.showsPlans, let plan = model.selectedPlan, let cta = model.cta, let terms = model.terms {
                    Button(action: buySelectedPlan) {
                        ctaLabel(cta)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Self.ctaFill.color)
                    .controlSize(.large)
                    .disabled(isBusy)
                    .accessibilityIdentifier("\(id).cta")
                    .paywallAnchor(placement == .inline ? "cta" : nil)

                    termsText(terms, price: plan.displayPrice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(id).terms")
                        .paywallAnchor(placement == .inline ? "terms" : nil)
                }
                links(id, showsRestore: phase.showsPlans)
                if placement == .probe {
                    // Where Restore is offered, the probe always holds its tallest answer, so the
                    // bar's place (pinned, or the end of the scroll) never depends on whether an
                    // answer is showing: an answer that tipped it over `barShareLimit` moved the bar
                    // into the scroll under the answer just revealed (W13 review).
                    if phase.showsPlans { restoreAnswerReserve }
                } else if let outcome = shownRestoreOutcome {
                    restoreAnswer(outcome)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("\(id).restoreAnswer")
                        .modifier(ScrollAnchor(name: placement == .inline ? Self.restoreAnswerAnchor : nil))
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, Self.barTopPadding)
        .padding(.bottom, placement == .pinned ? 8 : 0)
        .frame(maxWidth: .infinity)
        .background {
            if placement == .pinned {
                Rectangle()
                    .fill(.bar)
                    .overlay(alignment: .top) { Divider() }
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    @ViewBuilder
    private func ctaLabel(_ cta: PaywallModel.CTA) -> some View {
        switch cta {
        case .startTrial(let days): Text("Start \(days)-day free trial")
        case .subscribe: Text("Subscribe")
        case .buyLifetime: Text("Buy Lifetime")
        }
    }

    /// The selected plan's terms (D4); `price` is its billed price as the App Store formats it.
    @ViewBuilder
    private func termsText(_ terms: PaywallModel.Terms, price: String) -> some View {
        switch terms {
        case .trial(let days):
            Text("Free for \(days) days, then \(price)/year. Renews automatically unless cancelled at least 24 hours before the trial ends.")
        case .renewsYearly:
            Text("\(price)/year. Renews automatically unless cancelled at least 24 hours before the end of the period.")
        case .renewsMonthly:
            Text("\(price)/month. Renews automatically unless cancelled at least 24 hours before the end of the period.")
        case .oneTime:
            Text("One payment of \(price). No subscription.")
        }
    }

    static let termsOfUseURL = URL(string: "https://jasonyeyuhe.github.io/stride-site/terms")!
    static let privacyPolicyURL = URL(string: "https://jasonyeyuhe.github.io/stride-site/privacy")!

    /// Restore Purchases (beside the plans), Terms of Use and Privacy Policy: on one line where
    /// they fit, else Restore above the two links, else one above the other.
    private func links(_ id: String, showsRestore: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                if showsRestore { restoreButton(id) }
                termsLink(id)
                privacyLink(id)
            }
            VStack(spacing: 8) {
                if showsRestore { restoreButton(id) }
                HStack(spacing: 16) { termsLink(id); privacyLink(id) }
            }
            VStack(spacing: 8) {
                if showsRestore { restoreButton(id) }
                termsLink(id)
                privacyLink(id)
            }
        }
        .font(.caption)
    }

    private func termsLink(_ id: String) -> some View {
        Link("Terms of Use", destination: Self.termsOfUseURL)
            .foregroundStyle(Self.linkColor(in: colorScheme))
            .accessibilityIdentifier("\(id).termsOfUse")
    }

    private func privacyLink(_ id: String) -> some View {
        Link("Privacy Policy", destination: Self.privacyPolicyURL)
            .foregroundStyle(Self.linkColor(in: colorScheme))
            .accessibilityIdentifier("\(id).privacyPolicy")
    }

    /// Whether the bar fits in `barShareLimit` of the height: a `ViewThatFits` given exactly that
    /// height, over an invisible copy of the bar, answers by which child appears. Measured apart
    /// from where the bar is drawn, so moving it never changes the answer.
    private func barFitProbe(height: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            bar(.probe)
                .onAppear { barFits = true }
            Color.clear
                .onAppear { barFits = false }
        }
        .frame(height: max(0, height), alignment: .bottom)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Legal

    /// The legal lines (D4): how billing works, and the trial clause, which is true with or
    /// without an offer (D16's words), so it shows whether or not a trial is stated.
    private var legal: some View {
        VStack(spacing: 4) {
            Text("Payment will be charged to your Apple ID account. The Monthly and Yearly plans auto-renew unless cancelled at least 24 hours before the end of the period; Lifetime is a one-time purchase.")
            Text("If a free trial is offered, you are charged when it ends unless you cancel at least 24 hours before it ends. Any unused part of a trial ends when you subscribe.")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall.legal")
    }

    // MARK: - Actions

    /// D4's dismissal rule: an entitlement closes the paywall only when it arrives from
    /// elsewhere, never during this paywall's own purchase or restore, and never once it has
    /// something to say about them (pending, restore's answer stays readable until then, unlocked).
    static func autoDismisses(phase: PaywallPhase, isPurchasing: Bool, isRestoring: Bool) -> Bool {
        guard !isPurchasing, !isRestoring else { return false }
        switch phase {
        case .loading, .loadFailed, .ready, .restore, .purchaseFailed: return true
        case .purchasing, .pending, .unlocked: return false
        }
    }

    /// What an entitlement that arrives while the paywall is open does.
    enum EntitlementResponse: Equatable {
        /// Ask to Buy approved while pending: "Stride Pro is unlocked", with Continue.
        case unlockInPlace
        /// From elsewhere (`autoDismisses`): the paywall closes, then `onEntitled` runs.
        case closeAndResume
        /// This paywall's own purchase or restore answers it (`settled`), or it is unlocked.
        case stay
    }

    /// The `onChange(of: isPro)` rule: pending unlocks in place; otherwise D4's dismissal rule.
    static func entitlementArrived(phase: PaywallPhase, isPurchasing: Bool, isRestoring: Bool) -> EntitlementResponse {
        if phase == .pending { return .unlockInPlace }
        return autoDismisses(phase: phase, isPurchasing: isPurchasing, isRestoring: isRestoring) ? .closeAndResume : .stay
    }

    /// Where this paywall's own purchase or restore leaves it. Its auto-dismiss was skipped while
    /// it ran, so an entitlement that arrived meanwhile — from elsewhere, or the pending purchase
    /// approved — is never re-checked by `onChange`: whatever the outcome, Pro now unlocks, and
    /// Continue and `onUnlock` still run.
    ///
    /// Only for an entitlement that arrived during the action (`wasPro` false: not Pro when it
    /// started). A user already Pro whose purchase was cancelled or failed was told "Stride Pro is
    /// unlocked" as if that purchase had done it (pre-freeze review B4).
    static func settled(_ next: PaywallPhase?, isPro: Bool, wasPro: Bool) -> PaywallPhase? {
        isPro && !wasPro ? .unlocked : next
    }

    private func buySelectedPlan() {
        // Never two purchases at once, nor a purchase beside a restore (the CTA is disabled too).
        guard !isFixture, !isBusy, phase.showsPlans, let plan = model.selectedPlan,
              let product = store.products.first(where: { $0.id == plan.id }) else { return }
        let wasPro = store.isPro
        action = .purchasing
        Task {
            do {
                switch try await store.purchase(product) {
                case .purchased: action = .unlocked
                case .pending: action = Self.settled(.pending, isPro: store.isPro, wasPro: wasPro)
                case .cancelled, .failedVerification: action = Self.settled(nil, isPro: store.isPro, wasPro: wasPro)
                }
            } catch {
                action = Self.settled(nil, isPro: store.isPro, wasPro: wasPro)
                // A cancel StoreKit threw rather than returned goes back to the plans in silence.
                guard action == nil, !StoreService.isCancel(error) else { return }
                errorMessage = Self.purchaseErrorMessage(error)
                showError = true
            }
        }
    }

    /// The alert's line for a failed purchase: the error's own description, except that on the
    /// Mac the verification failure says "click Restore Purchases" (RELEASE-1.5.1.md D8.4: a Mac
    /// has no tap). `StoreError.errorDescription` is shared with iOS and is nonisolated, so it
    /// cannot read the picked language; the Mac line here can, and does.
    @MainActor
    static func purchaseErrorMessage(_ error: Error) -> String {
        #if os(macOS)
        if case StoreError.failedVerification = error {
            return appLocalized("Stride couldn't verify this purchase on your device. If you were charged, click Restore Purchases — restoring never charges you again.")
        }
        #endif
        return error.localizedDescription
    }

    private func restorePurchases() {
        guard !isFixture, !isBusy else { return }
        let wasPro = store.isPro
        // The last answer goes while this one is fetched, so an answer the same as the last is
        // still seen, announced and (inline) scrolled to (W13 review).
        if case .restore = action { action = nil }
        Task {
            let outcome = await store.restorePurchases()
            // A purchase owns the screen: Restore's answer never overwrites it (its button and
            // the CTA wait for each other, so this is a guard, not a path).
            guard action != .purchasing, !store.isPurchasing else { return }
            // Unlocked by this restore, or by an entitlement that arrived while it ran; never for
            // a user who was Pro already, whose restore is answered as it went (B4).
            if store.isPro, outcome == .restored || !wasPro {
                unlockedByRestore = outcome == .restored
                action = .unlocked
            } else {
                action = outcome == .cancelled ? nil : .restore(outcome)
            }
        }
    }

    /// `purchaseFailed`'s fixture: the alert a failed purchase shows.
    private func showFixtureAlert() {
        #if DEBUG
        guard fixture?.phase == .purchaseFailed else { return }
        errorMessage = Self.purchaseErrorMessage(StoreError.failedVerification(underlying: nil))
        showError = true
        #endif
    }

    #if DEBUG
    /// `-paywallScrollTo cta|terms|plans` (D14) scrolls once, on launch, so scripts/a11y_sweep.sh
    /// can capture what sits below the fold: `simctl` cannot scroll. `cta` and `terms` are in the
    /// scroll content only when the bar is (accessibility sizes); pinned, they need no scroll.
    /// `cta` is each state's one action: the buy button, Continue once unlocked, Try Again after
    /// a failed load.
    private func scrollToLaunchAnchor(_ proxy: ScrollViewProxy) async {
        guard let target = StrideDebugLaunchFlags.current.paywallScrollTo else { return }
        // After the first layout pass (and the sheet's presentation): a scrollTo issued before
        // the target has a frame does nothing, silently.
        try? await Task.sleep(for: .milliseconds(800))
        proxy.scrollTo(target.rawValue, anchor: .top)
    }
    #endif
}

private extension View {
    /// A scroll target for `-paywallScrollTo` (D14). Release builds return the view untouched, so
    /// the anchor cannot change identity or layout there.
    @ViewBuilder
    func paywallAnchor(_ name: String?) -> some View {
        #if DEBUG
        if let name { id(name) } else { self }
        #else
        self
        #endif
    }
}

/// An `id` to scroll to, in every build (Restore's answer, W13); nil leaves the view's identity
/// alone.
private struct ScrollAnchor: ViewModifier {
    let name: String?

    func body(content: Content) -> some View {
        if let name { content.id(name) } else { content }
    }
}

#if os(iOS)
/// The paywall's sheet on an iPad (regular width): `ProPaywallView.padSheetSize`, where iOS 27
/// gave the default sheet about 580 x 660 pt (iPad Pro 13"). There only Yearly was on the first
/// screen, half under the bar; Monthly and Lifetime needed a scroll with nothing hinting they
/// were there (gate 8, 2026-11-18). A `.form` sheet fitted to the content's ideal size, which is
/// set here: `.page` alone filled almost the whole 13" screen, its cards stretched 900 pt wide
/// over an empty half. A smaller iPad, or one in landscape, gets as much of it as its screen has.
/// No effect at compact width, where a sheet takes the screen's width anyway. iOS 17 has no
/// `presentationSizing`; it presents the sheet as it always did.
private struct PaywallSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .frame(idealWidth: ProPaywallView.padSheetSize.width, idealHeight: ProPaywallView.padSheetSize.height)
                .presentationSizing(.form.fitted(horizontal: true, vertical: true))
        } else {
            content
        }
    }
}
#endif

// MARK: - Supporting Views

struct ProFeatureRow: View {
    let icon: String
    let color: Color
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        HStack(spacing: 14) {
            Self.icon(icon, color: color)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        // The icon is decorative; the two lines are one feature.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall.feature")
    }

    /// The row's icon in its tile, capped at AX2 (RELEASE-1.5.1.md D8.1), as the review's strip
    /// is: the cap is applied HERE, outside `ProFeatureIcon`, because a `@ScaledMetric` reads the
    /// size in the environment its view is given, so a cap inside that view's body never reaches
    /// it. Static, so the hosted tests measure exactly what the row draws.
    static func icon(_ name: String, color: Color) -> some View {
        ProFeatureIcon(name: name, color: color)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// A feature's icon in its tinted tile. The tile was a fixed 36 × 36 around a `.title3` glyph that
/// grew with Dynamic Type, so at AX5 `calendar.badge.clock` spilled out of it and touched the text
/// (1.5.0's a11y sweep). The tile now scales with the glyph's own text style: exactly 36 at the
/// default size, so the default layout and the store screenshots do not move.
struct ProFeatureIcon: View {
    let name: String
    let color: Color
    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 36

    var body: some View {
        Image(systemName: name)
            .font(.title3)
            .foregroundStyle(color)
            .frame(width: side, height: side)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: side * 8 / 36))
    }
}

/// One plan: a button that selects it (D4). The billed price is the largest price text; Yearly
/// adds its per-month figure under it, smaller.
struct PricingCard: View {
    let title: LocalizedStringKey
    /// The billed price, "$19.99/yr".
    let price: String
    /// Yearly's price per month, already formatted ("$1.67").
    var perMonth: String? = nil
    var badge: LocalizedStringKey? = nil
    var trialBadge: LocalizedStringKey? = nil
    var subtitle: LocalizedStringKey? = nil
    var isSelected: Bool = false
    let action: () -> Void

    /// The billed price's font, the largest price text on the card (PaywallRenderTests).
    static let billedPriceFont: Font = .title3.bold()
    /// The per-month figure's.
    static let perMonthFont: Font = .caption

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let mark = ProPaywallView.selectionMark(in: colorScheme).color
        return Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? mark : Color.secondary)
                    .accessibilityHidden(true)
                Group {
                    // Title, badges and price side by side left each a third of the card at the
                    // accessibility sizes: "Life/tim/e", "$19.9/9". From AX1 up each gets its own
                    // line; below it the layout is the one the store screenshots show.
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title)
                                .font(.headline)
                            badges
                            subtitleView
                            priceView(alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title)
                                    .font(.headline)
                                badges
                                subtitleView
                            }
                            Spacer(minLength: 8)
                            priceView(alignment: .trailing)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.appSecondaryBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(isSelected ? mark : Color.clear, lineWidth: 2)
                    )
            )
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan")
    }

    private func priceView(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(price)
                .font(Self.billedPriceFont)
            if let perMonth {
                Text("\(perMonth)/month")
                    .font(Self.perMonthFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var badges: some View {
        if badge != nil || trialBadge != nil {
            HStack(spacing: 6) {
                if let trialBadge { badgeView(trialBadge) }
                if let badge { badgeView(badge) }
            }
        }
    }

    private func badgeView(_ badge: LocalizedStringKey) -> some View {
        Text(badge)
            .scaledSystemFont(size: 9, weight: .bold, relativeTo: .caption2)
            // Black on the green fill: white reads at 2.2:1 there (ColorContrast).
            .foregroundStyle(Color.content(onFillHex: "#34C759"))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: "#34C759") ?? .green))
    }

    @ViewBuilder
    private var subtitleView: some View {
        if let subtitle {
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

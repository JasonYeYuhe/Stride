# Stride 1.5.1 — Groups worth paying for, and the Monday review

App ID `6761262334`, bundle `yyh.stride.habittracker`. **Plan dated 2026-12-05.** Every code
citation is at `2e99f1a`, the tip of `release/1.5.0` = tag `v1.5.0`, from which `release/1.5.1` was
cut on 2026-12-05 after 1.5.0 (25) went live on iOS and Mac. The specs this builds on are
RELEASE-1.4.2.md (X1 and X3, `:1215-1243`; D9's notes and share, `:686-713`) and RELEASE-1.5.0.md
(the 1.5.1 sketch, `:411-435`, and the items its progress log handed on). Where this file and those
disagree, this file wins.

- **Branch:** `release/1.5.1`, cut from `2e99f1a`. `main` is at `26ebfdb` (the merge of #13).
- **Version:** **1.5.1 (26)**. project.yml still says 1.5.0 (25); G0 bumps it.
- **Submitted by 2027-02-12** (fixed at 1.5.0's split, P1). Freeze **2027-01-22**.
- **No `@Model` change, no wire change, no server deploy.** The one production write is O18's demo
  group (an ops script, add-only, with the owner's go).
- **Process (unchanged):** no TestFlight and no owner device checks (the agent tests: hosted,
  `scripts/sim_e2e`, the a11y sweep, `scripts/mac_variant`); MANUAL releases; six locales for every
  string; worktree implementers, then review lenses, then an adversarial verify; Gemini only through
  agy on a throwaway `git archive` copy.
- **Release authority is back with the owner.** The 12-02 delegation ended with 1.5.0. ASC writes,
  signing, upload, submission, release and production steps each need the owner's go again (Q7).
  **12-08:** the owner delegated every step that does not need the Mac unlocked (Q7).

## Where things stand on 2026-12-05

- **1.5.0 (25)** is live on iOS and Mac (released 12-05 08:56 JST, approved without questions). PR
  #13 merged, tag `v1.5.0`.
- **Weekly snapshot, 2026-12-05** (`metrics_snapshot.py`, kept in
  `~/Library/Caches/Stride-build/plan-1.5.1/snapshot-2026-12-05.txt`): 8 weeks, 88 devices,
  747 sessions, 100 % crash-free. First downloads 29, re-downloads 3, updates 63. No Pro unit, no
  subscription event, 0 active subscriptions or trials. 1.5.0+25: 5 devices on day one. Written
  reviews: 1. As before, these decide breakage and existence only, never an order of work.
- **M6 (skip days)** keeps its gate: checked at this cut and **not met**. There is still no 426
  floor for old clients (the only 426s are payload-shape refusals, server/routes/sync.js:612-640),
  and the gate needs both the floor and eight quiet weeks.
- **Disk:** about 9 GB free on 12-05 (12 GB in the Trash). No simulator is booted below 30 GB; the
  owner empties the Trash before G7.

## Scope

| X | 1.5.1 scope | Free or Pro |
|---|---|---|
| **X1** Groups worth paying for | Statistics chips: All, then groups, then habits; an Overview card for All and for each group (D1). Today's group header shows "2/3" (D2). New Group as a sheet with a name and a colour, also in Settings; recolour, reorder, a confirmation before delete, a context menu and accessibility actions (D3). O18 | Overview of All: Advanced Analytics. Overview of a group and creating groups: Habit Groups. "2/3", editing, recolouring, reordering and deleting existing groups: free |
| **X3** the Monday review notification (O16) | An opt-in switch in Settings; the permission prompt only on turning it on; Mondays 09:00 local; a tap opens last week's review; removed when Pro lapses; re-titled on a language change (D4) | Pro |
| **X6** the review's notes and share image (moved from 1.5.0, Gemini A8 of 11-27) | Notes of the week from each day's kept record; the heatmap dot means the same thing; share the week as an image, notes off by default (D5, D6) | Pro (inside the review) |
| **X4** carried | The items 1.5.0 handed on (D8), and gate 9 (the owner's Mac checks) | — |

Out of 1.5.1: X5 (P4: "often together", two-column Pro cards, alternate icons, O17's group widget,
offer codes); M6; everything in RELEASE-1.4.2.md's "Out of scope", which still holds (no Swift
Charts, no macOS widgets, nothing free moves behind Pro).

## Spec corrections (the sketches against `2e99f1a`)

| Spec says | Now |
|---|---|
| X1: chips at StatsView.swift:108-129 | :110-131 (`HabitChip` :366). Selection is `ShellState.statsHabitID` (ShellState.swift:51), resolved at StatsView.swift:18-19 |
| X1: Today's group header at TodayView.swift:268-281 | `groupHeader(for:count:)` :643-691; the count is `Text("\(count)")` :663, the habits shown that day; label :676. Sections from `groupedSections` :162-173, drawn :391-436 |
| X1: "one cache read per render" | Two today: OverallStatsCard :269 and the detail :137. D1 makes it one read that feeds both |
| X1: New Group "becomes a small sheet" | It is an alert with a text field (AddHabitView.swift:318-324), `createGroup` :340-356, which takes **the habit's colour** (:344). Settings has a Groups section with rename (alert :721-727) and swipe-to-delete with **no confirmation** (SettingsView.swift:410-440, `deleteGroup` :1258-1272); no colour, no reorder, no New Group |
| X1: "a Mac context menu" | The only `.contextMenu` in the app is on Today's habit row (TodayView.swift:1013) |
| X1: the Pro gate on groups | The only gate is New Group (AddHabitView.swift:521-528, paywall `.groups` :332, continues into the alert :325-330). `ProFeature` (ProPaywallView.swift:492-494) orders paywall rows; it is not a gate |
| X1: a second ProLockedCard breaks the pin | `testProClaimsNameExactlyD11sSet`, LocalizationSourceScanTests.swift:213, requires exactly one call `[["Advanced Analytics", …]]` (:226-227). D1 adds one; the pin changes in D7's commit |
| X1: the rehearsal digest | `name|sortOrder` only (scripts/sync_rehearsal/Harness.swift:335, :364, :379). `colorHex` joins it before the recolour scenario |
| X3: "budget 64 − 3 − 4" | `requestBudget = 64 - 2 - snoozeRoom` (ReminderPlan.swift:55, `snoozeRoom` :49), pinned at 58 by ReminderPlanTests.swift:138-146 and used at :520-532, :546-554, :569, :587. The widget plans with the same constant (StrideWidget.swift:244) |
| X3: "a tap opens last week" | No tap reaches any screen today: `NotificationRouter.route` (Shared/NotificationRouter.swift:64-82) acts on the two habit categories only and returns `.none` otherwise; `NotificationActionHandler.didReceive` (NotificationActionHandler.swift:152-163) returns at :160 and has no `ShellState`. The nearest pattern is `StrideApp.present(_:in:presenting:)` (:523-527) used by `openURL` (:378-390) |
| X3: "removed on lapse" | Nothing reacts to a lapse outside Settings and the paywall (SettingsView.swift:159-161, ProPaywallView.swift:310). `isPro` is `!purchasedProductIDs.isEmpty` (StoreService.swift:49-55), **false at every cold launch** until `refreshPurchasedProducts` (:414-450) finishes (StrideApp.swift:205, :301, :753; `Transaction.updates` :593-602) |
| X3: re-titled on a language change, NotificationService.swift:356-360 | `languageDidChange` :390-394, called from LanguageManager.swift:44-45 |
| X6: the dot "any live record has a note" | HabitStats.swift:76-78, filled at :168, read by `hasNote(on:)` :399-404; on only where `readsNotesAndStamps` (:84) |
| X6: notes open History on the day, `ShellRequest.history` ShellState.swift:145 | `ShellRequest.history(habitID:day:)` is at :278, `.weeklyReview(week:)` at :266 |
| 1.5.0's "iPad AX5 week strip cuts its leftmost day" | It is **Today's** `WeekStripView` (TodayView.swift:695-770; the AX `ScrollView` :713-720 has no inner padding, :732), not the review's |
| 1.5.0's "the paywall's clock badge" | The row's icon, `calendar.badge.clock` (ProPaywallView.swift:526), in `ProFeatureRow`'s fixed 36×36 frame (:1031-1056) |

## Design decisions

**D1 — Statistics: All, groups, habits; one Overview.**
- **Selection.** `ShellState.statsHabitID` (ShellState.swift:51) becomes
  `statsScope: StatsScope` = `.all | .group(UUID) | .habit(UUID)`. Launch anchors, `-openStats`
  and the menu keep working through a `statsHabitID` shim that reads and writes `.habit`. The chip
  row (StatsView.swift:110-131) shows **All**, then each group that has a live member (in
  `sortOrder`, then `id`, D3), with its colour dot, then each habit. With no groups, only All and
  the habits. A group whose last member leaves falls back to All.
- **One read.** `cache.stats(for: habits, today:)` is read once per render (the key from
  `DailyProgress.today`, as Today keys it, not the raw instant: this also closes 1.5.0's "Today tile
  keys the raw instant"). OverallStatsCard and the Overview take that array; the habit detail takes
  its element. StatsPerformanceTests gains "one store fetch per Statistics render".
- **One rate, defined once (review R5).** No "counted 30-day rate" exists today: Statistics' rows
  show `completionRate(days: 30)` (StatsView.swift:538, :279), which counts an open today as missed
  and returns 0 when nothing was due (HabitStats.swift:613-615); the review's sections average
  weekly `countedRate`s (WeeklyReviewMath.swift:326; the weekly rate is HabitStats.swift:650-667,
  WeeklyReviewMath.swift:662-665 is the `mean` helper). G1 adds
  `HabitStats.countedRate(days:)`: the due days of the window that the habit had begun, through
  today if today is done, else through yesterday; `nil` when none was due. The Overview uses only
  this.
- **The Overview** (pure `Shared/OverviewMath.swift`, a view `Views/OverviewCard.swift`), for a
  set of habits (All = every active habit; a group = its active members):
  - **30-day rate:** the mean of the members' non-nil `countedRate(days: 30)`. **Its change** is
    against the 30 days before, over the members that had begun by the first of those 60 days
    (`OverviewMath.hasWholePreviousWindow`) and have both windows; with none, no change is shown. A
    member younger than 60 days therefore never inflates the change: `countedRate` clamps to the
    start day, so a 31-day-old habit had a one-day "previous window" (Gemini N6). The change in
    points is truncated as the percents are, never below a whole point the subtraction only just
    missed (60 % after 40 % reads +20, Gemini N7).
  - **Mean strength** now; **its change** over members at least 30 days old only (`strengthDelta30`
    reports everything a younger habit has gained, HabitScore.swift:62-66).
  - **Members ranked by strength**, highest first, each with **its own `countedRate(days: 30)`**,
    so the Overview's mean is the mean of the numbers printed under it (gate 2 checks exactly that).
    Ties by name, then `id`. A tap selects that habit's chip.
  - **An 8-week combined trend:** the members' mean weekly `countedRate` (the review's rule) for
    each of the last 8 Monday weeks, drawn with the bars the trend card already uses (no Swift
    Charts). A week with no counted member is not drawn.
  - A set with no counted day yet shows one line instead of numbers (a new key, ×6).
  - **One 30-day number in Statistics (Q10, the owner's yes on 12-08):** the free card's "30d Avg"
    is the mean of the habits' non-nil `countedRate(days: 30)`, and the habit detail's "30-Day Rate"
    tile and its share card read `countedRate(days: 30)`; both were `completionRate`. With nothing
    counted yet the card and the tile show "–" (spoken "No rate yet", a new key ×6); the share
    card keeps 0 % there, as before. On All, "30d Avg" is now exactly the Overview's rate.
- **Gates.** All's Overview is Advanced Analytics; a group's Overview is Habit Groups. A free or
  lapsed user who taps a group chip or All sees the free OverallStatsCard and a `ProLockedCard`
  for the Overview (Habit Groups' card for a group, Advanced Analytics' for All) with a blurred
  preview of the real shape and no numbers (O6). The pin becomes two calls (D7).
- **Mac and iPad:** the chips scroll horizontally as today; ⌘1…⌘9 are not added.

**D2 — Today's group header: "2/3", free.**
- Each section's header shows `DailyProgress(of: members' stats, on: selectedKey)` from the render's
  own `Pass.stats` (TodayView.swift:239; no new read): "2/3" when `due > 0`; a checkmark and
  "3/3" in `Color.readableText` green when `isPerfect`; nothing when nothing is due ("Rest day" is
  the card's word, not repeated per section). The member count (:663) goes.
- A **collapsed** group still shows it: that is the point (a folded "Health 2/3").
- VoiceOver: "Health, 2 of 3 done, collapsed". The Ungrouped header shows it too and stays a title,
  not a control (:679-685).
- The parity test of 1.5.0 (D2 there) gains: the section numbers add up to the card's.

**D3 — Managing groups.**
- **One sheet, `Views/GroupEditorSheet.swift`,** for New and Edit: a name (required, trimmed, as
  `createGroup` does today, AddHabitView.swift:341-342; it has no length limit, and the sheet adds
  none) and a
  colour from `HabitColor.all` (ColorExtension.swift:177-193) with the swatch grid AddHabitView
  uses (:161-189). New defaults to the first colour no group uses yet. A sheet, opened by a tap:
  rule 4 holds.
- **New Group** (Pro, Habit Groups): from AddHabitView's picker (replacing the alert; the paywall
  continuation :325-330 now continues into the sheet) and from a **New Group** row in Settings'
  Groups section. Free: the crown and the paywall `.groups`, as today.
- **Edit (free):** Settings' row tap opens the sheet (rename and recolour); the rename alert
  (:721-727) goes. Recolour is `colorHex` plus `touch()`.
- **Reorder (free), one row per move (review R6):** `.onMove` on Settings' Groups section writes
  **only the moved group**, at the midpoint of its new neighbours' `sortOrder` (first: the first's
  − 1000; last: the last's + 1000), plus `touch()`. When two neighbours are closer than 0.001, every
  group is renumbered `index × 1000` once. A move therefore pushes one row and cannot overwrite a
  recolour or rename of another group made on another device. **Every group sort** (SettingsView.
  swift:15, TodayView.swift:12, WeeklyReviewView.swift:17, Statistics' chips) adds `id` as a
  tie-break, so two groups created offline with the same `max + 1` (AddHabitView.swift:343) sort
  the same way on every device.
- **Delete (free), with a confirmation:** "Delete “Health”? Its 3 habits stay, without a group."
  (`confirmationDialog`, destructive). `deleteGroup` (:1258-1272) is unchanged: it ungroups and
  touches each member, deletes, queues the tombstone. A failed save is taken back (pending changes
  saved first, then `rollback()`), as a habit's deletion is: left dirty, the next autosave committed
  the delete with no tombstone and the server sent the group back (Gemini N1).
- **Context menu and actions:** Settings' group row and Today's group header get a context menu
  (Edit…, Delete…) and the same as `accessibilityActions`; Today's header keeps its tap = fold.
  On the Mac this is the right-click menu the 1.4.2 spec asked for.
- **Sync:** no wire change (`wireGroup` sends `colorHex` and `sortOrder`, SyncPushPlanner.swift:
  500-509; the reconciler applies both, SyncReconciler.swift:481-485; the server keeps them,
  sync.js:778-792). The rehearsal adds `colorHex` to its digest and a scenario: recolour and
  reorder on A arrive on B; a delete on A ungroups on B.
- **A dangling `groupId` (review R7).** A pulled group tombstone does not clear members' `groupId`
  (SyncReconciler.swift:1067-1076), and editing such a habit writes the dangling id straight back
  (AddHabitView.swift:294 loads it, :557 saves it; the picker has no tag for it). Every surface shows
  the habit as Ungrouped (TodayView.swift:170, WeeklyReviewMath.swift:322-335), and the server nulls
  it on the habit's next push (sync.js:173). Fixed in 1.5.1: AddHabitView's load maps an id with no
  live group to nil, and `removeGroup`'s tombstone apply clears its members' `groupId` locally
  (without `touch()`: the server already holds them ungrouped). Tests pin both.
- **Whole-row last-write-wins stays.** The wire carries a group as one row (SyncReconciler.swift:
  476-485, sync.js:778-792), so a recolour on B and a rename of **the same group** on A, both
  offline, keep only the later one. No field-level merge without a wire change; the rehearsal
  scenario documents it.

**D4 — The Monday review notification (X3, O16).**
- **The switch:** its own section in Settings, **"Weekly Review"**, after Reminders, with the row
  "Weekly Review on Mondays" and its own footer "Mondays at 9:00. Opens last week's review." Not
  inside the Reminders section, whose rows below the Daily Reminder exist only while it is on
  (SettingsView.swift:270-296) and whose single footer is taken (:300-316) (review R10). Pro. Free
  or lapsed: the row shows the crown and opens the paywall `.weeklyReview`; a purchase continues
  into turning it on. Independent of the Daily Reminder. It reads its state back on appear and
  bounces off on a denied permission, as `refreshReminderSettings` / `handleReminderToggle` do
  (:1300-1314, :1065-1094).
- **Turning it on** calls `ensureReminderPermission` (NotificationService.swift:218-230): the
  system prompt appears on the tap (rule 4's own exception); `.denied` leaves it off and the
  section's footer says notifications are off in Settings.
- **The request:** id `stride.review.weekly`, a repeating `UNCalendarNotificationTrigger` for
  weekday 2, 09:00, no time zone (floating, like every other trigger). Generic text, no numbers:
  "Your Weekly Review is ready" / "See how last week went." Category `stride.review`; `userInfo`
  carries nothing personal.
- **Budget, only while it exists (review R1).** Over budget the planner does not drop a request: it
  turns **every** specific-days habit into a daily trigger (ReminderPlan.swift:420-426). So the
  budget is **58 when there is no review request and 57 when there is**, through `plan`'s existing
  `budget:` parameter; nothing changes for anyone who leaves the switch off. The widget's write
  (StrideWidget.swift:244) reads the same rule from the pending store (it already reads it: the
  review id present → 57). The pins stay at 58 for the default and gain a 57 case. A user whose
  base plan is exactly 58 who turns the switch on gets the existing over-budget fallback, as a
  59th habit would; the switch's footer does not promise otherwise. `isHabitRequest`
  (ReminderPlan.swift:277-280) ignores global ids, and nothing in the app or the widget calls
  `removeAllPendingNotificationRequests` (checked), so neither the prune nor the widget touches it.
- **Knowing Pro (review R4).** `refreshPurchasedProducts` (StoreService.swift:414-450) cannot fail
  today: its loop does not throw and drops unverified entitlements (:606-611), so "none" and "could
  not tell" look the same. It now returns an outcome, `.entitled | .none | .unverified`, and
  publishes a refresh generation (`entitlementsLoaded`). The notification's rule runs after each
  refresh through an injected hook (hosted tests pass a fake center, never the host app's):
  - `.entitled` (or DEBUG `-demoPro`) and switch on and authorized and the store has an unarchived
    habit → add (or keep) the request; a store the rule cannot read counts as having one, so it
    never removes the request;
  - `.none` → remove it; the switch's stored value stays on, so a renewal brings it back;
  - `.unverified` → change nothing. A cancelled entitlements read is `.unverified` too (whole-branch
    review F4): a short read is no answer, and nothing is written, counted or told.
  Never from the cold `isPro == false` before the first refresh.
- **No habit, no request (whole-branch review F3; second round S1, S2).** The habit condition is
  also applied by every full plan pass (`makePlan`, which every save reaches within about 2 s):
  - with the switch on and no unarchived habit, the pass removes the request at once. Removing it
    needs no Pro answer, so a background launch's sync pull that took the last habit removes it
    before any refresh;
  - when the store crosses zero habits either way, the pass runs the rule again with the last
    answer of this process (a refresh's or the switch's, kept when that pass starts, so a re-run
    never outdates a newer answer with an older one). Before the first answer of the process there
    is nothing to re-run with: a cold launch's plan never adds the request, the next refresh does.
- **Language:** `languageDidChange` (:390-394) re-adds it with the new text when it exists.
- **The tap (reviews R2, R3, R9):**
  - `NotificationRouter.route` gains `.weeklyReview(delivered: Date)` for category `stride.review`,
    carrying `response.notification.date`. The week opened is **the week before the delivery
    day's week**, as a day-key `WeekRange.monday` (WeeklyReviewMath.swift:84-89), so last Monday's
    banner tapped a week late opens the week it announced.
  - The handler cannot reach a window, so it hands the route to a main-actor `ShellInbox` that
    holds **one** entry, stamped when received, **valid for 10 seconds**.
  - The **active** window's ContentView observes the inbox (not "on activation"), waits for the
    first `entitlementsLoaded` (at most 5 seconds, still inside the 10), then: Pro → `shell.issue(
    .weeklyReview(week:))`; not Pro → nothing (never the paywall from a notification: rule 4). If a
    sheet is up, `issue` refuses (ShellState.swift:91-97) and the entry is dropped. An expired
    entry is dropped. So nothing ever opens later than the tap.
  - Cold launch from the tap: the inbox is filled before the window exists, the window's observer
    takes it once the refresh lands.
  - **Mac:** a click with no main window open activates the app and the entry expires (no window is
    created for it). With Stride frontmost at 09:00 there is no banner today (no `willPresent`,
    NotificationActionHandler.swift:16); the handler gains `willPresent` returning `.banner` and
    `.list` **for the review category only**, so a frontmost Mac still shows it and every other
    notification behaves as now.
- The switch's value lives in `UserDefaults.standard`: not synced, not in Stride's JSON backup
  (a device backup restores it, which is fine).
- **Never** a badge, a sound beyond the default, or an extra request if the user has no habits;
  the text stays generic so it is never wrong.

**D5 — Notes of the week (X6).**
- **One fetch, grouped here (review R8).** `Shared/WeeklyReviewNotes.swift` takes the week's
  `HabitRecord`s from **one** `FetchDescriptor` with a date-range predicate on the week's seven
  day-keys, keeps those of the review's live habits, and groups them by habit and day itself.
  `HabitCheckIn.liveRecords(of:onDays:)` is not used: it takes a `Habit`, walks all of
  `habit.records` and counts the store per habit (HabitCheckIn.swift:379-388, HabitStats.swift:
  308-325). Ghosts are excluded by the same rule HabitStats uses (HabitStats.swift:14-17).
- **Every live note is shown, the kept record's first.** Two live records on one day can carry
  different notes until a setter merges them (HabitCheckIn.swift:29-36, :213-236). The list shows
  the kept record's note (`outranks`, Habit.swift:330-334) and, under it, any other live note of
  that day that differs, so no note a user wrote is hidden. Identical texts are shown once.
- **The dot is unchanged.** History's dot keeps meaning "a live record that day has a note"
  (HabitStats.swift:76-78, :168, :399-404), which is now exactly the days the review lists. The
  1.5.0 sketch's "align the dot to the kept record" is dropped: it would hide a losing note.
- **The list:** under the breakdown, "Notes" with the day (`HabitCalendar.utc` formatting), the
  habit and the first two lines; a tap dismisses the review and opens History on that day
  (`ShellRequest.history(habitID:day:)`, ShellState.swift:278). Hidden when the week has none.
  Any week, Pro (it is inside the review).
- **Never after today (Gemini N2).** A record keyed after the review's today (made in a zone ahead,
  or synced from one) is not listed: the strip draws that day as future and History's window ends
  today, where it showed today in the header while the note editor wrote the future day. History
  also clamps the day it is opened on to today.
- **Share reads them on the tap** when the page's task has not yet (a tap right after paging), so
  "Include notes" is never missing for a week that has notes (Gemini P6).
- **Performance:** StatsPerformanceTests' review bounds (:209, :254) gain the notes read (their
  comments at :206, :251-252 reserve it); the bound is 5× its first measurement, as the others.

**D6 — Share the week as an image (X6, cut first).**
- A share button in the review's toolbar (‹ › header :234-261 keeps its place). The image is
  rendered **once per week and setting** (and again after a save while the review is open: the
  renderer keys on StatsCache's generation too, second round S4) with `ImageRenderer`, as
  ShareStreakView does (:213-238: scale 2, a fixed 380-pt width, `.environment(\.locale)`, the
  macOS branch), and handed to `ShareLink` with `SharePreview`.
- **Contents:** the week's title, the ring and rate, the change in points, the perfect days, and
  each habit's name, strip and rate, by section. **Notes are off by default**; a toggle in the
  share sheet's preview turns them on. No account, no URL, nothing uploaded.
- At AX sizes the image is still drawn at the default size (it is a picture, not the UI).
- Cut first at the freeze if it is not green.

**D7 — Pro claims (D11 lockstep), one commit.**
- **Habit Groups:** the paywall row (ProPaywallView.swift:497-507) "Organize habits into
  collapsible groups" becomes "Create groups, and see an Overview of each in Statistics" — not
  "their own colour": recolouring an existing group is free (Gemini P2). The locked group card in
  Statistics says the same (D11). AddHabitView's footer "Habit groups are a Stride Pro feature."
  (shown to a lapsed user picking among groups that are free to use) becomes "New groups are a
  Stride Pro feature." in the same commit (×6). **Advanced Analytics** gains "and an Overview of all your habits". **Weekly
  Review** gains "and your notes" (1.5.0's D8 deferred it) and "a Monday reminder if you want one".
- The six STRIDE PRO description blocks, the review notes, the IAP review notes (`iap_copy.py`,
  owner's go) and the test pins (LocalizationSourceScanTests.swift:213-231) change in the same
  commit, in all 6 locales. The wording above is a draft for the owner (Q8).
- **Done 12-08 (b8108ec; Q8 decided under the owner's delegation).** Habit Groups: "Create groups
  and see an Overview of each in Statistics" (the row and the group's locked card); the `.groups`
  paywall subtitle "Create groups and see an Overview of each" (it still said "Organize your
  habits into groups"); Advanced Analytics: "Insights, the 8-week trend, the strength chart, your
  top 5 streaks and an Overview of all your habits"; Weekly Review: "Any week at a glance: what
  improved, what is at risk and your notes, plus a Monday notification if you want one"
  ("notification", not "reminder": the free Reminders are another section); the footer "New
  groups are a Stride Pro feature.". The other five locales are in Shared/*.lproj and the six
  STRIDE PRO blocks in metadata/; ja also fixed 前の30日間比, 30日前比 and 毎週月曜に週間レビューを通知.
  The IAP review notes followed in 14d013a: `PRO_REVIEW_NOTE` (`iap_copy.py`, also `setup_iap.py`'s
  creation note) uses the review notes' Pro sentence; only the ASC write (`iap_copy.py --yes`)
  remains.
- Today's "2/3" and every edit of an existing group are free and are not claimed as Pro anywhere.

**D8 — Carried from 1.5.0 (X4), each with its own small test or capture.**
1. **Paywall row icon at AX5** touches the text: `ProFeatureRow`'s frame (ProPaywallView.swift:
   1031-1056) becomes `@ScaledMetric`, capped at AX2 like the strip.
2. **Today's week strip on iPad at AX5** cuts its leftmost day: inner `.contentMargins(.horizontal)`
   on the AX `ScrollView` (TodayView.swift:713-720, :732), the outer padding (:279) unchanged.
3. **Mac paywall:** the Lifetime row sits under the pinned bar's top edge (ProPaywallView.swift:
   255-265, :535-565, :697-777): the plans' scroll content gets a bottom inset of the bar's
   measured height; a minimum-width capture in en, es and ja proves it.
4. **"Tap" on the Mac:** "…tap Restore Purchases…" (StoreService.swift:34) and "…then tap Try
   Again…" (AppStoreLaunch.swift:183) get Mac keys that say "click" (×6; StoreLaunchTests.swift:129
   follows). VoiceOver hints ("Double tap…") stay: they are VoiceOver's own gesture on iOS and are
   not shown on the Mac.
5. **The 1st-of-month History test** (`testAChangedNoteOverTheCapIsNeverDroppedWithoutAsking`,
   StrideAppTests/HabitHistoryTests.swift) opens History on the 15th of last month and picks the
   14th, so it never crosses a month and CI's UTC 1st no longer takes the retry path. Done in G6
   with fixed days rather than an injected clock: History reads `Date()` only to clamp the day it
   is opened on (Gemini N2), and a past day needs no clock. Its retry helper is gone.
6. **Argon 5–7 of 1.5.0:** the at-risk latch admits a habit added while Today is open; a
   times-per-week habit whose start is in the future reads no "more" words; a Mac Settings window
   re-reads the Daily Reminder when Today's offer turns it on (the service posts a change it
   observes).
7. **Green as text** and **the perfect-day rules** are owner calls (Q4, Q5); nothing changes
   without the answer.

**D9 — DEBUG seams.** `-openStats all|group:<name>` for the sweep; `-reviewNotification` posts the
review request's content into the inbox so the tap path can be driven without waiting for a Monday;
`-shareReview` renders the image to a file for the capture. None reaches a Release build
(`verify_archive.sh` probes the sentinel).

## Data safety (each has a test)

1. **A deleted group loses no habit:** every member is ungrouped and touched, synced, and shown as
   Ungrouped on the other device (rehearsal).
2. **Recolour and reorder sync:** the rehearsal's digest includes `colorHex`; a recolour and a
   reorder on A arrive on B.
3. **A lapsed user keeps every group** and can rename, recolour, reorder and delete them; Today's
   "2/3" stays; only the Overview and New Group show the lock (hosted, Pro off).
4. **The review notification exists only for a confirmed Pro user who switched it on** and has a
   habit, and a cold launch never removes it for want of an answer (ReminderPlan / hosted, with a
   fake store that answers late); only a store with no unarchived habit removes it without one (D4).
5. **Notes, the Overview and the share image write nothing:** row counts and every `updatedAt`
   unchanged (hosted); the share image is never written outside the share sheet.
6. **Upgrade from 1.5.0** keeps every reminder and the evening overlay unchanged while the switch
   is off: `upgrade.sh --reminders` from 1.5.0 (25) sees the same ids, the budget still 58. With the
   switch on and a base plan of exactly 58, the plan is the existing over-budget fallback (a test).
7. **A dangling `groupId` never comes back:** editing a habit whose group was deleted elsewhere
   saves it ungrouped (hosted).

## Workstreams (exclusive files while running; `Shared/*.lproj` belongs to the integrator)

| G | Scope | Files | Tests | Size |
|---|---|---|---|---|
| **G0** scaffold | 1.5.1 (26) in project.yml; baselines (StrideTests in both zones, hosted, a11y); this file; the draft PR into `main` | project.yml, RELEASE-1.5.1.md | baselines recorded | S |
| **G1** pure rules | `OverviewMath`; per-section `DailyProgress`; `WeeklyReviewNotes`; `HabitStats.countedRate(days:)`; the review request in `ReminderPlan` (id, trigger, 57 only while it exists); `NotificationRouter`'s `.weeklyReview(delivered:)` | Shared/OverviewMath.swift (new), Shared/WeeklyReviewNotes.swift (new), Shared/ReminderPlan.swift, Shared/NotificationRouter.swift, Shared/HabitStats.swift, their tests | Overview = its members' cached stats; young members; the 8 weeks; `countedRate` nil and young cases; notes kept first, losing notes shown, ghosts out; budget 58/57 by the review id; router's week from the delivery date | M, first |
| **G2** Statistics | D1: `StatsScope`, chips, one read, the Overview card, the second ProLockedCard | StatsView.swift, Views/OverviewCard.swift (new), ShellState.swift, StatsPerformanceTests | chips order and fallback; one fetch per render; Pro off shows the lock with no numbers; launch anchors still land | M, after G1 |
| **G3** groups and Today | D2 and D3; D8.2 and D8.6 (TodayView) | TodayView.swift, Views/GroupEditorSheet.swift (new), AddHabitView.swift, SettingsView.swift, WeeklyReviewView.swift's group sort (one line, before G5 starts), Shared/SyncReconciler.swift (`removeGroup` clears members), TodayRenderTests, a new GroupEditorTests, SyncReconcileTests | header numbers = card; collapsed shows it; sheet validation; a move writes and touches one row; the `id` tie-break; delete asks and ungroups; a dangling id saves as nil; context menu and actions; lapsed user can edit | M–L, after G1 |
| **G4** the notification | D4 except the Settings row (G3 owns SettingsView: G4 ships `Views/ReviewNotificationRow.swift`, G3 places it) | NotificationService.swift, NotificationActionHandler.swift (`willPresent` for the review only; replaces G1's placeholder `case .weeklyReview: return .ignored` and passes `response.notification.date` to `route`), StrideWidget/Sources/StrideWidget.swift (one line: `budget: ReminderPlan.budget(pendingIdentifiers:)` at :244), StoreService.swift (the refresh outcome and generation, the injected hook), Views/ReviewNotificationRow.swift (new), ContentView.swift, StrideApp.swift (the inbox and `-reviewNotification`), NotificationServiceTests, a new ShellInboxTests | exists iff on + authorized + `.entitled` + an unarchived habit; `.unverified` and the cold launch change nothing; `.none` removes it; renewal restores it; language re-title; the tap waits for the first refresh, opens the delivery's previous week for Pro, nothing for free, nothing after 10 s or with a sheet up | M, after G1 |
| **G5** the review | D5's list and D6; D8.1, D8.3 and D8.4 (ProPaywallView, StoreService string, AppStoreLaunch) | WeeklyReviewView.swift, ProPaywallView.swift, AppStoreLaunch.swift, WeeklyReviewRenderTests, StoreLaunchTests, StatsPerformanceTests (notes bound, after G2 lands) | notes list and tap; share renders once and leaves notes out by default; icon frame scales; Mac bar inset | M, after G1 |
| **G6** verification | DemoData: groups with colours and a Mac-sized set; `-openStats`, `-shareReview`; the a11y sweep's new frames (Statistics All and a group, Today's headers, the editor sheet, the review's notes, at default and AX5); `mac_variant` in 6 locales; the rehearsal's `colorHex` digest and the group scenario; D8.5's clock; O18 rehearsed on a production copy | Shared/DemoData.swift, scripts/a11y_sweep.sh, scripts/mac_variant/*, scripts/sync_rehearsal/*, StrideAppTests/HabitHistoryTests.swift, server/ops/demo-add-group.js (new) | free baselines unchanged; blank-frame check; rehearsal green with the new scenario | M, after G2–G5 |
| **G7** release | D7 lockstep; strings ×6 (integrator); What's New ×6; metadata; review notes; store frames (an Overview frame as the 7th, Q9); progress log | ProPaywallView.swift (claims only, after G5), metadata/, scripts/release.py, docs/review-notes-1.5.1.md, LocalizationSourceScanTests, this file | gates | M |

- **Critical path:** G0 → G1 → G3 (the hot file, TodayView and SettingsView) → G6 → G7. G2, G4 and
  G5 run beside G3 (no shared file; G4's row is placed by G3).
- **Cut order at the 01-22 freeze** (revised 12-08, Gemini P7: D6 and the trend are merged, so
  cutting them saves no time; what is left is verification and store work): Q9's 7th store frame
  (×6 locales × 3 families); then D8.7 / Q4's darker green if its capture is not done; then D6 (the
  share image) only if it fails its gate. X3, D1, D2, D3 and D5 are not cut: they are the
  release.
- **Reviews:** this plan by Gemini via agy on a throwaway copy before G1; a whole-branch review at
  the freeze (two agy models, two lenses each), then Claude lenses: "a number a user can disprove"
  (Overview, "2/3", notes), sync of recolour/reorder/delete, rule 4 and the notification's
  conditions, D11 drift, l10n.
- **Builds and simulators:** one derived-data root per session in
  `~/Library/Caches/Stride-build/`; devices by UDID from the global table with their locks; below
  30 GB free no device is booted.

## Release gates (1.5.1)

1. **Tests:** StrideTests in Tokyo and `TEST_RUNNER_TZ=America/Los_Angeles`; hosted; the server
   suite and `sync_rehearsal.sh` (with the group scenario) green; kit selftest; CI green; xcodegen
   drift clean; the performance bounds hold.
2. **Numbers a user can check:** for the demo-Pro scenario, each Overview's rate is the mean of the
   member rates printed under it, and its changes leave out the members D1 excludes; Today's section numbers add up to the card; the review's notes are
   exactly the kept records' notes (a hosted fixture with a losing note).
3. **The notification end to end** (iOS simulator, `notifications.py` on the pending store): on
   with Pro → `stride.review.weekly` present, weekday 2, 09:00; a cold launch keeps it; a lapse
   (StoreKit test session, subscription expired) removes it; a renewal restores it; the tap
   (`-reviewNotification`) opens last week's review; with Pro off nothing opens; `upgrade.sh
   --reminders` from 1.5.0 (25).
4. **Groups end to end:** create (Pro), recolour, reorder, delete with its confirmation, on iOS and
   the Mac variant; synced to a second simulator through the local server.
5. **Captures:** a11y sweep (default and AX5) on iPhone 17 Pro Max and iPad Pro 13" for D1, D2, D3,
   D5 and D8.1–2; `mac_variant` in 6 locales at full and minimum width (the paywall, D8.3). A review
   lens reads the PNGs.
6. **Rule 4:** nothing opens unasked; the permission prompt only on the switch's tap; a
   notification tap never shows the paywall; no `requestReview` change.
7. **D7:** the pins in 6 locales; ProLockedCard calls exactly two.
8. **l10n:** every new key ×6 with plurals; a back-translation lens on the Overview, header and
   notification strings in ja and ko.
9. **[owner] Mac, carried:** Badges off by hand once; `banner_check.sh`'s app-quit half. Not
   blocking.
10. **Release mechanics:** signing preflight; `verify_archive --exported`; demo account check (the
    owner runs it, or lets the agent run it for that submission).

## Submission checklist (1.5.1)

- [x] Gates 1–8 and 10 green on the final tree.
- [x] `WHATS_NEW_BY_VERSION["1.5.1"]` ×6, then `release.py prepare 1.5.1` (owner's go).
- [x] `push_metadata.py 1.5.1` (D7's description blocks), review notes, IAP notes (owner's go each).
- [x] O18's demo group on production, rehearsed, while no review is open (owner's go).
- [x] Screenshots: the frames that changed (Q9).
- [x] `build-appstore.sh all --upload`. **Never `ship.sh`.**
- [x] `release.py finish 1.5.1 26 --platform IOS` and `--platform MAC_OS` (owner's go).
- [x] After approval: `release.py release 1.5.1`, merge to `main` with `--no-ff`, tag `v1.5.1`.

## Calendar

| Date | Step |
|---|---|
| 12-05 to 12-07 | This plan; its Gemini review; owner Q1–Q9; G0 |
| 12-08 to 12-14 | G1 |
| 12-15 to 2027-01-15 | G2, G3, G4, G5 (late December is slow: Apple's holidays and the owner's) |
| 01-12 to 01-21 | G6 captures and rehearsal; G7 strings |
| **01-22** | Freeze; whole-branch review |
| 01-23 to 02-04 | Fixes; gates 1–10; ASC writes |
| **02-05** | Submit iOS and Mac (fallback **02-12**) |
| Approval | Release, merge, tag; 1.5.2 or M6 decided then |

## Risks

1. **The notification's Pro check races the cold launch.** D4: only an answer (a refresh's
   `.entitled` or `.none`, or the switch) adds or removes it; a full pass applies the last answer
   again when the store crosses zero habits, and removes it with no answer when there is no habit.
   The tap waits for the first refresh (5 s) inside a 10-second window. An unverified or missing
   answer leaves it as it was.
2. **The budget is 57 while the review notification exists.** Over budget, the planner turns every
   specific-days habit into a daily trigger (ReminderPlan.swift:420-426), it never drops one. Only
   a user with a base plan of exactly 58 who turns the switch on meets it; nobody near that count
   is known (the demo has 8).
3. **TodayView.swift and SettingsView.swift are hot files** (G3 alone). G4's row is a separate view.
4. **The Overview is a number a user can disprove.** Its rule is the review's section rule, and
   gate 2 compares it with the rows.
5. **A notification tap can arrive while a sheet is up.** It is dropped (`issue` refuses), never
   queued into a later surprise.
6. **The notes read is a new fetch in the review.** One date-range fetch per week page, and again
   after each save while the page is open (F2), bounded by the performance test; HabitStats is not
   changed.
7. **The freeze sits after the holidays.** Estimates ran 35–50 % low before; the cut order protects
   02-12. If G3 is late, D6 and the trend go first.
8. **Disk.** Nothing simulator-based runs below 30 GB. On 12-08: 28 GB free, 2.7 GB in the Trash,
   so emptying it is not enough: G6 and every hosted run wait until the owner frees space.

## Owner decisions

| # | Question | Recommendation |
|---|---|---|
| Q1 | Scope: X1 + X3 + X6 (notes, share) + the carried list, freeze 01-22, submit 02-05 (fallback 02-12) | Yes |
| Q2 | Gates: Overview of a group = Habit Groups, of All = Advanced Analytics; "2/3" and every edit of existing groups free; New Group stays the only Pro action on groups | Yes |
| Q3 | X3's slot while the switch is on: budget 57 (only then; a base plan of exactly 58 falls back to daily triggers) or the snooze room from 4 to 3 (budget stays 58) | 57 only while on: the snooze room is sized for four habits snoozed at once, which happens |
| Q4 | Green used as text (labels, links, the change chip in green): the darker #23863C in light mode only, the tint and every filled green unchanged; decided on a before/after capture in G6 | Yes, decide on the capture. **Decided 12-08 under the owner's delegation** (adfc019), replacing the #23863C idea: green *text* is `Color.textGreen`: iOS light #217F39 (5.05:1 on white, 4.52:1 on #F2F2F7), Mac light #207936 (4.62:1 on #ECECEC), Increase Contrast #185E2A (7:1 or better on the cards), the system green in dark. Applied per control (`.tint` on fill-free Buttons and Links, `foregroundStyle` on Text), never on a container; Toggles, prominent fills (`filledGreen`), the root tint, toolbars, icons and alerts unchanged. The bordered green-wash buttons (Settings' archived "Restore", the account switch's two exports) became borderless text: no green reaches 4.5:1 on its own wash. Kept for later: Weekly Review's strength chip (text on its own 12 % wash, 4.28:1 on white), as since 1.5.0 |
| Q5 | Perfect days: (a) a check-in on a rest day counts as done and due; (b) a times-per-week habit counts as due until its week is met. Keep both (as Today's card showed it) or change | Keep both |
| Q6 | O18: one demo group ("Health": Morning Run, Stretch, Water) added on production by a new ops script, add-only, rehearsed on a production copy first, while no review is open | Yes, at G6 |
| Q7 | Release authority for 1.5.1: the per-step go as before 12-02, or the same delegation as 1.5.0 from the freeze | **Decided 12-08 (owner): "你把不需要解锁的全做掉 你全权负责".** The agent runs every step that does not need the Mac unlocked, ASC writes through the `.p8` key included (`release.py prepare`, `push_metadata.py`, review and IAP notes, iPhone/iPad screenshots), and decides Q4, Q8 and Q9. Codesign, upload, the Mac sweep and its frames, and so submission, wait for the owner's unlocked screen. O18 on production ran on the owner's go (a38140a) |
| Q8 | D7's three sentences (draft above, revised 12-08: no colour claim) and the AddHabitView footer | Approve or edit at G7. **Decided 12-08 under the owner's delegation:** D7's final wording (D7, b8108ec), with the `.groups` subtitle and "notification" for "reminder" |
| Q9 | Store frames: replace the Weekly Review frame's position 6 with the Overview, or add it as 7th (iPhone allows 10) | Add as the 7th, in all 6 locales. **Decided 12-08 under the owner's delegation: the 7th**, `07_overview` (All's Overview, `-demoPro -openStats all -statsScrollTo overview`) in the sweep's store set and `screenshots.sh`'s frames |
| Q10 | Statistics' per-habit 30-day figure counts an open today as missed and reads 0 % when nothing was due (`completionRate`), unlike the Overview's `countedRate`. **Reopened 12-08 (Gemini P1):** on All, the free card's "30d Avg" (`completionRate`) sits directly above the Overview's "30-Day Rate" (`countedRate`) for the same habits, so before the day's check-ins the two differ on one screen; and a ranked row's rate differs from the detail its tap opens. Leave them, or move "30d Avg" and the rows to `countedRate` in 1.5.1 (a free number changes; every Stats frame and its tests change, and G6 recaptures them anyway) | **Decided 12-08 (owner): move both.** Done in G6 (D1) |

## Review log

**Claude adversarial review (read-only subagent, code at `2e99f1a`, 2026-12-05).** Gemini via agy
could not run: "Individual quota reached", resets about 12-08 09:00 JST. Gemini 4 Neon High and
Gemini 4 Hydrogen High (Argon is no longer offered) reviewed it on 12-08, after G1–G5 (below).

| # | Finding | Verdict | Where it went |
|---|---|---|---|
| R1 | Budget 57 does not drop the 58th request: over budget every specific-days habit turns daily (ReminderPlan.swift:420-426), for everyone | **Accepted, confirmed in code** | D4 Budget (57 only while the review id exists); risk 2; data safety 6 |
| R2 | A cold launch from the tap opens nothing for Pro: the refresh runs in StrideApp's `.task`, nothing says it finished | Accepted | D4 Knowing Pro (refresh generation) and The tap (wait ≤ 5 s) |
| R3 | The inbox has no expiry: the review could open hours later; a frontmost Mac shows no banner | Accepted | D4 The tap (10 s, active window observes; `willPresent` for the review only) |
| R4 | `refreshPurchasedProducts` cannot fail, so "failed refresh changes nothing" was unbuildable; `-demoPro`; hosted tests would hit the real center | **Accepted, confirmed in code** | D4 Knowing Pro (outcome enum, injected hook) |
| R5 | "Counted 30-day rate" does not exist; rows use `completionRate`; young members fake a change; `strengthDelta30` of a young habit is its whole gain | Accepted | D1 One rate and the Overview; gate 2; Q10 |
| R6 | `index × 1000` reorder touches every row and can undo a recolour elsewhere; equal `sortOrder`s sort differently per device | Accepted | D3 Reorder (one row, midpoint; `id` tie-break) |
| R7 | "The next edit clears a dangling groupId" is false (AddHabitView.swift:294, :557) | **Accepted, confirmed in code** | D3 dangling `groupId`; data safety 7 |
| R8 | `liveRecords(of:onDays:)` walks every record of every habit; moving the dot to the kept record hides a losing note | Accepted | D5 (own grouping; every live note shown; dot unchanged) |
| R9 | The week opened should come from the delivery date, not the tap | Accepted | D4 The tap |
| R10 | "Below Morning Motivation" is inside `if reminderEnabled` (SettingsView.swift:270) | **Accepted, confirmed in code** | D4 The switch (own section) |
| — | Citations: `reorderHabits` touches every habit; "UserDefaults not in a backup" | Accepted | D3 no longer cites it as the model; D4 wording |


**Gemini via agy, 2026-12-08, on a `git archive` of `ec39e4d` (G1–G5 merged).** Two lenses:
Gemini 4 Neon High (correctness and data safety against the code, N1–N8) and Gemini 4 Hydrogen
High (product, Pro value, schedule, l10n, P1–P8). Each finding checked against the code by the
integrator before it was taken.

| # | Finding | Verdict | Where it went |
|---|---|---|---|
| N1 | A failed save in a group's delete left the delete and the ungrouped members dirty, with no tombstone queued; the next autosave committed them and the server sent the group back | **Accepted, confirmed in code** (GroupEditorSheet.swift `delete`) | D3 Delete; fixed (pending saved first, `rollback()` on failure) |
| N2 | The review's notes listed a day after today; its tap opened History showing today while the note editor wrote the future day | **Accepted, confirmed in code** | D5 Never after today; `WeeklyReviewNotes.notes(…through:)`, History clamps to today; a StrideTests case |
| N3 | Adding the review request before the replan shrinks the habits to 57 can make 65 pending for a moment | Not taken | The replace already adds before it removes (v2 review, finding 2), so a shrink has the same +1 moment; it needs 4 pending snoozes and a base plan of exactly 58. Risk 2 |
| N4 | (a) a "not wanted" pass that read the list before an earlier add landed returned without removing; (b) the switch's turn-on passes `entitled: true` after the permission prompt | (a) **Accepted**: the removal now runs whenever it is not wanted. (b) Not taken: a lapse during the prompt is removed by the next foreground refresh, and the tap opens nothing for a non-Pro user | NotificationService `applyReviewRule` |
| N5 | A warm tap reads `isPro` from before the foreground refresh | Not taken | A user who lapsed while suspended can open last week's review once; the same refresh removes the request. Waiting on every warm tap would hold a frontmost Mac's click for up to 5 s |
| N6 | `countedRate(…endingDaysAgo: 30)` clamps to the start day, so a 31-day-old habit's one missed first day read as +100 points; the plan's "younger than 60 days never inflates" was not true | **Accepted, confirmed in code** | D1; `OverviewMath.hasWholePreviousWindow`; a StrideTests case |
| N7 | The change in points truncated 0.19999999999999996 to +19 beside 60 % and 40 % | **Accepted** | D1; `OverviewCard.ratePoints`; a hosted case |
| N8 | Data safety 5 had no write check for the Overview and the share image; 4's late-store cold launch has no test | **Accepted** | Both write checks added (hosted); the cold-launch test with a late store goes to G6 |
| P1 | On All, "30d Avg" (`completionRate`) sits above the Overview's "30-Day Rate" (`countedRate`) for the same habits | **Accepted** | Q10 reopened, recommendation now: both to `countedRate` in G6 |
| P2 | D7's draft claims group colour as Pro, but recolouring is free; AddHabitView's footer calls groups Pro to a lapsed user who may use them | **Accepted** (the picker stays: a lapsed user picks among their groups) | D7, Q8 |
| P3 | Pro users land on the first habit, not All | Not taken | The workstream's decision stands (free baselines, the sweep's and store frames' anchors); All is the first chip. 1.5.2 can revisit with data |
| P4 | A tap after a lapse opens nothing; the row does not reread on a Pro change; no opt-in inside the review | Not taken | Rule 4 (a tap never shows the paywall; the app opens on Today); the row rereads whenever Settings shows; an opt-in in the review is new UI, a 1.5.2 candidate |
| P5 | Settings hides Groups when a free user deletes the last one; archived members are ungrouped unnamed | Not taken | 1.5.0's Settings for a free user with no group (progress log, 12-05); the archived members keep their data |
| P6 | Share could open before the notes were read; no "hide habit names" | Partly | The tap reads them first (D5); hiding names is a 1.5.2 candidate |
| P7 | The cut order cuts merged work; disk and store work are the real risk | **Accepted** | Cut order revised; risk 8 with 12-08's numbers |
| P8 | es "Su 1 hábito", zh "每周一推送每周回顾" and "分享本周", ja "週をシェア", ko "주간 공유" and "을(를)" | **Accepted** | es one-form without the number; zh "每周一提醒查看回顾" / "分享这一周"; ja "この週をシェア"; ko "주간 리뷰 공유", "‘%@’ 그룹을 삭제할까요?" |

**Whole-branch review, 2026-12-08, of the branch at `14d013a`** (the freeze's review, run early
under the owner's delegation). Four Claude lenses found nine defects (F1–F9); a skeptic checked
each against the code: 9 confirmed, 0 refuted; all nine fixed in `eda1c61`. **The Gemini half did
not run** (Gemini 4 Neon XHigh and Hydrogen XHigh via agy): Neon's full-diff call timed out at
900 s, then every call hit agy's 429 "Individual quota reached". It is still owed.

| # | Finding | Verdict | Where it went |
|---|---|---|---|
| F1 | The Overview's 30-Day Rate and Statistics' 30d Avg printed a point below the exact mean of whole-percent rows (20 % and 70 % → 44 %): `StatsInsights.percent` truncated with no tolerance | **Confirmed** | Fixed in eda1c61: `percent` truncates with `ratePoints`' 1e-9 (N7); an OverviewMathTests case |
| F2 | The review's notes (and the share image's) were not read again when the store changed while it was open | **Confirmed** | Fixed in eda1c61: the read is keyed on StatsCache's generation too (D5, risk 6); a hosted case |
| F3 | D4's "never a request if the user has no habits" was not implemented | **Confirmed** (blocker) | Fixed in eda1c61: `reviewRequestWanted` gains `hasHabits`, read from the store; a full pass runs the rule again when the store crosses zero habits (D4 No habit, no request); hosted cases, and ReviewNotificationTests' store has a habit |
| F4 | A cancelled entitlements read was reported as `.none` and removed the review request | **Confirmed** | Fixed in eda1c61: a cancelled read is `.unverified`, nothing written (D4 Knowing Pro); a hosted case |
| F5 | Overview ranking: the Strength and 30-Day Rate headers did not sit over their numbers | **Confirmed** | Fixed in eda1c61: each column as wide in the header as in every row, trailing-aligned |
| F6 | Q4: the iOS menu Pickers drew their value in the root tint, #34C759 (2.2:1 on white) | **Confirmed** | Fixed in eda1c61: Frequency, Group and Language `.tint(Color.textGreen)` on iOS |
| F7 | Mac: the Weekly Review switched off while the first permission prompt was up was ignored, then the request added | **Confirmed** | Fixed in eda1c61: allowed while the row reads off turns it off again |
| F8 | A group deleted while the habit editor was open was saved back as a dangling `groupId` | **Confirmed** | Fixed in eda1c61: Save maps the id (data safety 7); a hosted case |
| F9 | Two retired keys left in the five translated catalogs | **Confirmed** | Fixed in eda1c61: both removed, and the equally orphaned "Create"; both pinned as retired |

**Second round, 2026-12-08, on `eda1c61`.** Three Claude skeptics tried to break eda1c61 (the
rule, the UI, the tests and this file); each finding was checked against the code before it was
fixed. Numbered S1–S10 here (the skeptics' R1–R10, renamed so they do not collide with 12-05's).

| # | Finding | Verdict | Where it went |
|---|---|---|---|
| S1 | The full pass's re-run raised the rule's generation over a refresh still waiting on the center and applied the older captured answer: a lapse during the first habit's return could add the request for a lapsed user | **Confirmed** (nit: two center round trips, the next refresh fixes it) | Fixed: a refresh's or the switch's answer is kept when its pass starts, the re-run reads it when it starts (D4 No habit, no request); a hosted case |
| S2 | Removing the request with the last habit needed a cached Pro answer: a background launch's sync pull (no window, no refresh) left it for Monday | **Confirmed** (nit) | Fixed: with the switch on and no habit a full pass removes it, no answer needed (D4); a hosted case |
| S3 | F1 left the 8-Week Trend on bare `Int(rate * 100)`: a 5×/week habit started on a Wednesday with one check-in read 27 % in the Trend and 28 % in the review, Insights and Today | **Confirmed** | Fixed: TrendCard's labels and VoiceOver value print through `StatsInsights.percent`; a StrideTests case |
| S4 | F2 half-done: the share picture was still kept per (week, setting) for the review's life, so a share after a save showed the old notes and rates | **Confirmed** | Fixed: the renderer keys on the content's StatsCache generation too (D6); a hosted case |
| S5 | F8: the picker kept an untagged selection after the group's delete, blank until Save wrote None | **Confirmed** (nit) | Fixed: the editor maps the selection when the groups change; the hosted F8 case checks the picker reads None |
| S6 | The large widget rounded today's percent (2 of 3: 67 %) while its VoiceOver, the medium widget and Today truncate (66 %) | **Confirmed**, from 1.3.0 (0a59bf3), not eda1c61 | Fixed: `.rounded(rule: .down)`, as its rows' percent |
| S7 | This file still gave the rule before eda1c61 (G4's "iff", risk 1's "only a refresh", risk 6's one fetch) and recorded none of its new mechanisms | **Confirmed** | D4 Knowing Pro and No habit, no request; D6; data safety 4; G4; risks 1 and 6 |
| S8 | No review-log rows or progress-log entry for the whole-branch review and eda1c61 | **Confirmed** | The two tables above; the progress log |
| S9 | docs/review-notes-1.5.1.md still said `PRO_REVIEW_NOTE` lists 1.5.0's claims | **Confirmed** | Reworded: in step since 14d013a, only the ASC write remains |
| S10 | D7 and G7's "Still open" still said the IAP review notes name 1.5.0's claims | **Confirmed** | D7 and the G7 entry reworded |

**Third round, 2026-12-17, on `e840fd0`: the Gemini half** (Gemini 4 Neon High and Hydrogen High
through agy, over a `git archive` copy with per-area diffs; five narrow reviews, the full-diff call
having timed out on 12-08), and the two hosted tests CI failed on `e840fd0`. Each finding was checked
against the code before it was fixed.

| # | Finding | Verdict | What changed |
|---|---|---|---|
| T1 | The rule with an unreadable store (no container yet, a failed count) counted as having a habit: it could add the request with none, and forgot what it had seen, so the first habit did not bring it back | **Confirmed** | Unknown keeps the request as it is, there or not; the next full pass that reads the store runs the rule again; a hosted case |
| T2 | The switch restored on to a new device (iOS never asked): a permission given at a habit's or the Daily Reminder's prompt added everything but the review request; and resubscribing from the locked row with the switch kept on never asked | **Confirmed** | `permissionGranted` runs the rule; the row's turn-on after a purchase asks even when the switch is already on; a hosted case |
| T3 | "Notifications are disabled" stayed after the user had allowed them in the Settings app and come back; on the Mac, a switch turned off while the prompt was up still got the warning on "Don't Allow" | **Confirmed** | Cleared on `didBecomeActive` (only cleared: a whole re-read there would race the prompt); the refusal speaks only while the switch reads on. The Daily Reminder's warning has the first half since 1.4.x: follow-ups |
| T4 | The share image's cache key left out the groups, whose saves do not move StatsCache's generation: a group renamed while the review was open kept its old name in the picture | **Confirmed** | Keyed by the whole content drawn; a hosted case |
| T5 | A habit pulled with its notes while the review was open was listed without them (it has no entry in the cache, so its save bumps nothing) | **Confirmed** | The notes are read again when the review's habits change; a hosted case |
| T6 | Edit Group and Delete… held the group's model while a sync pull or the Mac's other window could delete it | **Confirmed** (the trap itself was not reproduced) | The sheet and the dialog close when the group leaves the query; nothing reads or writes the deleted model; a hosted case |
| T7 | Times per week, `countedRate(days: 30)`: this week's check-ins were dropped while the week owed nothing, so 0/3 last week and the goal met on Wednesday read 0 % until Saturday | **Confirmed** | The open week counts what is done towards its goal when that is more than it owes; a unit test |
| T8 | Times per week, the previous 30 days: the window's last week, cut mid-week, counted only the check-ins up to the cut, so a habit met every week read 93 % there and the Overview showed an unearned +6 | **Confirmed** | A finished week counts with its whole rate, weighted by the days inside the window; a unit test in every zone of the suite |
| T9 | The Weekly Review row presented its own paywall, and the row changes the moment a purchase lands: the paywall could go before Continue, and the switch never turned on (the 1.4.2 D8 failure) | **Confirmed by that precedent**, not reproduced (no purchase in a simctl launch) | Settings' list presents it, as New Group's |
| T10 | New Group's crown was not spoken | **Confirmed** | Value "Stride Pro" in Settings and the habit editor |
| T11 | New Group's two paywalls passed no `onEntitled`: Pro found while one was up closed it and opened nothing | **Confirmed** | Passed, as the review row does |
| T12 | Copy (gate 8's nits and Hydrogen): zh's switch used 提醒, the free reminders' word (P8 had chosen it); es "1 de 1 hechos"; ja "振り返りを見てみましょう"; two ko phrases in What's New | **Accepted** | zh "周一的每周回顾通知" / "週一的每週回顧通知", es "hechos: 1 de 1", ja "先週を振り返ってみましょう。", ko reworded |
| T13 | CI red on `e840fd0`: the picker check read a value iOS's menu button does not have (it speaks "Group, Work" as its label), and the language test planned over the host app's empty store, where S2 rightly removes the request | **Test faults** | Both tests corrected; the app was right |

Not taken: a server row keeping a deleted group's id (`removeGroup`'s design, D3: every surface shows it
Ungrouped, and touching it would push echoes); the share sheet not redrawing while it is open (the
preview is the picture that will be sent). **Follow-ups for 1.5.2, all there before 1.5.1:** the
review's change line when a habit of last week's ring has no rate yet this week
(WeeklyReviewMath's `sameCohort`); Statistics' chips cannot be reached by keyboard focus; no Move
Up / Move Down for groups or habits in the Mac's VoiceOver actions; Today's and the widgets' percent
truncate a float (29 of 50 reads 57 %); the Daily Reminder's half of T3; `-shareReviewWeek last`
across a DST change west of UTC (DEBUG).

## Progress log

- 2026-12-05, **the plan.** Cut `release/1.5.1` at `2e99f1a` after 1.5.0 went live. Code surveyed by
  three read-only agents (groups; notifications and routing; notes, share and the carried list),
  each citation checked against `2e99f1a`. Weekly snapshot taken. M6's gate checked: not met.
  An adversarial Claude review found ten defects, all accepted (Review log); four were checked in
  the code here before folding. Gemini's review waits for agy's quota (about 12-08).
- 2026-12-05, **G0.** 1.5.1 (26) in project.yml; the project regenerated on a `git archive` copy (only
  the four version lines move). **Baselines** are gate 1 of 1.5.0, run on `fa95e27`, whose app code
  is unchanged at `2e99f1a`: StrideTests 907 / 0 (2 skipped) in Tokyo and Los Angeles, hosted 442 / 0
  (20 StoreKit skips), server 651 / 0, `sync_rehearsal.sh` 116 / 0, kit selftest 114 / 0
  (`plan-1.5.0/final/gate1/`). Owner Q1–Q10: the owner said "继续吧" after reading the
  recommendations, so work proceeds on them; Q4 (green text) waits for G6's capture, Q7 (release
  authority) for the freeze, Q8 (claims wording) for G7.
- 2026-12-05, **G1 merged** (worktree implementer, integrator review). `HabitStats.countedRate(days:
  endingDaysAgo:)` (times per week: past weeks owe their share, the open week only what can no
  longer be made up, as the review's weekly rate); `OverviewMath`; `DailyProgress.sections`;
  `WeeklyReviewNotes`; `ReminderPlan.reviewIdentifier`, `reviewRequest`, `budget(reviewRequestExists:)`
  and `budget(pendingIdentifiers:)`; `NotificationRouter`'s `.weeklyReview(delivered:)` and
  `reviewedWeek(delivered:calendar:)`. StrideTests 944 / 0 (2 skipped) in Tokyo and Los Angeles.
  **Changed in review:** the rate change needs one member with both windows, not two (a one-habit
  group showed a strength change and never a rate change). **Spec corrections found by G1:**
  - `HabitRecord` has no link to its habit (Habit.swift:289-334), so D5's one fetch is matched
    against each habit's `records` by `persistentModelID`; the fetch decides which records are
    live. The walk is in memory once Statistics' cache has built (it walks the same records); G5's
    performance bound measures it.
  - The widget's budget (StrideWidget.swift:244) belonged to no workstream: G4 owns the one line.
  - The dot counts a whitespace-only note (HabitStats.swift:168; notes are not trimmed on save,
    HabitCheckIn.swift:526-529); the review lists trimmed notes, so such a day has a dot and no note.
  - For G2: the printed percents truncate (`StatsInsights.percent`, :383), so the Overview's rate can
    differ by one point from the mean of the printed member rates; gate 2 compares raw values.
- 2026-12-05 (evening), **G2, G3, G4 and G5 merged** (four worktree implementers in parallel, each
  reviewed by the integrator; strings ×6 and the D11 pin's second locked card by the integrator).
  At `17e7008`: StrideTests 963 / 0 (2 skipped) in Tokyo and Los Angeles; hosted 518 / 0 on the
  iPhone 17 (3 StoreKit skips, FB22774836); StrideMac builds; xcodegen drift clean.
  **Fixed at integration:** the review's Settings section placed after Reminders; one Daily Reminder
  change notice (`strideDailyReminderDidChange`), posted on the switch and on the time; the
  catalogs refuse a "zero" plural form, so an empty group's delete asks only "Delete “%@”?";
  Statistics' chip-order test expected Body before Mind against their `sortOrder`.
  **Decided by the workstreams (kept):**
  - Statistics still opens on the first habit when nothing was picked (All as the default would
    open free users on a locked card and move every free baseline); `-openStats all|group:<name>`
    is new, `-statsHabit` stays.
  - Settings' Groups section shows when a group exists or the user is Pro: a free user with no
    group sees 1.5.0's Settings. Swipe-to-delete on a group no longer uses the destructive role
    (it removed the row before the confirmation was answered); it is still red.
  - The delete confirmation counts active members, as the row does; archived members are
    ungrouped too.
  - A note's tap opens History at noon of the note's day in the local calendar: History takes a
    local instant (HabitHistoryView.swift:47-51), not a day-key. It sets `shell.request` directly,
    since `issue` refuses while the review's own sheet is up.
  - `ShellInbox` is in Shared so StrideTests can test its expiry host-less.
  - D8.3: at the Mac's minimum window the plans still scroll; the last one now scrolls clear of the
    bar. G6's capture scrolls to the end.
  - D8.4: the "click" sentence is swapped in by ProPaywallView, the only place that shows it;
    StoreService is unchanged.
  **For G6/G7:** `-reviewNotification`, `-openStats` and `-shareReview` join the sweep's flag list;
  the 3/3 green on Today's header is `Color.readableText` against the card, so its contrast on the
  page background is checked with Q4's capture; the Mac paywall and the iPad week strip at AX5 are
  captured.
- 2026-12-08, **the Gemini review** (Review log, N1–N8 and P1–P8), run once agy's quota came back,
  on a `git archive` of `ec39e4d`. Taken and fixed: N1, N2, N4 (a), N6, N7, N8 (write checks),
  P6 (the tap's read), P8; folded into the plan: P1 (Q10 reopened), P2 (D7 and Q8), P7 (cut order,
  risk 8). StrideTests 965 / 0 (2 skipped) in Tokyo and Los Angeles; the app and its hosted tests
  build for the iOS simulator; StrideMac builds; xcodegen drift clean.
  **Not run: the hosted suite.** 28 GB free is under the 30 GB floor, so no simulator was booted;
  the new hosted cases (the Overview's and the share's write checks, `ratePoints`) and the hosted
  code these fixes touch (GroupEditing's delete, History's clamp, the review rule's removal, the
  share's read) run first in G6. **For G6, added:** Data safety 4's cold launch with a late store
  (hosted); Q10's move to `countedRate` if the owner agrees.
- 2026-12-08 (evening), **G6, the first pass** (owner: "Q10 同意，空间腾出来了，继续 G6"; the owner
  chose to count the purgeable space, about 69 GB, against the 30 GB floor, while `df` read 26 GB:
  the rest sat in a Time Machine local snapshot).
  - **Q10** done (D1): "30d Avg" and the detail's "30-Day Rate" read `countedRate`; on All the
    card equals the Overview. A hosted case pins both. The free sweep's Stats frames change with it
    (the standard set reads 42 %).
  - **D8.5** done with fixed mid-month days (D8). **Data safety 4**'s cold launch with a late store:
    a hosted case (launch plans before any answer, then `.unverified`, then `.entitled`: never
    removed or added again, 57 throughout).
  - **Rehearsal:** `colorHex` in the digest; G1 (recolour, a one-row reorder, a delete that
    ungroups on B) and G2 (whole-row last-write-wins: an offline recolour on B and a rename on A
    keep only the later edit, whichever pushes first). `sync_rehearsal.sh` 125 / 0 (1 skipped).
    Found: sync.js does not null a deleted group's members (only a habit's own push does); the
    deleting device pushes them itself, so it holds. SyncReconciler's comment corrected.
  - **O18:** `server/ops/demo-add-group.js` (add-only, idempotent, `--dry-run`; a missing or
    doubled member writes nothing), 7 server tests. Server 658 / 0. Not yet rehearsed on a
    production copy (owner's go), not in DEPLOY.md yet; a full re-seed of the demo account would
    drop the group unless the script runs again.
  - **Sweep:** new frames 40–46 (`-openStats`, `-statsScrollTo overviewMembers|overviewTrend`,
    `-openGroupEditor`, `-scrollTo settingsGroups@bottom|settingsWeeklyReview|reviewNotes`,
    `-reviewNotification`, `-shareReview … -shareReviewWeek last`). Every PNG past the blank-frame
    check: iPhone 17 Pro Max Pro 55 (default) and 90 (AX5), iPad Pro 13" Pro 55 and 90, iPhone
    free 34 and 54 (`~/Library/Caches/Stride-build/plan-1.5.1/g6/`). Read by the integrator: the
    Overview's rate is the mean of its rows (All 85 %, Health 91 %), the tap opens last week, the
    notes list, the editor, Settings' crowns for free, iPad AX5's rows and trend.
  - **Tests at `5c41343`:** StrideTests 965 / 0 (2 skipped) in Los Angeles; Tokyo the same once
    `StatsPerformanceTests` was re-run alone (its review bound missed 0.5 s at 0.64 s while the
    hosted build ran beside it: load, not a regression). Hosted 520 / 0 (3 StoreKit skips) on the
    iPhone 17. StrideMac builds.
  - **Left for G6:** `mac_variant` in 6 locales (it puts windows on the owner's screen: asked);
    Q4's before/after capture; O18 on a production copy (owner's go); the "Mac-sized" demo set,
    only if the Mac captures look empty with the Pro set.
- 2026-12-08 (night), **G6, the second pass** (owner: "现在可以跑 Mac 截图，O18 演练也同意").
  - **O18 rehearsed on a production copy** (`scripts/rehearse_o18/rehearse_o18.sh`, an online
    `.backup` in `/root/rehearsal-o18-*`, removed after): the dry run writes nothing; the run adds
    one `habit_groups` row and changes exactly three `habits` rows (`group_id`, `updated_at`,
    `client_updated_at`), nothing else in any of the 10 tables; a second run changes nothing,
    exit 0; integrity ok. On the copy at `127.0.0.1:3199` the demo's full pull has one "Health"
    `#34C759`, upper-case id, members Morning Run, Stretch and Water, totals equal to the arrays
    (8 habits, 680 entries, 1 group); a `?since` pull from before the run brings exactly the group
    and its three members. Production's demo account had no group before. The production run
    stays an owner's go, while no review is open (Submission checklist).
  - Found in passing: production's `routes/sync.js` (2026-10-20) lacks the rehearsal-only
    entry-date-guard hook of `2c3a4e9` (`testEntryDateGuardOff`, mounted only under
    `NODE_ENV=test` with `STRIDE_TEST_HOOKS=1`); production behaves the same. No deploy for it.
  - **Mac:** `capture.sh --set groups` added (frames 40–45 as the iOS sweep, 28_today_pro,
    31_paywall_trial_at_plans). The English full-width trial: 17 frames, none blank; the Overview
    reads 85 % with "30d Avg" 85 %, the editor sheet and Settings' rows come up in the Settings
    window. The six-locale `--set all` run stopped after 44 frames when the screen locked
    (19:03, exit 3, frontmost loginwindow); the real store's directory unchanged. It reruns with
    the screen unlocked. The variant held only a stale `stride_session_account` (the local demo
    account, no Keychain token), so the sweep ran with `--force`.
- 2026-12-08 (night), **G7, the first pass** (under the owner's 1.5.1 delegation: every decision
  that needs no unlocked screen).
  - **O18 ran on production** (a38140a, server/DEPLOY.md): Health with its three members, after a
    backup; `check_demo_account.sh` read "sections: Health 90% (3)" in both zones. A re-seed leaves
    the group row and re-creates the habits ungrouped, so it empties the group (DEPLOY.md now says
    so); `check_demo_account.sh` exits 5 when Health has no active member.
  - **Gates 3 and 4, the iOS halves** (kit runs on a38140a, Debug; iPhone 17 Pro, and the 17 Pro
    Max as the second device; `~/Library/Caches/Stride-build/plan-1.5.1/g7/gate3/RESULT.md` and
    `gate4/RESULT.md`). Gate 3 PASS: `upgrade.sh --reminders` from 1.5.0 (25); the switch adds
    `stride.review.weekly` (weekday 2, 09:00, repeating); a cold launch leaves the pending store
    byte-identical; the tap opens last week's review for Pro and nothing for free; a lapse removes
    it and a renewal restores it, by proxy (`-demoPro` dropped, then back). A real StoreKit
    expiry cannot be driven under simctl: only the hosted ReviewNotificationTests and
    StoreKitStatusTests cover it (the 16:31 run, 520 / 0, 3 StoreKit skips). Gate 4: create
    (Pro), recolour and delete with its confirmation PASS on iOS, each synced to the second device
    through the local server (the delete through the row's context menu, Mac-only since adfc019);
    reorder failed in the UI (below), and its sync passed with the one row a move writes pushed as
    another device.
  - **Gate 4's finding:** on iOS the Settings group row's context menu took the long press, so a
    group could not be dragged to reorder (and `.onTapGesture` alone also kept the row from
    lifting). The row is now a plain Button (a tap edits) and its context menu is Mac-only; the
    swipe deletes, the accessibility actions are unchanged (adfc019). Re-verified on the iPhone 17
    Pro simulator: a long press and drag moved a group up, then down, and a tap opened the editor.
    The swipe-to-delete was not run, before or after.
  - **Q4** decided and applied (adfc019; Owner decisions). **Q8:** D7 (b8108ec, the wording in D7).
    **Q9:** the 7th frame, `07_overview`.
  - **This pass:** `WHATS_NEW_BY_VERSION["1.5.1"]` ×6 (free first, then only Pro lines; New Group's
    colour has its own Pro line; the Overview's changes are not claimed; the Monday notification
    "reminds", it is not said to open the review) with a copy test in `test_release.py`;
    docs/review-notes-1.5.1.md (iOS 3909, Mac 3964 characters); `check_demo_account.sh`'s Health
    guard; DEPLOY.md's re-seed wording; `07_overview` in the sweep's store set and
    `screenshots.sh`.
  - **Still open:** gate 4's Mac half (right-click Edit…/Delete…, drag to reorder) and the Mac
    six-locale sweep, both waiting on an unlocked screen; iOS swipe-to-delete with its confirmation
    on the simulator (the iOS review notes name it); a real StoreKit renewal on a device; the
    IAP review notes' ASC write (`iap_copy.py --yes`, D7); the hosted suite and the a11y sweep on
    the final tree (the paywall rows are longer:
    `PaywallRenderTests.testTheIPadSheetShowsEveryPlanAboveTheBar` may need a look, and the
    paywall frames a recapture); the store frames in 6 locales.
- 2026-12-08 (night), **the whole-branch review, two rounds** (Review log, F1–F9 and S1–S10; under
  the owner's delegation, run before the freeze).
  - **First round, on `14d013a`:** four Claude lenses found 9; a skeptic confirmed 9 and refuted 0;
    all nine fixed in `eda1c61` (the largest, F3: D4's habit condition, now in D4 No habit, no
    request). **The Gemini half did not run** (Gemini 4 Neon XHigh and Hydrogen XHigh via agy):
    Neon's full-diff call timed out at 900 s, then every call hit agy's 429 "Individual quota
    reached". It is still owed, on the final tree. At `eda1c61`: StrideTests 968 / 0 (2 skipped)
    in Tokyo and Los Angeles; the app and both test bundles build for the iOS simulator; the Mac
    variant builds and passes its preflight. Its five new or changed hosted cases compile and have
    not run.
  - **Second round, on `eda1c61`:** three Claude skeptics found ten; all ten held and are fixed in
    the commit after it (S6 dates from 1.3.0). S1 and S2 tighten the habit condition (an answer is
    kept when its pass starts; no habit removes the request with no answer), S3 the Trend's
    percent, S4 the share picture after a save, S5 the group picker, S6 the large widget's
    percent; S7–S10 bring this file and the review notes in step. StrideTests 969 / 0 (2
    skipped) in Tokyo and Los Angeles; the app and its test bundles build for the iOS simulator;
    the Mac variant builds and passes its preflight. The new hosted checks (S1, S2, S4 and S5's
    picker) compile and have not run.
  - **Still open from the review:** the hosted suite on the final tree, with eda1c61's five cases
    and this round's four; gate 3 again on the final tree, since the rule now also needs a habit
    (its PASS was on a38140a, before it); the Gemini half.
- 2026-12-17, **the third review round: the Gemini half** (Review log, T1–T13). Five narrow Gemini
  reviews ran, thirteen items taken; T7 and T8 change a number every times-per-week user sees (the
  30-day rate), T9 moves the Weekly Review row's paywall to Settings' list. T13: CI's two hosted
  failures on `e840fd0` were the tests'.
  - **On `3a337b5`:** the hosted suite 532 / 0 (3 skipped, StoreKitStatusTests); StrideTests
    971 / 0 (2 skipped) in Tokyo and Los Angeles.
  - **Gates 3 and 4, iOS, again on `3a337b5`: PASS** (`g7/gate34-final/RESULT.md`): the upgrade
    from 1.5.0 with reminders; switch on, cold launch, lapse and renewal (by `-demoPro`), the tap
    for Pro and free; **no habit, no request** with permission given, and the request once a sync
    brings habits; a group created, recoloured, dragged above the other and swiped away, each
    synced to a second device.
  - **CI:** `3a337b5`'s push run is green, hosted tests included. Its pull-request run failed
    `testFullBuildOnTenHabitsTimesTwoYears` (1.35 s against 0.96 s) on a runner three to four
    times slower than the push run's, on the same commit. The rerun failed another single reading
    (a weekly review page, 5.5 ms against 4.5 ms). `6fa08d9`: the two tests take the fastest of
    several runs, bounds unchanged; its push and pull-request runs are green.
  - **App Store Connect:** both 1.5.1 records made (`PREPARE_FOR_SUBMISSION`), with What's New,
    the metadata and the review notes in place, and the three IAP review notes updated and read
    back. Nothing submitted.
- 2026-12-17, **store frames, and gates 2 and 5 on iOS.**
  - **Store frames:** 168 (6 locales, iPhone and iPad, 7 each), all read, uploaded to the 1.5.1 iOS
    draft in place of 1.5.0's, read back COMPLETE. The Watch frames are untouched; the Mac's wait
    for the unlocked screen.
  - **Gate 5, iOS: PASS.** The sweep's 466 PNGs (iPhone 17 Pro Max and iPad Pro 13", default and
    AX5, `all` and `pro`; `g7/sweeps/`), on `3a337b5`, all read. One fix, `61088cb`: the name and
    the spacer halved a review row, so "Morning Run" wrapped beside empty space in the share image
    and "Read 30 min" in the review. Rechecked on iPhone 17 Pro only (the review and the share
    image); the sweep was not run again.
  - **Seen and left:** at AX5, Today's count ring stays 40 pt, as in 1.5.0, so a value of two or
    more digits may not fit (from the code, not captured; the row also says "5/8 glasses"); on the
    iPhone, Settings breaks a habit's name with a hyphen; on the iPad, Today's week strip still
    opens with its leftmost day partly scrolled off (D8.2's margin shows once it is scrolled);
    History's note dots touch the day digits.
  - **Gate 2, demo-Pro:** the Overview (84 % and 74; Health 92 % and 73), the 8-week trend and the
    review (83 %; groups 90 % and 76 %) agree wherever the same number is printed.
    Each Overview figure is the mean of the member rows printed under it (84.7, 74.3; Health 92 and
    73.3, shown rounded down), and Today's 1/2 and 1/3 add up to the card's 2/5. The losing-note
    fixture is in the hosted suite.
  - **CI on `61088cb`:** the push run green; the pull-request run failed
    `testAWriteIsCountedUntilItsFileIsWritten`. The test's race, not the app's: it polled with
    `Task.yield()`, which goes through the global pool, so on a busy runner the file was written
    before it looked. It now starts the write with `Task.immediate`. Hosted suite with that change:
    532 / 0 (3 skipped, StoreKitStatusTests); StrideTests 971 / 0 (2 skipped) in Tokyo and Los
    Angeles.
  - **Left, all on the unlocked Mac:** the 6-locale sweep and store frames, gate 4's Mac half, the
    share sheet's look, signing, upload, submission.
- 2026-12-17 (evening), **the unlocked Mac: gate 5's Mac half, the Mac store frames, the share sheet.**
  - **The six-locale sweep** (`capture.sh --sweep`, all sets, `full` and `min`, on the variant
    built from `bd7c968`; `g7/mac-sweep2/`, 724 PNGs, none blank). It ran in 38 chunks
    (`set × lang × width`) that resume and retry a chunk when another app takes the front:
    a screen-recording consent prompt, Universal Control and the Claude app each stopped a whole
    run once. The 36 "OVERFLOWS" lines are the Settings-window frames (43, 44), where the
    900 × 552 Settings window is larger than the 600 × 700 main window and is taken for it; no
    sheet overflows. The owner's real store unchanged (modification time and directory listing).
  - **Gate 5, Mac: PASS.** Read: every English frame; every `min` frame in es and ja; ko, zh-Hans
    and zh-Hant's Today, paywall at the plans, Overview, the locked group card, the review and its
    notes. Every string translated, nothing clipped; the Overview's figures as on iOS (84 % and 74;
    Health 92 % and 73). Seen and left: the group editor shows "Group name" as the section title
    and as the field's label (a Mac Form).
  - **Mac store frames,** six locales (none but en-US had any; en-US still had 1.4.1's four):
    `01_today` (28_today_pro), `02_overview` (40_stats_all_pro_at_overview), `03_weekly_review`
    (25_review_last), `04_review_notes` (42_review_last_at_reviewNotes), 2880 × 1800, dark, taken
    Thursday. Uploaded with `store_screenshots.py upload --platform MAC_OS --yes`; read back
    COMPLETE in all six (`g7/asc-mac-screens*.log`).
  - **Found: the Mac review had no share button.** A Mac sheet's bottom bar drops a
    `.primaryAction` item, so D6's "Share Week" never showed on the Mac, while the Mac review
    notes and What's New name it. On the Mac it is now `.automatic` (the bar's leading side, Done
    trailing); iOS keeps `.primaryAction`. The share sheet's `ShareLink` drew the Mac's bordered
    bezel round its green label (a grey frame); `.buttonStyle(.plain)` on the Mac. Checked on the
    rebuilt variant: the button, the sheet, "Include notes" adding the four notes to the preview.
    Not run: the share picker itself (a menu, out of reach of background control). Seen, not
    changed: ShareStreakView's ShareLink has the same bezel on the Mac since 1.4.x.
  - **Gate 4, Mac:** New Group (name, colour, Save) twice, PASS. Right-click Edit…/Delete… and the
    drag to reorder need full-screen control (a context menu, a press-and-hold drag); still open.
- 2026-12-18, **gate 4's Mac half, with full-screen control: a finding, fixed.**
  - **Finding:** the Settings group rows could not be dragged on the Mac. adfc019 made the row a
    Button for iOS's sake, and on the Mac a Button holds the mouse, so the List's drag never
    started. The same press-hold-move on Active Habits (no Button) reordered Journal above Yoga,
    so the input was sound; two tries on the groups, both directions, moved nothing.
  - **Fix:** on the Mac the row is the plain label with `.onTapGesture` (opens the editor); iOS
    keeps the Button (a tap gesture blocked its long press, 2026-12-08).
  - **Checked on the rebuilt variant** (`-demo -demoPro -tab 2`): drag Mind above Health, the order
    holds and Today's sections follow; a click opens Edit Group; right-click shows Edit… and
    Delete…; Edit… saved a new colour; Delete… asks ("Its 3 habits stay, without a group") and
    deleting removes the group. Gate 4's Mac half PASS. The real store untouched (Sep 9 11:12:07).
- 2026-12-18, **1.5.1 (26) is submitted on iOS and Mac: both WAITING_FOR_REVIEW, MANUAL release**
  (`~/Library/Caches/Stride-build/plan-1.5.1/final/submit.log`), on the owner's go.
  - **Signing preflight:** console unlocked, login keychain unlocked (`no-timeout`), a scratch
    binary signed with Apple Distribution, exit 0.
  - **Build 26** (`final/build-upload.log`): `build-appstore.sh all --upload` from a clean clone at
    `e811fc3` (`~/Library/Caches/Stride-build/release-1.5.1`, `scripts/.env` a symlink). Both exports
    passed `verify_archive.sh` (Apple Distribution, KHMK6Q3L3K; no get-task-allow; not DEBUG); dSYMs
    went to Sentry for both platforms; both uploads succeeded. Keep the clone and its `build/` until
    1.5.1 is live.
  - **Gate 10's demo account check: PASS** (`final/demo-check.log`, exit 0). The owner let the
    agent run it for this submission; the token was not printed. Sections: Health 85 % (3),
    Ungrouped 74 % (5); 0 without history, 0 zero streaks, 0 rejected rows.
  - `release.py finish 1.5.1 26`: IOS (submission `dd328b31`), then MAC_OS (`38370895`); each
    waited for its build to be VALID.
  - **After approval** (PENDING_DEVELOPER_RELEASE): `release.py release 1.5.1`, merge PR #14 to `main`
    with `--no-ff`, tag `v1.5.1`.
- 2026-12-23, 00:43 JST, **1.5.1 (26) is LIVE on iOS and Mac** (`plan-1.5.1/final/release.log`), 44 days
  ahead of the 02-05 date. Both were approved without questions; `release.py release 1.5.1` on the
  owner's go; both read back READY_FOR_SALE. PR #14 merges to `main`, tag `v1.5.1` on this tip.
  - **CI on `e811fc3` (what build 26 was made from) was red, found only now.** The 12-18 status read
    before the upload ("5 passing") was the commit before it. Two runs, one wall-clock assertion
    each, a different one: `testTheNotesOfAWeekOnFiftyHabitsTimesThreeYears` (0.28 s, bound 0.16; run
    50094961623) and `testAFinishedRunWaitsForTheResubmitsAnswerUpToItsBound` (36.9 s, bound 30; run
    50094955553). Each passed in the other run, and the whole PR run on `67802db` (the same app code)
    is green: slow runners, not the app. Now the first takes the fastest of five, its bound
    unchanged; the second waits against a ten-minute bound. Both classes pass locally (10 and 20
    tests). **For the next release: read the check runs of the exact commit before uploading.**
  - Gate 9 (the owner's Mac checks) carries on.

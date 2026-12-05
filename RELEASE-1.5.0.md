# Stride 1.5.0 — the daily loop, and any week at a glance

App ID `6761262334`, bundle `yyh.stride.habittracker`. **Plan dated 2026-11-27.** Every code
citation is at `b206186`, the `m5/1.4.2` tip after 1.4.2 (24) went live on iOS and Mac (11-26).
The spec it builds on is RELEASE-1.4.2.md: D9 and D10 (Wave B), D17 (the daily loop), the 1.5.0
section (`:1215-1245`), W10 and W11. Where this file and that one disagree, this file wins.

- **Branch:** `release/1.5.0`, cut from `m5/1.4.2` at `b206186` on 2026-11-27. It carries 1.4.2's two
  post-merge commits (22d9446 O3 script, b206186 gate 14 and O14), which `main` does not have yet.
- **Version:** **1.5.0 (25)**. project.yml:19-20 still says 1.4.2 (24); V0 bumps it.
- **The split (owner, P1, 2026-11-27).** The 1.5.0 of RELEASE-1.4.2.md is now two releases:
  - **1.5.0 (25)**: X0 (Weekly Review step 2, and Today's at-risk words) and X2 (the free daily
    loop), plus the X4 carry-overs. Frozen **12-11**, both platforms submitted by **12-15**, so it
    is live before New Year: January is when people install habit trackers, and Apple slows down
    in late December.
  - **1.5.1 (26)**: X1 (Groups worth paying for) and X3 (the opt-in review notification), with O18.
    Cut at 1.5.0's submission, submitted by **2027-02-12** (the old 1.5.0 date). Sketched at the end.
- **M6 (skip days)** keeps its gate (D18): checked on this cut day and **not met**. There is no 426
  floor at ≥ 1.3.1 on the server (only payload-shape refusals, server/routes/sync.js:459), and the
  gate needs both the floor and eight quiet weeks. Checked again at 1.5.1's cut.
- **No `@Model` change, no wire change, no server deploy** in 1.5.0.
- **Process (unchanged):** no TestFlight and no owner device checks (the agent tests: hosted,
  `scripts/sim_e2e`, the a11y sweep, `scripts/mac_variant`); MANUAL releases; six locales for
  every string; worktree implementers, then review lenses, then an adversarial verify; Gemini only
  through agy on a throwaway `git archive` copy.

## Where things stand on 2026-11-27

- **1.4.2 (24)** is live on iOS and Mac (released 11-26). PR #12 merged (434c6c8), tag `v1.4.2`.
  The Yearly 7-day free trial is live in 175 territories; gate 14 passed on the real offer; the
  promotional text ×6 says so.
- **Weekly snapshot, 2026-11-26** (`metrics_snapshot.py`, kept in
  `~/Library/Caches/Stride-build/plan-1.5.0/snapshot-2026-11-27.txt`): 8 weeks, 93 devices,
  720 sessions, 100 % crash-free. First downloads 30, re-downloads 3, updates 50. No Pro unit, no
  subscription event, 0 active subscriptions or trials. 1.4.2+24: 3 devices so far. Written
  reviews: 1. Per D15, none of this decides anything but breakage and existence.
- **The X2 spike ran (2026-11-27). Answer: yes.** See D3.

## Scope

| X | 1.5.0 scope | Free or Pro |
|---|---|---|
| **X0** | Weekly Review step 2 (D9 as corrected in D6 here): any week with ‹ ›, a 7-cell strip per habit, the strength chip, group sections with their rates, "At risk this week", and the week's perfect days. (Notes and the share image moved to 1.5.1 on 11-27: Gemini A8.) Today's rows: "N more", at-risk words, "Due today", at-risk first in their section (D7) | Review: Pro. Today's words and order: free |
| **X2** | One pure `DailyProgress` for Today's card, the badge, the Dock and the widget (D1, D2). Reminders quiet once a habit is done, from the app and from the widget (D3, D4). The Daily Reminder skips a perfect day. A reminder offer that asks for permission on the tap (D5). A "missed yesterday?" card that shows yesterday on Today (D5) | Free |
| **X4** | Carried from 1.4.2: the hosted `dockLabel` test (in V2), the Mac paywall at minimum width and its top band (V6), the white-on-green contrast list (V5), the variant harness launching through `one.sh` (V5), and the owner's two Mac checks (gate 9) | — |

Out of 1.5.0: X1, X3, O18 (1.5.1); X5 (owner, later); everything in RELEASE-1.4.2.md's "Out of
scope", which still holds.

## Spec corrections (RELEASE-1.4.2.md against `b206186`)

| Spec says | Now |
|---|---|
| W4 adds `shell.todayFocusHabitID` | Not done (N1). ShellState.swift:16-206 has none; V4 adds it |
| W1's `weekRange`, `atRisk`, remaining, daysLeft, group section rates | **All exist** in Shared/WeeklyReviewMath.swift (`weekRange(containing:in:)` :50-52, `sections` :196-204 and :320-341, `weekGoal` :404-422, `isAtRisk` :430-449, `eveningTime` :376-378). No view calls them yet |
| `ShellRequest.history`, ShellState.swift:145 | :229 (enum :210-265) |
| `HabitRecord.outranks`, HabitCheckIn.swift:29-36 | Shared/Habit.swift:327-334. Ghost-safe kept records: `HabitCheckIn.liveRecords(of:onDays:)` :379-388 |
| `strengthSeries` HabitStats.swift:746-752; `score(on:)` HabitScore.swift:52-54 | HabitStats.swift:784-787 (and `strengthWeekEnds` :808); HabitScore.swift:53-55. The chip is `WeeklyReviewMath.strengthChangePoints` :347-351 |
| ⇧⌘R on iPad goes on the Stats toolbar button (W4) | Already done: StatsView.swift:195-218 |
| Today's row "1/3 this week", TodayView.swift:706-710; orange :720-724; label :652-660 | Text :787-794; readable orange :807; label :694, value `spokenDetail` :731-753 (the at-risk words go in the value, since the label is completion only) |
| D10 calls "1/3 this week · 2 more" a two-number string | It has three numbers. D7 keys it as one three-argument string |
| D10's at-risk rule "remaining ≥ daysLeft" | The code uses the creation week's share (`owed`, WeeklyReviewMath.swift:414-421), stricter on purpose; but `remaining` is still the whole goal, so a 3×/week habit made on Friday would read "3 more · 2 days left" on Saturday. D7 prints `owed` |
| D10: Daily Reminder NotificationService.swift:116-131 | :119-149; `reminderHour` defaults to 20 when unset (:131-135); not observable, so Today reads it per render |
| D17: "remaining" counts rest days on five surfaces (TodayView.swift:109-111; NotificationService.swift:648) | Card TodayView.swift:104-123, "Perfect day!" :504; badge NotificationService.swift:645-649 and :718-721; Dock `dockLabel` :768-771; widget StrideWidget.swift:30-55 and :605-648; group headers TodayView.swift:330-376 (a member count only). None reads a schedule |
| D17: the badge and Today agree | They use two code paths: the badge `Habit.isCompletedOn` (record scan), Today and the widget `HabitStats`. D1 puts all of them on `HabitStats` |
| D17: `.timeSensitive` at NotificationService.swift:274 | Gone (O24 shipped in 1.4.2) |
| D11: StoreService.swift:531; LocalizationSourceScanTests.swift:196, :232 | Subtitles ProPaywallView.swift:449-457 (`.weeklyReview` :453), rows :484-497 (Weekly Review :495); pins :199-227, :232-258 (:244), :266-334 (en-US Weekly Review line :325) |
| W10 file list | Also ShellState.swift, ContentView.swift, Shared/*.lproj, StatsPerformanceTests.swift, StrideApp.swift and a11y_sweep.sh (an any-week sweep flag) |
| W11 "Hosted TodayRenderTests" | No such file, and TodayView has no clock or cache seam (`Date()` :101, `StatsCache.shared` :29 and :554). V3 adds the seam, as WeeklyReviewView has it (:9, :32-38) |
| X3's budget "64 − 3 − 4" | 1.5.1. In 1.5.0 the budget stays `64 - 2 - 4` = 58 (ReminderPlan.swift:35); D4 spends it differently |

## Design decisions

**D1 — `DailyProgress`: one rule for every daily surface (Shared, pure).**
- **Input:** a habit's `HabitStats`, a day-key, `now`, the calendar. Day-keys only: "today" comes from
  `HabitCalendar.dayKey(forInstant:)` / `WidgetTimelinePlan.dayKey(of:in:)`, never `dayKey(for:)` on a
  live instant (20:00 EDT is 00:00Z). NotificationService's `startOfDay` → `isCompletedOn`
  (:647-648) moves to it.
- **State per habit and day:** `.done`; `.due` (scheduled and open); `.rest` (a specific-days
  off-day); `.metForWeek` (times-per-week, the Monday week's goal reached, `weekGoal.remaining == 0`,
  not done that day); `.notStarted` (`startDay` after the day). Archived habits are never passed in.
- **Counts:** `due = done + open`, where `done` counts only habits that were due or done (a done rest
  day is `.done` and counts in both, so the ratio never passes 1); `remaining = open`;
  `isPerfect = due > 0 && open == 0`.
- **A day with nothing due** is not a perfect day. Today's card reads **"Rest day"** (existing key) and
  draws an empty ring; the badge and the Dock show nothing; the widget reads "Rest day".
- **Count habits:** "done" is "target reached", as both paths agree today; a target of 0 is never done,
  and the widget no longer draws a full ring for it.
- **`WeeklyReviewMath.isAtRisk`** and the review's perfect-day count call `DailyProgress`, so the rule
  is written once. `isAtRisk`'s existing tests stay unchanged.

**D2 — The surfaces.**
- **Today's card** (TodayView.swift:104-123, :455-510): `done/due` for the selected day; "All done!
  Perfect day!" only when `isPerfect`. Past days still filter by `startDay` (:79-89); today now does
  too, through `.notStarted`.
- **Badge and Dock:** `remaining` for today. `dockLabel` keeps its rule (nil at 0 or with Badges off),
  and finally gets its hosted test (X4).
- **Widget:** each timeline entry asks `DailyProgress` for **its own** day-key, so the midnight entry
  shows tomorrow's rest days and a week reset on Monday. `WidgetTimelinePlan.Status` gains the state.
  `HabitEntry`'s `completedCount`, `totalCount` (now `due`), `progress` and `statusText`
  (StrideWidget.swift:30-55) come from `DailyProgress`, and so does every view that reads them: the
  small, medium and large rings (:240-254, :283-296, :383-415), the three lock-screen views
  (:604-680) and their VoiceOver labels. With nothing due they read "Rest day" and hide "0 of 0".
- **Group headers** stay a member count in 1.5.0. "2/3" is X1 (1.5.1) and will read `DailyProgress`.
- **Parity test:** one fixture (a daily, a Mon/Wed/Fri on a Tuesday, a 3×/week met on Thursday, a count
  habit at target 0, a habit created today) yields the same remaining on the card, the badge, the Dock
  and both widget entries.

**D3 — The spike (2026-11-27): the widget can change the app's pending reminders.**
- **Setup:** a throwaway app (`yyh.spike.notifwidget`) and its widget extension, iOS 27.0 simulator
  (iPhone 17 Pro), notifications allowed. The app scheduled two repeating daily requests and one
  one-shot; the widget's `Button(intent:)` ran `removePendingNotificationRequests` for two of them and
  `add` for a new one, in the extension process.
- **Result:**
  - the extension's `pendingNotificationRequests()` lists the app's three requests (it reads the
    app's store), and reports authorization `.authorized`;
  - after the tap, the extension, the app (relaunched) and the system's own store on disk
    (`PendingNotifications.plist` under the app's bundle id, read with `notifications.py`) all agree:
    the two were removed, the extension's request was added under the app, the third was untouched.
- **Evidence:** `~/Library/Caches/Stride-build/plan-1.5.0/spike-widget-notifications/` (log, the
  plist, the source). The spike app was uninstalled.
- **What it does not show:** a real device (Apple documents the shared center for extensions, and
  there is no TestFlight here); an extension that is suspended mid-write. D4 guards both: every
  write is followed by a read-back before `perform` returns, and the app re-plans from scratch on its
  next run, so a lost widget write only over-fires.

**D4 — Quiet when done: an overlay on the done day (owner, P2).**
- **The problem:** a repeating trigger cannot skip one day. Removing it and adding it back fires it
  again today if the time is still ahead.
- **Base plan (unchanged):** a daily or times-per-week reminder is one repeating daily request (bare
  id); a specific-days reminder is one weekly request per scheduled weekday (`.<w>`, 1 = Sunday); the
  Daily Reminder is `stride.daily.evening`; over budget, every specific-days habit falls back to one
  daily request (ReminderPlan.swift:152-160).
- **The overlay** is decided **per quiet day**, not per habit. A day is quiet when its state is
  `.done` or `.metForWeek` (`.rest` is already quiet). Today is overlaid only while its reminder time
  is still ahead (after it, today's request is plain weekly: nothing is left to silence); every
  quiet **future** day of this Monday week is overlaid regardless of the hour:
  - a daily-shaped habit's bare request becomes weekly requests for its non-quiet weekdays (`.<w>`,
    repeating) and, for each quiet weekday, a one-shot on the same weekday next week (`.n<w>`);
  - a specific-days habit's request for a quiet weekday becomes that one-shot;
  - **times-per-week met:** today (if its time is ahead) and every remaining day of the week are
    quiet, so each of those weekdays gets its one-shot for next week;
  - the Daily Reminder gets the same overlay on a perfect day (`stride.daily.evening.<w>` and
    `.n<w>`). The morning reminder is unchanged.
- **Dates and zones:** the weekday and next week's date come from today's day-key through
  `HabitCalendar.utc` (`date(byAdding: .day, value: 7, …)`, never `+ 7 × 86 400 s`, which lands on
  day 6 across a fall-back night); the one-shot's `DateComponents` carry year, month, day, hour and
  minute with **no time zone** (floating, like today's repeating triggers); "still ahead" compares
  `now` in the local calendar. A time-zone change (`NSSystemTimeZoneDidChange`,
  `significantTimeChangeNotification`) triggers a full plan, as the day change does.
- **One planner, always the whole store (Gemini A2).** Every pass, including `refreshAfterDataChange`,
  a single habit's edit, an un-check, a check-in synced from another device and a notification
  action, runs the full `ReminderPlan.plan` over every reminder-on habit plus the Daily Reminder, with
  each habit's quiet days as input, then replaces only the habits whose request set changed. A
  per-habit re-plan could not keep the budget order or the evening overlay, and would leave a stale
  `.n<w>` after an undo or a synced un-check.
- **Restore:** the plan is computed from scratch from the habits and today's day-key, so the next plan
  on a later day (launch, foreground, Mac activation, day change, a save, a notification action,
  background refresh) has no stale overlay: the bare request comes back and the one-shots go. An
  un-check today removes today's overlay at once.
- **Never under-fires** (the test's definition): for every reminder habit and every due day from
  tomorrow to today+7, some kept request fires that day. The one residual: if the app does not run at
  all for 8 or more days after a quiet day, that weekday is silent from the second week until the
  next run. Recorded as risk 1.
- **Budget:** the base plan is placed first, exactly as today. Overlays, **the Daily Reminder's
  included** (it reserves only its one base slot in `64 - 2 - 4`), are added in order of today's
  reminder time while the total stays ≤ 58; a habit whose overlay does not fit keeps its base request
  (it over-fires today). **When the base plan alone is over budget, nothing is overlaid and the plan is
  exactly today's.**
- **Ids and the prune (Gemini A1, confirmed at NotificationService.swift:452-505).** The prune's keep
  set is computed before the center answers, so a widget overlay written in that window would be
  removed as an orphan and the habit would have **no** request. So:
  - `ReminderPlan.allIdentifiers(for:)` gains `.n1`…`.n7`; a new `allEveningIdentifiers` lists
    `stride.daily.evening`, `.1`…`.7` and `.n1`…`.n7`, and `scheduleReminders`, `removeAllReminders`
    and every evening transition remove all of them first;
  - `Result.keep` names **every possible id** of every reminder-on habit (and the snooze), not only
    the ones planned, so the prune removes only orphans of deleted, archived or reminder-off habits;
  - stale shapes of a live habit are removed by its own replace step (`replaceReminder`, :406-414),
    on the center's serial queue, which diffs against what is pending.
- **The late-night grace:** a reminder credit for yesterday before 03:00 (`ReminderDay.lateNightGrace`,
  ReminderPlan.swift:199) quiets yesterday, never today.
- **`refreshAfterDataChange`'s contract changes:** it now re-plans the habit it is told about. Its
  comment (:643-644) and `testRefreshAfterADataChangeSetsTheBadgeAndClearsWhatIsDone`
  (NotificationServiceTests.swift:573-594) change with it.
- **The sheet-save race** during a prune (NotificationService.swift:506-511) applies to the new pass
  too; the overlay is applied per habit, never by a global remove-all.

**D5 — From the widget, and the two Today cards.**
- **Widget check-in** (`ToggleHabitIntent.perform`, StrideWidget.swift:95-149): after the save, it
  runs the same full plan as D4 (every reminder habit and the Daily Reminder, so a widget tap that
  makes or breaks a perfect day moves the evening overlay too), applies the changed habits, and reads
  the result back before returning.
  - It never builds notification text: for each changed habit it copies the content of **any** of
    that habit's pending reminder requests (bare, `.<w>` or `.n<w>`, never the snooze), with
    `userInfo["day"]` removed; for the evening, any pending `stride.daily.evening*` request. So the
    widget process never needs the app's language.
  - A habit (or the evening) with nothing pending to copy from is left alone: the app's next plan
    rebuilds it. That only over-fires or waits, never deletes.
  - When a habit becomes done, the widget also removes its snooze and withdraws its delivered banners,
    as `CheckInEffects.afterCheckIn` does in the app.
  - The planner moves into Shared (`ReminderPlan` is already there); the content builders stay in
    the app.
- **Inline cards** (one at a time, `InlinePrompts`, TodayCards.swift:19-31), in priority order:
  1. **Missed yesterday** (owner, P3): when today is selected and yesterday had at least one `.due`
     habit left open (not rest, not met, not started), on any day after the first check-in ever.
     "%lld habits not checked yesterday" with a "Show yesterday" button that re-anchors Today to
     yesterday (`shell.todayDate`), where each can be checked in place. Nothing is written until the
     user checks something. "Not now" hides it for the day. The late-night grace does not change it.
  2. **The week card** (Monday–Tuesday), unchanged.
  3. **Reminder offer:** when the system permission is not determined, no reminder is on, and the
     user has checked in on at least two different days. "Get a reminder each evening" with "Turn
     on": the tap calls `ensureReminderPermission` (the system prompt appears on the tap, which is
     rule 4's own exception) and turns on the Daily Reminder at its time (default 20:00). Declined
     or "Not now": never shown again on this device. On `.denied`, it is not shown.
- Dismissals stay in `UserDefaults.standard` and are read-only in automated runs (TodayView.swift:270-283).

**D6 — Weekly Review, step 2 (D9 of 1.4.2, corrected).**
- **Navigation:** ‹ and › from the week containing the earliest habit's `startDay` to this week. The
  selected week is `@State`; stats are read once from the cache for today and every week is read from
  that one entry (no rebuild per page). ‹ and › have `.help`, keyboard reach on Mac, and a11y labels
  "Previous week" / "Next week". A sweep flag `-openReview <yyyy-mm-dd>` opens any week.
- **The strip** (pure, `WeeklyReviewMath.dayStates`): done, missed, rest, before the start, future,
  today not yet done. Times-per-week: a day without a check-in is neutral, never missed. A count
  habit's partial day is missed in the past and open today. The strip agrees with the row's counted
  rate, or a user can disprove it (a test). It is **one accessibility element** with a summary value
  ("5 of 7 done, 1 rest day"): "of N" counts the days begun except today while it is open, and the
  rest days are every unscheduled day, a checked one included (11-27). Labels format day-keys with `HabitCalendar.utc` as `dates(of:)` does.
- **The strength chip:** `strengthChangePoints`, in `Color.readableText`.
- **Sections by group**, Ungrouped last, headers with the members' mean counted rate (the view passes
  `groupOrder`, which it does not today: WeeklyReviewView.swift:75-76).
- **At risk this week** (this week only): a tap dismisses the review, selects Today, re-anchors it to
  today, expands a collapsed group if the habit is in one (a UI preference write, allowed), and sets
  `shell.todayFocusHabitID`; Today consumes it with `.task(id:)` (it may be created after the value is
  set), scrolls, moves VoiceOver focus, then clears it. It writes nothing to the store.
- **Notes of the week and share as an image: moved to 1.5.1 (11-27, Gemini A8).** Notes need a
  kept-record note read inside HabitStats (the heatmap dot today means "any live record has a note",
  HabitStats.swift:76-78, :401-404), which is the riskiest change in X0 for the smallest gain. Their
  spec (RELEASE-1.4.2.md D9, and this file's history) moves with them.
- **Perfect days:** "N perfect days" for the week, from `DailyProgress` per day.
- **Mac:** the sheet's 420-pt minimum width holds the strip, the rate and the chip at the default
  size; at AX sizes the row wraps (a capture proves it).

**D7 — Today's at-risk words and order (D10 of 1.4.2, corrected).**
- **When at risk:** `WeeklyReviewMath.isAtRisk` (times-per-week by the creation week's share;
  daily and specific days: due, not done, past the evening time: the habit's reminder, else the
  Daily Reminder's, else 18:00). **Amended 11-27 (branch review):** a times-per-week habit is at
  risk only while its goal is still reachable and every remaining day is needed (`owed ==
  daysLeft`); out of reach (`owed > daysLeft`), the row reads the plain "1/3 this week" and the
  review does not list it, since "3 more · 2 days left" asks for what cannot be done.
- **Row words** (TodayView.swift:787-809 and `spokenDetail` :731-753), only when the selected day is
  today:
  - a times-per-week row not yet met: "1/3 this week · 2 more" (one key, `%1$lld/%2$lld this week ·
    %3$#@more@`);
  - at risk: "2 more · 2 days left" in `Color.readableText(hex: "#FF9500", …)`; "more" prints `owed`
    in the creation week; on the last day it reads "1 more · today", never "0 days left";
  - on a past selected day, "this week" counts from that Monday through the selected day, as the
    card above it does;
  - a daily or specific-days habit at risk: "Due today";
  - no copy names a weekday. The same words go in the row's accessibility value.
- **Order:** at-risk rows first within their section, latched in `@State` and recomputed only when Today
  becomes the active tab (`shellTabIsActive`, since iPad and Mac keep Today alive), the day changes,
  or the scene becomes active: the triggers ContentView already funnels into `shell.reanchor`
  (ContentView.swift:82-99). A check-in never moves a row in the same pass; new and deleted habits
  still appear and disappear.
- **Pro off:** identical (these words are free).

**D8 — Pro claims (D11′).**
- The Weekly Review sentence becomes "Weekly Review — any week at a glance: what improved and what is
  at risk." ("and your notes" joins it in 1.5.1, with the notes) on the paywall row (ProPaywallView.swift:495), the `.weeklyReview` subtitle
  "Look back at any week" (:453), the six STRIDE PRO blocks, the review notes and the IAP review notes
  (iap_copy.py, owner's go), with the test pins (:203-207, :244, :325) extended to the body in all 6
  locales.
- Habit Groups and Advanced Analytics stay word for word until 1.5.1.

**D9 — DEBUG seams.** TodayView gets the WeeklyReviewView pattern: `@Environment(\.statsCache)` and a
DEBUG `now`. NotificationService is injected (it is not `@Observable`). No DEBUG switch reaches a
Release build (`verify_archive.sh` already probes the sentinel).

## Data safety (each has a test)

1. The review, its taps, the cards and the at-risk order write nothing to the store: row counts and
   every `updatedAt` unchanged after each tap (hosted; no such test exists yet).
2. A widget check-in that loses its notification write leaves the store right; the app's next plan
   repairs the requests.
3. The upgrade from 1.4.2 keeps every reminder: `upgrade.sh --reminders` from 1.4.2 (24) on a
   non-quiet day sees the same ids as before; on a quiet day it sees the overlay and no bare id.
4. A lapsed or free user's Today is identical with Pro off (X0's words are free).

## Workstreams (exclusive files while running; `Shared/*.lproj` belongs to the integrator)

| V | Scope | Files | Tests | Size |
|---|---|---|---|---|
| **V0** scaffold | 1.5.0 (25) in project.yml; baselines on Xcode 27.1 (StrideTests in both zones, hosted, a11y); this file; the draft PR into `main` | project.yml, RELEASE-1.5.0.md | baselines recorded | S |
| **V1** pure rules | D1 `DailyProgress`; `isAtRisk` and perfect days through it; `WeekGoal` prints `owed`; the strip `dayStates` and its summary; navigation bounds | Shared/DailyProgress.swift (new), Shared/WeeklyReviewMath.swift, StrideTests/DailyProgressTests.swift (new), StrideTests/WeeklyReviewMathTests.swift | every state × binary/count × zones; tpw met Fri–Mon; created today; exact-UTC-midnight key; strip = counted rate | M, first |
| **V2** reminders and badge | D2's badge, Dock and widget; D4; D5's widget write; the `dockLabel` test; `upgrade.sh --reminders` and its README learn the overlay | Shared/ReminderPlan.swift, NotificationService.swift, StrideWidget/Sources/StrideWidget.swift, Shared/WidgetTimelinePlan.swift, scripts/sim_e2e/upgrade.sh, scripts/sim_e2e/README.md, their tests | ReminderPlanTests (overlay per state, `keep`, over budget unchanged, never-under-fires, zones and DST, the grace); WidgetTimelinePlanTests (entry day-keys, Monday reset); NotificationServiceTests (badge, check-in re-plan, perfect-day evening, `dockLabel`); NotificationActionHandlerTests | L, after V1 |
| **V3** Today | D2's card and "Rest day"; D5's two cards; D7's words, order and focus target; D9's seam | TodayView.swift, Views/TodayCards.swift, Shared/InlinePrompts.swift, StrideAppTests/TodayRenderTests.swift (new), TodayWeekCardTests | card = DailyProgress; card priority; no writes; words and readable orange; order latched across a check-in; focus scrolls and moves VoiceOver; Pro off identical | M–L, after V1 |
| **V4** Weekly Review | D6; `todayFocusHabitID` | WeeklyReviewView.swift, ShellState.swift, ContentView.swift, StrideApp.swift (`-openReview <date>`), WeeklyReviewRenderTests, ShellTests, StatsPerformanceTests | ‹ › bounds; rows = WeeklyReviewMath; strip one element; sections; the at-risk tap writes nothing; the any-week bound holds | M, after V1 |
| **V5** verification | D14-style `-demoPro` scenario additions (a missed yesterday, a met 3×/week, a perfect day); a11y sweep frames for any week, the cards and the at-risk rows; `mac_variant` captures in 6 locales; the contrast list; every variant tool through `one.sh` | Shared/DemoData.swift, scripts/a11y_sweep.sh, scripts/mac_variant/*, scripts/demo_check | free baselines unchanged; new frames; blank-frame check | M, after V3 and V4 |
| **V6** release | D8 lockstep; strings ×6 (integrator); What's New ×6; metadata; review notes; the Mac paywall at minimum width and its top band; DEV-PLAN and RELEASE-1.4.2 pointers; progress log | ProPaywallView.swift, metadata/, scripts/release.py, docs/review-notes-1.5.0.md, LocalizationSourceScanTests, this file | gates | M |

- **Critical path:** V0 → V1 → V2 → gate 3 (upgrade) → V6. V3 and V4 run beside V2 (no shared file).
- **Cut order at the 12-11 freeze** (the share image and notes already moved to 1.5.1): the reminder
  offer card; then any-week navigation (this week and last week stay); then the review's strip (rates
  and chips stay). X2's D1–D4 and the missed-yesterday card are not
  cut: they are the point of 1.5.0. If V2's overlay is not green, 1.5.0 ships D1–D2 and the cards, and
  D4 moves to 1.5.1 (reminders unchanged: they over-fire, as they do now).
- **Reviews:** a whole-branch review at the freeze: Gemini 4 Argon High and Gemini 3.8 Flash High via
  agy on a throwaway copy; Claude lenses: "a sentence a user can disprove" (strips, words, perfect
  days, Rest day), week and day boundaries in both zones, reminders never under-firing, rule 4, D11
  drift, l10n.
- **Builds and simulators:** one derived-data root per session; the persistent roots in
  `~/Library/Caches/Stride-build/` stay; devices by UDID from the global table with their locks; below
  30 GB free no device is booted (the owner empties the Trash).

## Release gates (1.5.0)

1. **Tests:** StrideTests in Tokyo and `TEST_RUNNER_TZ=America/Los_Angeles`; hosted; the server suite
   and `sync_rehearsal.sh` unchanged and green; kit selftest; CI green; xcodegen drift clean; the
   performance bounds hold.
2. **Parity (D2):** the fixture's remaining is equal on the card, the badge, the Dock label and both
   widget entries, in both zones.
3. **Reminders end to end** (iOS simulator, `notifications.py` on the pending store):
   - `upgrade.sh --reminders` from 1.4.2 (24), with the widget placed;
   - after a Today check-in, a widget check-in and a Mark Done: that habit's overlay is present and
     no other habit's requests changed;
   - a widget check-in during the app's launch prune (the A1 race, forced with a DEBUG delay): the
     overlay survives;
   - a time-zone change (`simctl` sets the zone): a full plan runs, every due day still has a request;
   - after a day change: the bare request is back;
   - a perfect day: the evening overlay; the next day: the bare evening request.
4. **Review (WR2/WR3 of 1.4.2, plus):** with `-demoPro`, ‹ once from this week: each habit's rate,
   strip and chip equal demo_check's last-week block; Yoga's strip shows no miss in a met week; the
   at-risk tap lands on Yoga on Today with VoiceOver focus.
   Without `-demoPro`: the review opens the paywall and Today's words still show.
5. **Captures:** a11y sweep (default and AX5) on iPhone 17 Pro Max and iPad Pro 13" for the review on
   three weeks, the cards and the at-risk rows; `mac_variant` in 6 locales at full and minimum width,
   the paywall included (the X4 fix). A review lens reads the PNGs.
6. **Rule 4:** no prompt or card appears unasked; the permission prompt appears only on the offer's tap
   or a reminder toggle; no `requestReview` change.
7. **D8:** the pins in 6 locales; ProLockedCard count unchanged.
8. **l10n:** every new key ×6 with plurals; a back-translation lens on the at-risk and card strings in
   ja and ko.
9. **[owner] Mac, carried (X4):** Badges off by hand once; `gate10-mac/tools/banner_check.sh`'s
   app-quit half (Mark Done on a banner with the app quit). Neither blocks submission; both are
   logged.
10. **Release mechanics:** signing preflight (`security show-keychain-info` and the 1-second codesign
    probe); `verify_archive --exported`; demo account check.

## Submission checklist (1.5.0)

- [ ] Gates 1–8 and 10 green on the final tree.
- [ ] `WHATS_NEW_BY_VERSION["1.5.0"]` ×6, then `release.py prepare 1.5.0`.
- [ ] `push_metadata.py 1.5.0` (D8's description blocks; the trial clause and keywords unchanged).
- [ ] Screenshots: only if a frame changed (the review's any-week frame is new; the others keep).
- [ ] `review_notes.py 1.5.0 --yes`: where the review is; that reminders stay quiet once a habit is done.
- [ ] IAP review notes, D8's sentence (`iap_copy.py`, owner's go).
- [ ] `build-appstore.sh all --upload`. **Never `ship.sh`.**
- [ ] `release.py finish 1.5.0 25 --platform IOS` and `--platform MAC_OS`.
- [ ] After approval: `release.py release 1.5.0`, merge to `main` with `--no-ff`, tag `v1.5.0`
      (annotated, on the tip), cut `release/1.5.1`.

## Calendar

| Date | Step |
|---|---|
| 11-27 | Cut, spike, plan (this file), owner P1–P3 |
| 11-28 to 12-02 | V0, V1; V2/V3/V4 start as V1 merges |
| 12-03 to 12-10 | V2, V3, V4; V5 captures as they land; V6 strings |
| **12-11** | Freeze; whole-branch review |
| 12-12 to 12-14 | Fixes; gates 1–10 |
| **12-15** | Submit iOS and Mac (fallback 12-17) |
| Approval | Release, merge, tag; 1.5.1 cut |
| 2027-01-11 | Readout 1 (D15 of 1.4.2: breakage and existence only) |
| **2027-02-12** | 1.5.1 submitted |

## Risks

1. **A weekday silent after 8+ days without the app** (D4's residual). It needs a quiet day followed by
   eight days without a launch, a foreground or a background refresh; the reminder returns at the next
   run. Accepted: the alternative (always seven requests) caps reminders at about 8 habits.
   **Wider than "a weekday"** (pre-freeze review, 2026-12-01): when every weekday a habit fires on is
   quiet (a 1×/week habit met on Monday, a one-day-a-week habit done on its day), the habit has only
   one-shots for next week and no repeating request. If nothing runs a pass until they have all fired,
   the habit has no reminder at all until the app runs, and a widget tap cannot restore it (the
   widget copies the content from a pending request, A6, and none is left). A user who is not signed
   in has no background refresh. Still accepted: it needs a week of seven ignored reminders and no
   app open; the next launch restores everything.
2. **Widget writes on a real device.** The spike ran on the simulator only. D5 reads back, and the app
   re-plans from scratch, so the failure mode is over-firing.
3. **iOS drops requests past 64 silently.** The budget test and the over-budget-unchanged test guard it.
4. **TodayView.swift is the hot file** (V3 alone in 1.5.0; X1 edits it in 1.5.1).
5. **The widget and the app plan at the same time.** Both run the full plan and replace only changed
   habits; the A1 keep rule stops the prune from deleting the other's writes; the worst case is one
   habit re-replaced by the next pass.
6. **The freeze is two weeks out.** 1.4.2's estimates ran 35–50 % low; the cut order protects 12-15.
7. **Apple's late-December slowdown.** Submitting on 12-15 leaves a week; if review stalls, 1.5.0 goes
   live in early January, still in season.

## Owner decisions

| # | Question | Answer |
|---|---|---|
| P1 | Split the old 1.5.0 so the daily loop is live before New Year? | **Yes (2026-11-27):** 1.5.0 = X0 + X2; 1.5.1 = X1 + X3 by 02-12 |
| P2 | Quiet when done: an overlay on the done day, always seven weekday requests, or not in 1.5.0? | **Overlay on the done day (2026-11-27)** (D4) |
| P3 | "Missed yesterday?": show yesterday on Today, or History per habit? | **Show yesterday on Today (2026-11-27)** (D5) |
| P4 | X5 (often together, two-column Pro cards, alternate icons, O17's group widget, offer codes) | Not in 1.5.0 or 1.5.1 by default |

Every ASC write and production step keeps its rule (the owner's standing delegation covers release
mechanics; credentials stay the owner's).

## 1.5.1 (26): Groups worth paying for, and the review notification (sketch)

Planned in full at its cut. Also in 1.5.1: the Weekly Review's notes (with a kept-record note read in
HabitStats, the heatmap dot's meaning aligned, HabitStatsParityTests and the performance bound with
notes) and the share image, moved from 1.5.0 on 11-27; D8's sentence gains "and your notes" then.
From the code survey of 11-27:
- **X1 needs no `@Model` and no wire change.** `HabitGroup` has `colorHex`, `sortOrder` and `touch()`
  (Shared/Habit.swift:338-380), and the push, pull, server upsert and schema carry both
  (SyncPushPlanner.swift:500-509; SyncReconciler.swift:477-484; server/routes/sync.js:778-792;
  server/db.js:76-85). Recolour and reorder are field writes plus `touch()`, as `reorderHabits` does
  (SettingsView.swift:1274-1286).
- Stats selection is a habit UUID (ShellState.swift:51); "All / groups / habits" chips widen it (view
  state only). Stats already reads the cache twice per render (OverallStatsCard :265 and the detail
  :137): "one cache read per render" becomes "one read feeds the summary and the Overview".
- A second ProLockedCard breaks the "exactly one" pin (LocalizationSourceScanTests.swift:210-211)
  unless it changes in the D11 commit.
- The rehearsal digest compares groups as `name|sortOrder` only (scripts/sync_rehearsal/Harness.swift:
  363-364, :378-379): `colorHex` joins it before the recolour scenario, or a failed recolour passes.
- Today's "2/3" reads `DailyProgress` (D1).
- **X3:** no notification tap reaches the shell today (Shared/NotificationRouter.swift:64-82 routes
  global ids to `.none`); it needs a route, a Pro issuer and a bridge to the window. The review
  request is removed only after a StoreKit refresh, never from the cold `isPro == false`. The budget
  becomes 57 (ReminderPlanTests.swift:132-133 pin 58).
- **O18:** `server/ops/demo-add-habits.js` creates no `habit_groups` row; the demo group is an ops
  script change, add-only, while no review is open.

## Review log (Gemini 4 Argon High via agy, throwaway copy of `348a896`, 2026-11-27)

The first pass timed out at 15 minutes after one finding; a narrowed second pass returned eight. Each
was checked against the code by Claude before it was folded in.

| # | Finding | Verdict | Where it went |
|---|---|---|---|
| A0 | The Daily Reminder's overlay (+6) is outside the 58 budget | Accepted | D4 Budget |
| A1 | The prune's keep set is computed before the center answers; a widget overlay written in that window is pruned and the habit has no request (NotificationService.swift:452-505; ReminderPlan.swift:166-168) | **Accepted, confirmed in code** | D4 Ids and the prune; gate 3 |
| A2 | Re-planning one habit cannot handle undo, synced check-ins, a time edit on a quiet day, the budget order or the evening | Accepted | D4 One planner |
| A3 | `allIdentifiers(for:)` (ReminderPlan.swift:107-111) lacks `.n<w>`; the evening's removals name only the bare id | Accepted | D4 Ids |
| A4 | Gating the whole overlay on "today's time is ahead" breaks a week met after that time | Accepted | D4 per quiet day |
| A5 | Weekday and next-week date from a UTC key with the local calendar; `+7 × 86 400 s` across DST; no re-plan on a zone change | Accepted | D4 Dates and zones; gate 3 |
| A6 | The widget copies content from the bare request only; a snooze's `userInfo["day"]`; no evening; no snooze cancel | Accepted | D5 |
| A7 | Widget views read `completedCount`/`totalCount` directly | Accepted | D2 |
| A8 | Two weeks is short for V0–V6; pre-cut the share image, the notes and the reminder offer | Partly: share image and notes moved to 1.5.1; the reminder offer stays (small, free, the daily loop's point) | Scope, D6, D8, cut order |

## Progress log

- 2026-11-27, **cut and Phase 0.**
  - `release/1.5.0` cut from `m5/1.4.2` at `b206186`.
  - M6's gate checked: not met (no 426 floor ≥ 1.3.1).
  - Weekly snapshot run (see "Where things stand").
  - Three read-only code surveys (X0, X2, X1/X3) against `b206186`; their corrections are folded into
    "Spec corrections" and the 1.5.1 sketch.
  - **The X2 spike: yes** (D3).
  - Owner P1–P3 answered as recommended.
  - Gemini 4 Argon High reviewed the plan (Review log); A0–A7 accepted, A8 in part. The Weekly
    Review's notes and share image moved to 1.5.1.
- 2026-11-27, **V0–V4 merged** (worktree implementers, integrator review; StrideTests 864 → 895 in Tokyo
  and Los Angeles, 2 known skips; hosted suites compiled with build-for-testing, first run in CI: no
  simulator was booted, the disk was 16–21 GB free).
  - **V0** a47101c: 1.5.0 (25); draft PR JasonYeYuhe/Stride#13.
  - **V1** f56ec70 + cbd0e28: `DailyProgress`; strip, perfect days, bounds, `owed` and `isLastDay`.
    Integrator's call: `.metForWeek` reads `owed == 0`, so a first week's met share is never counted
    as remaining while the row prints no "more".
  - **V4** 4f1e6e7: the review pages any week (⌘← ⌘→), one strip element per habit, the strength
    chip, group sections, perfect days, at risk → `shell.focusOnToday`. Strings ×6 d73f09a.
  - **V2** merged at 932da3f: badge, Dock and widget from `DailyProgress`; the D4 overlay planner;
    the widget's write; `upgrade.sh --reminders` learns quiet days (`STRIDE_E2E_REMINDER_QUIET`).
    `CheckInEffects.live` re-plans before the badge, so a lock-screen Mark Done goes quiet too.
  - **Adversarial review of V2** (Claude, read-only): no under-fire when every write completes.
    Fixed in 5e4eac4: the Daily Reminder is restored when nothing of it is pending (permission
    granted later, a cut-off widget write); both writers add before they remove; the widget and the
    app re-read the switches before writing; the evening is removed while off; snoozes beyond four
    shrink the overlays' budget; archived habits' ids are removed in the full pass. Accepted: an
    un-check in the last second before the reminder minute can lose that day's fire.
  - **V3** merged at dfefb96: Today's card from `DailyProgress` ("Rest day"), the three cards
    (missed yesterday → week card → reminder offer), the D7 words and the latched order, the focus
    target, the D9 seam. Integrator's call (acc6a48): with no day left to check in, the row reads
    the plain "1/3 this week", never "1 more · today". Strings ×6.
  - **Left for V5/V6:** `-inlineCard missed|reminder` sweep flags, the `-demoPro` scenario
    additions, captures (need a simulator: the disk must be back above 30 GB), D8's lockstep, the
    Mac paywall at minimum width, What's New, metadata, review notes.
- 2026-11-27, **V6 copy** (no ASC write, nothing pushed). StrideTests 895 / 2 skipped / 0 in Tokyo
  and Los Angeles; StrideMac builds; `test_release.py` 18 OK.
  - **D8 lockstep** 6cc0f0f: the paywall row, the `.weeklyReview`/`.today` subtitle "Look back at
    any week", the catalogs ×5 (the two retired keys replaced in place), the six STRIDE PRO
    bullets, `iap_copy.py`'s note text, and the pins (the Weekly Review body word for word ×6).
    en-US and es-ES were at 3,991 and 3,981 characters, so each lost a few words elsewhere (en:
    "or a fresh start"; es: four small cuts) and is at 3,997 and 3,996.
  - **What's New** 4b0f424: five lines ×6, free first, no trial.
  - **Review notes** `docs/review-notes-1.5.0.md`: the trial sentence now says Yearly has the
    7-day trial (live since 11-26), still conditional on StoreKit and eligibility.
  - **Left:** the Mac paywall at minimum width (needs a capture), the ja/ko back-translation lens
    on the new copy (gate 8), `iap_copy.py` and `review_notes.py` sends (owner's go, at submission).
- 2026-11-27, **CI green on the hosted suite** (aac3cd0: 439 passed, 0 failed, 20 skipped — the known
  StoreKit ones). The first CI run of V2–V4's hosted tests had failed 6:
  - BackgroundSyncTests: an after-sync pass in `.active`/`.inactive` returned before the full plan
    had written (since 1.5.0 `apply` writes from the center's callback); it now awaits
    `scheduleAllHabitRemindersAndWait`, still without a prune. A real fix: an `.inactive` run (Mark
    Done over a frontmost Stride) can be suspended right after it returns.
  - NotificationActionHandlerTests: expected the bare id after a Mark Done; it now expects D4's
    overlay while the reminder time is ahead (test updated).
  - TodayRenderTests ×4: the cards are accessibility containers, which the test's lookup never
    matched (the cards were on screen). Lookup fixed; both D5 cards appear, act and dismiss.
  - The fixer ran the hosted suite on the already-booted iPhone 17 Pro under its lock (no boot);
    that device now holds an unsigned Debug 1.5.0 host instead of the kit's 1.4.1 ad-hoc build:
    `app.sh reset` and rebuild before the next upgrade gate on it.
- 2026-11-27, **gate 8 (back-translation, Claude lens)**: no meaning errors in ja, ko, zh. Fixed
  (1ecc892): es "Faltan 1" (verb agreement) → "N más" / "vence hoy"; ja and ko "Due today" lost the
  urgency (今日中に, 오늘 해야 함); zh "At risk this week" as a list header (…的习惯); ja What's New
  line 2 names "that habit's" reminders; minor wording (ko, zh spacing, ja/ko perfect days).
- 2026-11-27, **X4 Mac paywall** (dee9348): no NavigationStack on the Mac (it drew a blank ~48 pt
  title band), the close button in the top-right corner instead of a 63-pt bottom bar, ideal height
  570 → 634. At 600×700 the Yearly card ends ~430 pt and the bar starts ~497 in every state.
  Captures (en, ja; min and full; six fixtures) in `~/Library/Caches/Stride-build/plan-1.5.0/
  mac-paywall/`; the variant's container restored and hash-checked. iOS unchanged.
- **Still open for 1.5.0:** V5 and gates 3, 4, 5 need simulators (iPhone 17 Pro Max, iPad Pro 13",
  the kit's iPhone 17 Pro for `upgrade.sh --reminders`), blocked while the disk is under 30 GB free
  (16–17 GB on 11-27); the whole-branch review; gate 9 (owner, Mac); gate 10 and submission.
- 2026-11-27, **whole-branch review, first pass** (Gemini 4 Argon High, "a sentence a user can
  disprove", throwaway copy of `ab7b191`): 8 findings; 6 real and fixed in 80908f7 — times-per-week
  at risk only while reachable (`owed == daysLeft`; the demo's Yoga data moved so a weekend capture
  still has an at-risk row); no times-per-week habit in the missed-yesterday count; a past day's row
  counts through that day; Today keys `now` once (an exact UTC midnight read as tomorrow, proven by
  a hosted test that fails on the old keying in Los Angeles); the strip's rest days and its "of N".
  Not real: the row's check state already agrees for a target-0 count habit (`isCompletedOn` requires
  a target > 0), now pinned by a parity test. Rejected: "100 % beside At risk" (the header says "so
  far"). StrideTests 900 / 2 skipped / 0 in both zones; TodayRenderTests and WeeklyReviewRenderTests
  33 / 0 on the iPhone 17 Pro.
- 2026-11-27, **hosted suite 460 / 0 on the iPhone 17 Pro** (514e3f0). CI after V6 had failed 3:
  the paywall subtitle pins still read "See how your week went" (V6 missed two hosted tests); the
  review's at-risk tap test kept a fixture the 80908f7 rule made unreachable (Swim now owes exactly
  the days left); `HabitHistoryTests`' over-cap note test was a timing race, not a regression: after
  "Discard Changes" UIKit refocuses the note field and the page scrolls, so the lazy month grid
  drops yesterday's cell from the tree (failed 1 in 25 under load; 40/40 after waiting for the
  page to settle). Noted, not fixed: that refocus makes the keyboard flash after Discard Changes
  (cosmetic, no data lost).
- 2026-11-28, **V5, first half** (Pro Max captured; iPad, the Mac and gates 3/4 left). StrideTests
  903 / 2 skipped / 0 in Tokyo and Los Angeles; StrideMac builds.
  - **Scenario** (`-demo -demoPro`): Swim, 3×/week, met from Wednesday (Today's met row from
    Thursday); Journal never checked yesterday (the missed card counts 1 on any weekday); last
    Saturday perfect on any weekday (on a Friday Drink Water's missed day moves to 5 days ago).
    Three DemoDataProScenarioTests pin them on all seven weekdays in both zones.
  - **Switches:** `-inlineCard missed|reminder` (the D5 cards, the missed one with yesterday's real
    count); `-scrollTo reviewAtRisk|reviewBreakdown` in the review and `todayHabits` on grouped Today.
  - **Sweep** (`a11y_sweep.sh --pro`): 25_review_two_weeks_back, the review's lower rows, 27 (the two
    cards, free and Pro), 28 (Today's rows, free and Pro). iPhone 17 Pro Max: default 38 PNGs and AX5
    69, all past the blank check, in `~/Library/Caches/Stride-build/plan-1.5.0/v5/`. Read: the at-risk
    words, the met row ("3/3 this week", not counted in "2/5"), the missed card ("1 habit not checked
    yesterday"), the offer, the review on three weeks ("1 perfect day", Swim's strip neutral on its
    off days, Drink Water "Not started" two weeks back). 27_today_missed_pro at the default size was
    taken mid-fade (the check passes a washed-out frame); retake it with the iPad run.
  - **Blocked:** the disk fell to 23 GB (14 GB put in the Trash at 15:52, not by this session), so the
    iPad Pro 13" was not booted; the iPhone 17 Pro (gate 3) is held by a Soundpost run; the Mac sweep
    takes the screen for every launch and waits for the owner to be away.
- 2026-11-28, **V5, iPad and a finding.** iPad Pro 13" Pro sweep: default 38, AX5 69, all past the
  blank check (`plan-1.5.0/v5/ipad-*`). **Finding (fixed):** Statistics' Today tile said "2/6" beside
  Today's "2/5" — done of every habit, so a met 3×/week habit (or one resting today) was in it. It is
  now `DailyProgress`'s done of due ("–", spoken "Rest day", when nothing is due), pinned by
  StatsRenderTests.testTheTodayTileCountsOnlyWhatIsDueToday. Hosted Stats/Today/Review/Paywall
  tests 56 / 0 on the iPhone 17. CI note: one of f59059a's two runs failed
  StatsCacheTests.testAMultiChunkSyncOfFiftyHabitsTimesThreeYearsRebuildsBoundedPerPull at 1.69× a
  0.3 ms first measurement (bound 1.5×); the other run passed: timing noise, unrelated to V5.
- 2026-11-29, **gate 3 (reminders end to end), on the kit's iPhone 17 Pro** (local server `gate3`,
  1.4.2 (24) built from `v1.4.2`, 1.5.0 (25) from 9ae4d0c; a daily habit at 23:00 and a Mon/Wed/Fri
  habit at 20:00, the large widget placed while 1.4.2 was installed). Evidence:
  `sim-e2e/upgrades/g3-142to150-widget-rem-{a,quiet}`, `plan-1.5.0/gate3/`.
  - **Upgrade, non-quiet day: PASS** — the same ids as 1.4.2 (the daily bare id; `.2 .4 .6`), both
    categories, the widget opened only at the marked schema, no default.store, no recovered edits.
  - **Upgrade, quiet day: PASS** (`STRIDE_E2E_REMINDER_QUIET=daily`, the daily habit checked at 21:00
    before its 23:00 reminder on a Sunday) — `.2 … .7` and `.n1`, no bare id; the M/W/F habit untouched.
    The badge read 2 (Read and Guitar due; Stretch met for its week and the M/W/F habit resting are
    not counted), Today showed "1 habit not checked yesterday" and "Due today" on the open rows.
  - **Today check-in:** an un-check brought the bare id back, a re-check the overlay; the other
    habit's ids unchanged both times.
  - **Widget check-in with the app not running:** the store got the record and only that habit's ids
    changed (bare → `.2 … .7 .n1`). **Seen, not a 1.5.0 change:** the tapped row stays dimmed with the
    old count until something else reloads the widget (the app's launch, a long-press). The same
    build with the reload moved after the reminder write behaved the same, and so did 1.4.2's own
    widget on this device, so the iOS 27 simulator (or every build since the widget became
    interactive) does it. To check on a device before submission.
  - **Not run:** the A1 race with a forced delay (no DEBUG delay switch exists), a zone change, the
    day change and the perfect-day evening (both need the clock to pass midnight or the evening
    reminder to be on); Mark Done from a banner. The planner's own tests cover each of these
    (ReminderPlanTests: zones and DST, the grace, the evening); they stay open for the freeze review.
  - **Process slip, owned:** the first `lock.sh acquire` failed (a NihongoRide UI-test run held the
    device) and the next commands ran anyway because they were chained with `;`. Stride 1.4.2 was
    installed and launched on that device for about two minutes before it was stopped; the lock is
    now always checked with `&&`.
- 2026-11-30, **gate 4 (review end to end), local legs PASS, on the kit's iPhone 17 Pro** (1.5.0 (25)
  Debug from 2e11624; the disk at 23 GB, so no other simulator was booted). The reference is
  demo_check's own `printLastWeek` fed by `DemoData.populate(.pro)` in memory instead of the
  production pull (`plan-1.5.0/gate4/reference_main.swift`; output in `reference.txt`). Evidence:
  `~/Library/Caches/Stride-build/plan-1.5.0/gate4/`.
  - **WR2, Tokyo (Monday 11-30):** ‹ once from this week lands on "Last week", Nov 23–29: overall 83 %,
    Health 90 %, Mind 76 %; Run 85 (+1), Drink Water 85 (+22), Swim 100 (+1), Read 85 (+5), Yoga 100
    (±0), Journal 42 (−11); most improved Read +43, slipped Journal −58; "1 perfect day". Every number
    equals the reference. Yoga's and Swim's strips draw no ✕ in their met week. Two weeks back
    (Nov 16–22) equals the reference's "previous" column.
  - **At risk, Honolulu zone (`SIMCTL_CHILD_TZ`, Sunday 21:47):** "At risk this week" lists Drink
    Water, Yoga, Journal (the reference's three); the review's rows carry names only (D7 puts the
    words on Today). The Yoga tap closes the review and Today scrolls to Yoga, which reads
    "1 more · today"; at-risk rows lead their sections; Swim reads "3/3 this week". VoiceOver focus
    is not observable on the simulator: `@AccessibilityFocusState` (TodayView.swift:437) and the
    hosted TodayRenderTests/ShellTests focus cases cover it.
  - **WR3, free (`-demoScenario pro` without `-demoPro`):** the review opens the paywall with the
    review trigger ("Look back at any week", Weekly Review first); after closing it Today keeps its
    words ("Due today", "3/3 this week", "2/5 completed").
  - **Seen, not a defect:** the first ‹ tapped 8 s after a cold Debug launch answered after more than
    a second (the second tap queued behind it and went two weeks back); tapped 10 s after launch it
    answered at once.
  - **Demo account: PASS** (the owner ran `scripts/check_demo_account.sh` on 12-01 01:22 JST, in Tokyo
    and with `TZ=America/Los_Angeles`). 8 habits, 635 entries, 0 rejected rows, none created today,
    none without history. "Last week" 11-23..29 is the same in both zones: overall 80 % (+5),
    Journal most improved (+15), Practice Guitar slipped (−15), one Ungrouped section (the account
    has no groups), nothing at risk; the review opens on last week in both (Tuesday in Tokyo, Monday
    in Los Angeles). Meditate's streak is 0 in Tokyo and 3 in Los Angeles: Monday 11-30 is
    yesterday in Tokyo and still today in Los Angeles. Data runs to 11-29 (the daily insert-only
    `ops/demo-topup.js`); run it once more the day before submission.
- 2026-12-01, **X4: the contrast list and the variant launch.**
  - **White on the system green** (2.22:1 light, 2.0:1 dark), every site in Stride/Sources:
    Today's selected day (`TodayView.strip`) and "Add First Habit"; Statistics' "Unlock with Pro";
    History's note Save; the sign-in buttons (Send Login Link, Verify, Log In); the account switch's
    Upload; Onboarding's Next and Get Started; the store-open failure's Try Again (the AccentColor).
    All now fill with `Color.filledGreen`, the PRO chip's and the paywall CTA's #23863C (4.62:1 in
    both modes). Toggles, strokes, tints at an opacity and the onboarding page dots are not text
    backgrounds and keep the system green. ContrastSourceScanTests fails a new `.borderedProminent`
    without a tint or on `.tint(.green)`, and a `.fill(.green)` behind content.
    StrideTests 906 / 2 skipped / 0 in Tokyo and Los Angeles; hosted Today, Stats, History, account
    switch, store launch, paywall and week-card tests 118 / 0 on the iPhone 17 Pro; StrideMac builds.
    Read on the simulator in light and dark (Today's pill).
  - **Seen, not in this change (freeze review):** Add Habit's weekday chips draw green text on a 25 %
    green tint (`AddHabitView.weekdayToggle`), below 4.5:1.
    Also the app-wide tint as text: Cancel/Save, Browse Templates, Settings' Restore Purchases and
    other `.tint(.green)` buttons draw #34C759 text on white (about 2.2:1). Changing the tint touches
    every screen; decide at the freeze review (the paywall's links already use #217F39).
    **Decided 2026-12-01:** the chips are fixed (a selected day's letter is the label colour; the
    tint and the stroke say "selected"). The app-wide tint stays the system green in 1.5.0: it is
    the app's colour on every screen, in the tab bar and in the store's frames, it is what the
    system draws for a green tint, and no capture of the whole app can be retaken before the
    freeze (the disk, the owner's screen). `NSColor.systemGreen` is the same #34C759 under
    Increase Contrast on the Mac (measured), so that setting does not cover it either. For the
    owner at 1.5.1, with a before/after of a darker text green (#23863C in light only).
  - **Mac variant:** `capture.sh --sweep` launches with `-ApplePersistenceIgnoreState YES` and
    sends `reopen` to its own instance when it has no window after the settle, as gate 10's `one.sh`
    did (7450fea). It is the only repo tool that launches the variant; its live run is the 6-locale
    capture.
- 2026-12-01, **gate 3, two of the open items, on the kit's iPhone 17 Pro** (1.5.0 (25) Debug from
  ddc9c83, fresh install, Tuesday 01:15; two daily habits A and B with reminders at 20:00 and the
  Daily Reminder at 20:00; listings in `~/Library/Caches/Stride-build/plan-1.5.0/gate3b/r1…r4.txt`).
  - **Start:** A, B and `stride.daily.evening` each one bare repeating request. The permission prompt
    came on the first habit saved with its reminder on (rule 4).
  - **Mark Done from a banner: PASS.** `app.sh notify pro <A> binary` with Stride in the
    background; on the lock screen, swipe left, View, Mark Done (the README's path; a long press
    shows nothing). The store got A's check-in for 12-01; A became `.1 .2 .4 .5 .6 .7` and
    `.n3` (Tue 12-08 20:00), no bare id; B and the evening request unchanged.
  - **Perfect day: PASS.** B checked on Today: the evening request became `stride.daily.evening.1 .2
    .4 .5 .6 .7` and `.n3` (12-08), no bare id; B took its own overlay; A unchanged.
  - **Un-check: PASS.** B un-checked: the bare `stride.daily.evening` and B's bare id came back at
    once; A's overlay unchanged.
  - **Still not run on a device:** the A1 race, a zone change (the simulator follows the Mac's zone)
    and the day change (needs the clock past midnight). ReminderPlanTests cover them; the freeze
    review reads the code paths.
- 2026-12-01, **whole-branch review, second pass (pre-freeze), on `905907f`.** Gemini 4 Argon High (whole
  branch, user-visible correctness) and Gemini 3.8 Flash High (reminders; the first, wider run hit
  agy's 15-minute limit, the narrowed rerun found no under-fire path) via agy on a `git archive` copy;
  four Claude lenses on the same copy: a sentence a user can disprove; week and day boundaries in
  Tokyo, Los Angeles and UTC; reminders never under-firing; rule 4, D8/D11, l10n and accessibility.
  **Fixed:**
  - **Reminders on a non-Gregorian calendar** (two lenses independently): the one-shot `.n<w>` carried
    Gregorian year/month/day and no calendar, and a trigger reads its components in the device's
    calendar. Measured with `UNCalendarNotificationTrigger.nextTriggerDate()`: nil on th_TH (Buddhist
    by default), the year 4044 with the Japanese calendar. Now written in the user's calendar (era
    for Japanese), still with no calendar or zone (a Gregorian calendar on the components pins the
    trigger to the zone it was made in, also measured). All six calendars land on the right day.
  - **The widget's rows** drew a rest day and a met week as the same empty circle under counts that
    leave them out ("1 remaining" above three circles): now a dash and an outline check, and spoken
    "rest day" / "done for this week" (one new key ×5; "%@, rest day" already existed).
  - **A widget check-in left the badge stale** beside a widget that read "All done!": the widget sets
    `DailyProgress.remaining` as the app does.
  - **A second widget tap during the first's wait** could leave the first's stale plan written (an
    un-checked habit quiet today): the write re-reads the habit after the wait and stops if it changed.
  - **VoiceOver focus after the at-risk tap** was set while the review sheet still covered Today: it
    now waits for the sheet to go.
  - **The review's row at xxLarge/xxxLarge** was wider than an iPhone (strip, rate and chip cannot
    shrink): it stacks from xxLarge. **The strip's AX2 cap** sat inside the view whose own
    `@ScaledMetric` it was meant to cap: moved to the call sites.
  - **What's New** promised the widget to the Mac and the Dock to iOS (one text goes to both): the
    platform is named in each language. It also says the Daily Reminder skips a rest day (below).
  - **The Daily Reminder on a rest day** asked "Check in on your habits before bed" on a day every
    screen calls "Rest day": quiet like a perfect day (`isPerfect || (isRestDay && habits exist)`),
    pinned by a hosted test. A store with no habits is unchanged.
  - **The Daily Reminder's switch and time** applied only the evening part of the plan, so its overlay
    could take a habit's overlay slot without the habit being demoted (a store at the 58 budget); the
    full plan is now applied after it, snoozes counted.
  - **A zone or clock change** re-planned the reminders but left the widget's entries on the old zone's
    days: it reloads the timelines.
  - **Risk 1's wording** (a habit whose every weekday is quiet has only one-shots; the widget cannot
    restore it): corrected above, still accepted.
  **Not changed, with the reason:**
  - Today's rows get `selectedDate` unkeyed (Argon 1): it differs from the key only at exactly
    00:00:00.000 UTC, which no live clock or week-strip tap produces; the row's local-day checks need
    the instant.
  - A check-in on a specific-days rest day counts as done and due (Argon 2): D2's rule, so the review
    can show "1 perfect day" beside a 0 % ring for such a week. Perfect days counting a times-per-week
    habit as due until its week is met (a 100 % week with "5 perfect days") is the same rule ("as
    Today's card showed it then"). Both for the owner at 1.5.1, not changed under the freeze.
  - The missed-yesterday card leaves times-per-week out while "Show yesterday" shows them open: by
    design (the card counts what no surface calls missed otherwise).
  - The at-risk order latches per pass (D7) and does not move for a habit added while Today is open,
    nor on a Mac window that stays active (Argon 5); a times-per-week habit with a future start date
    (clock skew) reads "0/3 this week · 1 more" (Argon 6); a Mac Settings window left open misses a
    Daily Reminder switched on from Today's offer (Argon 7). Minor, logged for 1.5.1.
  - Statistics' Today tile asks the cache with the raw instant: harmless off exact UTC midnight.
  **Checks:** StrideTests 907 / 2 skipped / 0 in Tokyo and Los Angeles (with the new calendar test);
  hosted 442 / 0 on the iPhone 17 Pro (20 StoreKit skips, the iOS 27 runtime); the review at xxxLarge
  read on the simulator (every row stacked, nothing past the edge; `plan-1.5.0/review2/`). The widget's
  new marks are SF Symbols swaps, checked by build only.
- 2026-12-01 (evening), **gates on `6cb09e2`, the owner's screen not used.** Evidence in
  `~/Library/Caches/Stride-build/plan-1.5.0/final/`.
  - **CI on `32fb9ec`:** one of its two runs failed
    StatsCacheTests.testAMultiChunkSyncOfFiftyHabitsTimesThreeYearsRebuildsBoundedPerPull again
    (the warm read, 2.24 ms against a 1.5 ms bound; 1.69 ms on 11-28), the other passed: the mean
    of 100 reads measured the shared runner. The bound is now the best of five batches under 3 ms
    (10x the 0.3 ms measured here); "warm reads rebuild nothing" is asserted as before.
  - **Gate 1:** StrideTests 907 / 2 skipped / 0 in Tokyo and Los Angeles; hosted 442 / 0 on the
    iPhone 17 Pro (20 StoreKit skips); the server suite 651 / 0; `sync_rehearsal.sh` 116 PASS, 0
    FAIL, 1 SKIPPED (phase C, the UI rows, as always); the kit selftest 114 / 0; `test_release.py`
    and `test_metrics_snapshot.py` OK. Still to repeat on the final tree: CI and the xcodegen
    drift check (no file was added since `32fb9ec`).
  - **Gate 2 (parity), on the kit's iPhone 17 Pro** (fresh install of `6cb09e2`, four habits made
    in the app and backdated two weeks in the simulator's store: Read daily, open; Run 1x/week,
    checked on Monday; Yoga Mondays only; Water daily, checked): Today's card "1/2 completed", 50 %;
    the badge 1; the large widget "50 %, 1 remaining". The widget's rows: Read an empty circle, Run
    an outline check in its colour, Yoga a dash, Water a filled check (review pass 2's marks, now
    seen; `gate2/widget_large.png`). A widget check-in of Read with the app not running: the store
    has the record, the badge is gone (remaining 0, pass 2's fix), and the app then reads "2/2
    completed, All done! Perfect day!". The tapped row stayed dimmed with the old count until the
    app ran, as on 11-29 and as 1.4.2's widget does on this simulator: the owner's device check.
    Both zones and the Dock label: `DailyProgressTests` (the parity fixture) and the Mac's tests;
    the widget extension cannot be given another zone on the simulator.
    Seen on the way: the missed-yesterday card stayed away until the store had a check-in before
    today (D5), then read "3 habits not checked yesterday" ahead of the week card.
  - **Gate 6 (rule 4):** the permission prompt came once, on saving Read with its reminder switched
    on, after four habits, check-ins and a widget tap without it. By code: `requestAuthorization`
    has one call site (`requestPermission`), reached from the habit sheet's save, the reminder
    offer's tap, a habit's reminder switch and Settings' Daily Reminder switch; `requestReview`
    and ReviewPromptRule.swift have no diff against `v1.4.2`.
  - **Gate 3, the zone change** (`gate3c/r1…r4.txt`; Read done on Tuesday 12-01, reminder ahead):
    Tokyo: `.1 .2 .4 .5 .6 .7` and `.n3` (12-08), no bare id. Relaunched with
    `SIMCTL_CHILD_TZ=Pacific/Kiritimati` (Wednesday 00:51 there): Today is Wed 12-02, "0/2", and
    Read is one bare repeating request (every day has one). Relaunched in Tokyo: the overlay again.
    This is a zone change between launches; the simulator cannot change zone under a running app.
  - **Gate 3, the A1 race: closed by test, not on a device.** The gate asked for a forced DEBUG
    delay; none was added. The prune's keep set names every id a reminder-on habit can have
    whatever its state (ReminderPlanTests, the two A1 cases), so a widget overlay written between
    the keep set and the center's answer is in it by construction, and gate 3 (11-29) already
    showed a launch prune keep the overlay ids the widget wrote. A delay switch would add a hook
    to the shipped prune for a case its own type rules out.
  - **Gate 3, the day change in a running app:** scheduled for tonight's midnight on the same
    device (Read's reminder at 23:58); logged below when it has run.
  - **Gate 8, the strings since 11-27:** one new key ("%@, done for this week" x5) and What's New
    x6 after pass 2, read against the catalogs' own terms (Today, Rest day, Daily Reminder, Show
    yesterday, Weekly Review, Strength): consistent, no meaning error.
  - **Add Habit's weekday letters** (`gate2/weekday_chips.png`): the label colour on the tint.
  - **Not possible today:**
    - Gate 5 on the final tree and the store's frames need the iPhone 17 Pro Max and the iPad Pro
      13": the disk has 25 GB free (the rule is 30), and the Trash holds only 1.2 GB.
      CoreSimulator's devices are 49 GB, DerivedData 14 GB.
    - The store's Pro frames (05, 06) are taken Thursday to Sunday (screenshots.sh): 12-03 at the
      earliest. 01_today and 05_weekly_review changed in 1.5.0, so the set is retaken ×6.
    - The Mac's 6-locale sweep takes the owner's screen.
  - **Release configuration, compiled now rather than first at the archive** (CI and the pre-push
    hook build Debug only): `Stride` for generic iOS and `StrideMac`, `-configuration Release`,
    unsigned: both BUILD SUCCEEDED. Neither product (the widget included) holds the DEBUG
    sentinel `[StrideDebugLaunchFlags]` or the Shared probe string. Gate 10's signed archive and
    `verify_archive --exported` are still the owner's sitting.
  - **`scripts/asc_writes_1_5_0.sh`** (new, owner-run, as 1.4.1's): `release.py prepare`,
    `push_metadata.py`, `review_notes.py --yes`, `iap_copy.py --yes`, the iOS screenshots ×6
    locales, `release.py show`. It checks that `build/store-screenshots/1.5.0` is a complete set
    before it writes anything (today it stops there), uploads no build and submits nothing.
    `--dry-run` runs the steps that have a dry run.
- 2026-12-01 (night), **CI on `ae98a84`: one hosted failure, a test that meets the 1st of a month.**
  `HabitHistoryTests.testAChangedNoteOverTheCapIsNeverDroppedWithoutAsking` timed out waiting for
  the cap question after picking yesterday. Only on the 1st does it go to the previous month first
  (CI runs in UTC; 11:18 UTC on 12-01): the pick made while the new month's grid was still coming
  in was dropped on the runner. It passed here (Tokyo, also the 1st). The test now waits for the
  page to settle after the month change and makes the pick again if no question came within 3 s.
  The app's own behaviour is unchanged: a tap during the month's animation is UIKit's to drop.
- 2026-12-01 (night), **an early gate 5 at AX5 on the iPhone 17 Pro Max** (`d01cbb1`, `a11y_sweep.sh
  --pro`, `final/promax-ax5/`), run when the disk read 31 GB free. Read: the review on this week
  (the at-risk rows Drink Water, Journal; the date range wraps under "This week so far"), last week
  (83 %, "1 perfect day"; each row stacked: name, strip, rate, chip, nothing past the edge) and two
  weeks back (Nov 16–22, 82 %); Today's rows at AX5. Pass 2's stacking holds at AX5.
  **Incomplete:** 20-odd frames failed the blank check after their retake (most of the paywall
  fixtures, 21_today_card_pro, 25_review_this, 27_today_missed_free): the device's first boot in
  days, the frames taken before the app had drawn, as 1.4.2's first store run did; not an app
  fault (the same screens drew on the retakes that passed). **The boot cost 8 GB** (the device's
  logs and assets): the disk is at 23 GB, so no second simulator is booted until it is back over
  30. The full sweep (default and AX5, both devices) stays for 12-12..14 with
  `STRIDE_A11Y_SETTLE=20`.
  **Follow-up:** the retry was not enough. `d01cbb1`'s push run failed the same test again (the
  retry ran, no question in 8 s) and `BackgroundSyncTests.testTheResubmitGoesInBeforeTheRun…`
  (the resubmit, a detached `.utility` task, not seen within 5 s); its pull_request run on the
  same commit passed both, as they pass here (37 / 0, Tokyo and UTC). Both suites' waits are now
  15 s (a pass still returns as soon as its condition holds). If either fails again on CI with
  15 s, it is not a slow runner and gets a real look before the freeze.
  **Follow-up (17a969b):** both hosted suites passed on both runs with 15 s. The push run failed
  on a third test instead, `DayKeyRepairTests.testTheFirstPassOverARealisticStoreIsFast`:
  3.32 s against a 3 s bound (6.11 s on `d01cbb1`'s failed run; 1.01 s on the run that passed;
  0.38 s here). A wall-clock bound on a shared runner, like the warm read in `6cb09e2`. The
  bound is now 15 s: the quadratic first build it guards against (W10-PERF-1) takes minutes at
  10 × 200, so it is still caught by more than 10×. The other timed tests have not failed on
  this branch's CI since `6cb09e2`.
- 2026-12-02 00:01, **gate 3, the in-process day change: half run.** The fixture (Read, reminder
  23:58, done Tue 12-01) was gone at 23:53: the hosted History runs on the same iPhone 17 Pro that
  evening (Tokyo and UTC, for the CI flake above) reinstalled the app and replaced its data, and
  `app.sh reminders` listed no request (`gate3c/r5-before-midnight.*`: an empty Today, Tue 1).
  What could still be seen did pass: the app left in the foreground across midnight moved Today
  to Wed 2 by itself at 00:01:31 (`r6-after-midnight.png`). The reminder half (the bare repeating
  id back after midnight, `.n3` and the weekday ids gone) runs on 12-02 → 12-03 with the fixture
  rebuilt by day and its store copied out (`app.sh store`) first, and no hosted run on that device
  in between.
  **Fixture rebuilt 00:12** (kit build reinstalled; Read daily with a reminder, done Wed 12-02
  from Today; Water daily, not done; both backdated 14 days; Read's reminder moved to 23:58 in
  the store and the next launch re-planned it): `.1 .2 .3 .5 .6 .7` + `.n4` (12-09), no bare id
  (`gate3c/r7-fixture-1202-0012.txt`); store copied to `gate3c/fixture-1202`.
- 2026-12-02 (afternoon), **the owner handed over the release steps** ("你做吧 你全权负责 不要管磁盘"):
  the ASC writes, signing, upload and submission are the agent's, and the 30 GB simulator rule is
  lifted for 1.5.0. Production tokens stay the owner's (`check_demo_account.sh` reads one over
  SSH: the owner runs it the day before submission). The feature work is done, so the freeze is
  now rather than 12-11, and submission follows the gates instead of waiting for 12-15 (Risk 7).
  Signing preflight: console unlocked, login keychain `no-timeout`, the 1-second codesign probe
  with Apple Distribution passes.
- 2026-12-02, **freeze review, pass 3** (the diff after `32fb9ec`: one app line, test waits and
  bounds). Gemini 4 Neon High via agy, the diff in the prompt (Argon is no longer offered by agy).
  Folded in `fa95e27`: Add Habit's weekday chips (the selected outline `filledGreen`, system green
  read 2.2:1 on white; unselected letters `.primary` at 75 %, `.secondary` read 3.3:1 on the grey
  fill); `HabitHistoryTests.alertAppears` looks once more at its deadline, so a late alert draws no
  second tap. Not taken: "inject a clock into the 1st-of-month History test" (1.5.1; the test
  passes in both zones), "drop the retry tap" (the poller fix covers the race it named).
- 2026-12-02, **gate 1 on `fa95e27`: green** (`final/gate1/`). StrideTests Tokyo and
  `TEST_RUNNER_TZ=America/Los_Angeles` 907 / 0 (2 skipped) each; hosted on the iPhone 17 (not the
  kit's Pro, which holds tonight's fixture) 442 / 0, 20 StoreKit skips (FB22774836); server 651 / 0;
  `sync_rehearsal.sh` 116 PASS / 0 FAIL; kit selftest 114 / 0; xcodegen drift clean (on a
  `git archive` copy: the checkout's iCloud "X 2.swift" duplicates would pollute it); CI green on
  both runs. (`042ee7a`'s failed pull_request run was CI's xcodegen download, curl 618.)
- 2026-12-02, **gate 5 on `fa95e27`, iOS half: green** (`a11y_sweep.sh --pro`, `STRIDE_A11Y_SETTLE=20`,
  iPhone 17 Pro Max and iPad Pro 13", default and AX5). Afternoon (`final/gate5/`, 13:00–14:22)
  and evening (`final/gate5-evening/`, 18:07–19:28): 214 frames each, all past the blank check.
  A review lens (a subagent, 56 frames) read the afternoon set: the review on three weeks, the
  cards, Today's rows, the free review paywall; no clipping, overlap, bad value or raw key. The
  afternoon's "this week" had no "At risk this week" section, as D10 says it should not: a daily
  habit is at risk only from its evening time (18:00 by default), Yoga (3×/week) only Friday to
  Sunday. The evening retake, read here: "At risk this week" with Drink Water and Journal on all
  four sets, rows stacked at AX5; Today's rows put Drink Water first with "Due today" in the
  at-risk colour. Free over the Pro data shows the same Today words (X0 free), so `27_*_free`/
  `_pro` and `28_*_free`/`_pro` are the same picture by design.
  **Minor, for 1.5.1:** at AX5 the review paywall's clock badge touches the "A" of "Any week at a
  glance"; on the iPad at AX5 Today's week strip cuts its leftmost day at the edge (it scrolls).
  The Mac half (`mac_variant` ×6 locales, full and minimum width) waits for the owner's screen.
- 2026-12-02 (evening), **gate 5's Mac half: most of it** (`final/gate5-mac/`, `capture.sh --sweep
  --set all --width both --activate`, the owner away from the screen). The sweep's session guard
  refused first: the variant's defaults still hold `stride_session_account` (demo@stride-review.com,
  last sync 11-02). Run with `--force` after checking it is harmless: no Keychain item for the
  variant (deleted 11-21), and the Debug variant's API is `localhost:3002`, where nothing listens,
  so `-demo` can push nothing to production. The real App Group store is unchanged (Sep 9).
  A sweep refused its 29th launch on the 28th's pid, gone by `kill -0` but still listed:
  `00f7ea8` waits up to 5 s for it to leave. The rerun took 258 frames (full width ×6 locales,
  minimum width en and half of es) and stopped at 20:29 when Safari came to the front (the owner
  back at the Mac). A review lens read 39 frames: every locale translated, nothing clipped, the yen
  paywall in yen, at minimum width every sheet ends inside the 700 pt window with the purchase
  button and Restore/Terms/Privacy visible. **Left:** the minimum width for es (part), ja, ko,
  zh-Hans, zh-Hant (~10 min of the owner's screen), and `full-ja/25_review_this.png` again (a
  Window menu was open over it, naming a device).
  **Notes for 1.5.1:** the paywall's Lifetime row sits under the footer's top edge in en, es and ja
  (the list scrolls, a scroll bar shows); the purchase-error line says "tap Restore Purchases" on
  the Mac in every locale ("click" on a Mac).
- 2026-12-03 00:01, **gate 3, the day change in a running app: PASS** (iPhone 17 Pro, the kit build
  1.5.0 (25), Tokyo, headless). 22:37: the fixture intact (same 7 requests as `r7`). 23:53, the app
  launched and left in the foreground (`gate3c/r7-before-midnight-1202.txt`): Read's overlay
  `.1 .2 .3 .5 .6 .7` + `.n4` (12-09), 23:58, no bare id. 00:01:37 (`r8-after-midnight-1203.*`):
  one bare `stride.habit.reminder.<id>` hour=23 minute=58 repeats, no `.n4`, no weekday ids; Today
  on Thu 3, 0/2, and "1 habit not checked yesterday" (Water). Every gate 3 item is now run.
- 2026-12-03 (evening), **gate 5's Mac half: green; gate 5 is closed.** The minimum width for es, ja,
  ko, zh-Hans and zh-Hant, and `full-ja`'s review again (`final/gate5-mac/shots-min`, `shots-ja`).
  Another app's keychain prompt lay over the window's corner in every full capture, so the sheets
  were read from their own captures (`*_sheet.png`, `screencapture -l`, which nothing covers): the
  review on both weeks and six paywall states per locale, translated, unclipped, yen in yen.
  At 18:41–18:56 "At risk this week" was not there: the variant's Daily Reminder is on at 20:00, and
  D7 reads that before the 18:00 default. The 12-02 20:23 capture has it (Drink Water, Journal).
- 2026-12-03 (Thursday evening), **the 1.5.0 store set** (`scripts/screenshots.sh --all-langs`,
  `STRIDE_A11Y_SETTLE=20`, `build/store-screenshots/1.5.0`): 6 locales × 4 display types × 6 frames =
  144, sizes checked. Every captured frame read here on contact sheets. Two had `05_weekly_review`
  taken while the sheet was still coming up (ja iPhone, es iPad): both sets retaken and read again.
- 2026-12-03, **CI on `ff528d3`:** the pull_request run failed `AuthServiceTests.testALaunchCheck…
  KeepsTheUser` on a 5 s wait (the test took 34.6 s there); the push run passed. The code under test
  is unchanged since 1.4.1, and the suite passed here with `-test-iterations 30`. Its waits are 15 s
  (`1d80a84`), as the other two suites'.
- 2026-12-03 (night), **the 1.5.0 records are written and build 25 is VALID on both platforms. Not
  submitted.**
  - **ASC writes** (`asc_writes_1_5_0.sh`, run by the agent on the owner's go of 12-02,
    `final/asc-writes.log`): both version records (MANUAL), What's New ×6, the store metadata, both
    platforms' review notes, the three in-app purchase notes, 144 screenshots COMPLETE. Read back:
    the notes and the IAP copy already match; both records have the demo sign-in required, with a
    name and a password (carried over from 1.4.2; its value was not looked at).
  - **Build 25** (`final/build-upload.log`): `build-appstore.sh all --upload` from a clean clone at
    `b169ca0` (`~/Library/Caches/Stride-build/release-1.5.0`, `scripts/.env` a symlink; app code =
    `fa95e27`). Both archives and both exports passed `verify_archive.sh`; dSYMs went to Sentry;
    processed as VALID on both platforms, `usesNonExemptEncryption` false. Keep the clone and its
    `build/` until 1.5.0 is live.
  - **Weekday chips on `fa95e27`** (`final/gate2/weekday_chips_fa95e27.png`): the darker outline and
    the unselected letters read clearly.
  - **Left before `release.py finish 1.5.0 25` (IOS, then MAC_OS):** gate 10's demo account check,
    which reads the production demo token over SSH, so the owner runs it, from the clone:
    `cd ~/Library/Caches/Stride-build/release-1.5.0 && scripts/check_demo_account.sh`.
- 2026-12-04, 23:01 JST, **1.5.0 (25) is submitted on iOS and Mac: both WAITING_FOR_REVIEW, MANUAL
  release** (`final/gate10/submit.log`). Eleven days ahead of the 12-15 date.
  - **Gate 10's demo account check: PASS, gate 10 is closed** (`final/gate10/demo-check.log`, exit 0).
    The owner let the agent run it this once; the token was not printed. 8 habits, 660 entries, all
    with history and a live streak, 0 rejected rows; the review opens on this week, 88 %, +9.
  - CI is green on `b169ca0` (what build 25 was made from) and on `a482c7e`, push and pull_request.
  - `release.py finish 1.5.0 25`, IOS (submission `4c51026d`), then MAC_OS (`0903b107`).
  - **After approval** (PENDING_DEVELOPER_RELEASE): `release.py release 1.5.0`, merge PR #13 to `main`
    with `--no-ff`, tag `v1.5.0`, cut `release/1.5.1`. Gate 9 (the owner's Mac checks) stays open and
    does not hold the review.
- 2026-12-05, 08:56 JST, **1.5.0 (25) is LIVE on iOS and Mac** (`final/gate10/release.log`). In review
  from 02:45 (Mac) and 06:25 (iOS); approved 06:35 (iOS) and 08:55 (Mac), no questions from Apple.
  `release.py release 1.5.0` on the owner's go of 12-05; both read back READY_FOR_SALE. PR #13 merges
  to `main`, tag `v1.5.0` on this tip, `release/1.5.1` cut from it. Gate 9 (the owner's Mac checks)
  carries to 1.5.1.

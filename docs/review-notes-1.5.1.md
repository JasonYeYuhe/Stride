# App Review notes, 1.5.1 (G7)

`scripts/review_notes.py 1.5.1` reads the two fenced blocks below (dry run first; `--yes` is an
**[owner]** ASC write, one per platform, after `release.py prepare 1.5.1` has made the records).
App Store Connect carries 1.5.0's notes over to the new records, so both are replaced.

- **Sign-In Information stays as it is.** The demo account's Password field holds its login token
  (rotated 2026-11-11, pasted at the 1.4.2 submission). The notes only point at it ("Paste the
  Password shown above"). Never write the token, or any password, into the notes or into this file.
  Gate 10's demo account check (`check_demo_account.sh`, read-only) runs before submission; the
  demo-topup cron keeps this week's check-ins current.
- **The demo group (O18, Q6).** "Health" (#34C759) with Morning Run, Stretch and Water was added on
  production on 2026-12-08 by `server/ops/demo-add-group.js`, after its rehearsal on a production
  copy; `check_demo_account.sh` then read "sections: Health 90% (3), Ungrouped 74% (5)". **A
  re-seed empties it:** `seed-demo.js` re-creates the habits ungrouped and leaves the group row, so
  Settings shows "Health 0", Today has no Health section and Statistics no Health chip
  (server/DEPLOY.md). If it runs before the submission, run `demo-add-group.js` again, or the
  notes' "in the group Health" and "the All or Health chip" are false. Gate 10's check exits 5
  when Health has no active member (`scripts/demo_check/main.swift`).
- **The Pro list is D7's** (b8108ec; Q8 decided 12-08 under the owner's delegation): the paywall
  rows, Statistics' two locked cards, the `.groups` paywall subtitle, New Habit's footer ("New
  groups are a Stride Pro feature.") and the six STRIDE PRO blocks say the same in all 6 locales.
  The notes' Pro sentence uses the en-US STRIDE PRO block's words, as 1.5.0's did. The share image
  is not claimed on its own (it is inside the review, D6); the notes only say where it is.
  **In step since 14d013a:** the IAP review notes (`iap_copy.py`'s `PRO_REVIEW_NOTE`) use this
  file's Pro sentence; only the ASC write (`iap_copy.py --yes`) remains.
- **What stays free (Q2), said in the Pro sentence:** Today's "2/3" and every edit of an existing
  group (rename, recolour, reorder, delete). New Group and a group's Overview are the only Pro
  parts of groups: on groups, a reviewer on the free demo account meets the crown only there.
- **The Monday notification (D4) cannot be shown on demand in a Release build:** the tap's seam
  (D9) is DEBUG-only and `verify_archive.sh` probes for it. The notes say where the switch is, what
  it schedules (one repeating local request, Mondays 09:00 local time, generic text), what its
  tap opens, and that it goes when Pro ends. No DEBUG flag is named. The review it opens is always
  reachable from the calendar button and View > Weekly Review. Its "local, nothing from a server"
  sentence sits in its own bullet, not in the "(free)" paragraph: the notification is Pro.
- **Notes in the review (D5).** The demo's Water and Stretch carry notes from the 2026-11-11
  re-seed (`demo-add-habits.js`; by its rule the newest is Stretch's, on Monday 2026-11-09), about
  thirteen weeks back by February, so the notes give the reviewer Today's Add Note instead of
  dates. Add Note is offered only on a habit that is done that day (TodayView.swift:1152, :1209):
  Water is a count habit (target 8), so the notes name Stretch (yes/no). The review opens on last
  week from Monday to Wednesday (`daysBeforeThisWeekOpens`) and hides Notes for a week with none,
  so the notes say how to reach this week (the right arrow, ⌘→ on the Mac).
- **At risk this week** is back (1.5.0's pointer, dropped from the first draft for length): it is
  drawn on this week's page only (WeeklyReviewView.swift:165), so it follows the same sentence.
- **Groups' gestures (gate 4).** iOS: a tap edits, touch and hold then drag reorders, a swipe
  deletes. The tap and the drag were re-verified on the iPhone 17 Pro simulator on 12-08 after
  adfc019 (the row's context menu, now Mac-only, had taken the long press). Gate 4's delete PASS
  went through that context menu; the swipe, which adfc019 did not change, **has not been run**, so
  the iOS block's "swipe left to delete" waits on it too. Mac: a click edits, Control-click offers
  Edit… and Delete…, a drag reorders; **gate 4's Mac half has not run**, so the Mac block's Settings
  sentence waits on it before the ASC write.
- **Kept from 1.5.0:** the sign-in steps, the trial and the rating paragraphs, word for word;
  Today's week card and "Not now" (D5 of 1.5.0), condensed into a parenthesis. Q10's free "30d
  Avg" change is not in the notes: nothing for a reviewer to find.
- **Length:** iOS 3909 and macOS 3964 characters; `review_notes.py` refuses more than 4000 and
  anything that looks like `token:` or `password=`. Any addition needs a cut first.

## iOS (iPhone and iPad)

```
Stride uses magic link authentication (no passwords). To log in with the demo account:
1. Open Stride and go to Settings (the Settings tab on iPhone, the sidebar on iPad)
2. Under Account, tap Sign In
3. Tap I have a login token
4. Paste the Password shown above as the login token
5. Tap Log In

The demo account has eight habits with more than three months of check-ins; three of them (Morning Run, Stretch and Water) are in the group Health. It does not own Stride Pro; any plan can be bought with a Sandbox account.

Stride Pro (monthly, yearly, or a one-time Lifetime purchase) adds three things: Habit Groups (create groups and see an Overview of each in Statistics); Advanced Analytics (Insights, the 8-week Trend chart, the Strength chart, your top 5 streaks and an Overview of all your habits); and Weekly Review (any week at a glance: what improved, what is at risk and your notes, plus a Monday notification if you want one). Everything else is free, including editing, reordering and deleting existing groups.

Where to find them:
- The paywall: Settings > Upgrade to Pro; Unlock with Pro on a locked card in Statistics (the Stats tab on iPhone); the calendar button at the top of Statistics; New Group (Settings > Groups, or when adding a habit with the + on Today); or Weekly Review on Mondays in Settings. A free user's buttons show a crown.
- Overviews: in Statistics, tap the All or Health chip (before the habits): the 30-day rate and strength, the habits ranked by strength, and an 8-week trend.
- Advanced Analytics: in Statistics, pick a habit; the Pro cards (marked PRO) follow its free card.
- Weekly Review: the calendar button at the top of Statistics, or, on Monday and Tuesday, the card under the progress card on Today (if a card about habits not checked yesterday is showing, tap Not now). The arrows at the top go to earlier weeks and back; Monday to Wednesday it opens on last week, so tap the right arrow for this week. On this week, under At risk this week, tapping a habit shows it on Today. Notes lists the week's check-in notes (a tap opens that day in the habit's History). To add one, on Today touch and hold a habit that is done today (for example Stretch, once checked in) and choose Add Note; it appears under Notes on this week. The share button shares the week as an image, without notes unless Include notes is turned on; nothing is uploaded.
- The Monday notification: the Weekly Review on Mondays row in Settings, under Weekly Review. Turning it on asks for notification permission if Stride has not asked before, and schedules one local notification repeating on Mondays at 9:00 local time ("Your Weekly Review is ready"); tapping it opens last week's review. It cannot be sent on demand and is removed if Pro ends; as with the reminders, nothing is sent from a server.
- Habit Groups: New Group in Settings > Groups, or in the Group section of New Habit or Edit Habit (a name and a colour).

New in 1.5.1 (free): each group's header on Today shows how many of its habits due that day are done (for example 2/3), also when collapsed; touch and hold a header to edit or delete the group. In Settings > Groups, tap a group to edit it, touch and hold it and drag to reorder, or swipe left to delete. A delete asks first and keeps the habits, ungrouped.

Free trial: Yearly has a 7-day free trial. The paywall states it only when the App Store returns the introductory offer for Yearly and the account is eligible for it; otherwise it shows the plan's price alone.

Ratings: Settings > About has a Rate Stride row that opens the App Store review page. Stride also calls the system rating request (StoreKit requestReview) at most once per app version, only right after a check-in that brings a streak to 7 days (or a multiple of 7) or meets a weekly goal, and never in the first 3 days, during onboarding or while a sheet is showing. There is no custom rating prompt.
```

## macOS

```
Stride uses magic link authentication (no passwords). To log in with the demo account on the Mac:
1. Open Stride and choose Stride > Settings… (Command-comma)
2. Under Account, click Sign In
3. Click I have a login token
4. Paste the Password shown above as the login token
5. Click Log In

The demo account has eight habits with more than three months of check-ins; three of them (Morning Run, Stretch and Water) are in the group Health. It does not own Stride Pro; any plan can be bought with a Sandbox account.

Stride Pro (monthly, yearly, or a one-time Lifetime purchase) adds three things: Habit Groups (create groups and see an Overview of each in Statistics); Advanced Analytics (Insights, the 8-week Trend chart, the Strength chart, your top 5 streaks and an Overview of all your habits); and Weekly Review (any week at a glance: what improved, what is at risk and your notes, plus a Monday notification if you want one). Everything else is free, including editing, reordering and deleting existing groups.

Where to find them:
- The paywall: Stride > Settings… under Upgrade to Pro; Unlock with Pro on a locked card in Statistics; View > Weekly Review (Shift-Command-R); New Group (in Settings under Groups, or in File > New Habit); or Weekly Review on Mondays in Settings. A free user's buttons show a crown.
- Overviews: in Statistics, click the All or Health chip: the 30-day rate and strength, the habits ranked by strength, and an 8-week trend.
- Advanced Analytics: in Statistics, pick a habit; the Pro cards (marked PRO) follow its free card.
- Weekly Review: View > Weekly Review (Shift-Command-R), the calendar button at the top of Statistics, or, on Monday and Tuesday, the card under the progress card on Today (if a card about habits not checked yesterday is showing, click Not now). The arrows at the top (Command-Left and Command-Right Arrow) go to earlier weeks and back; Monday to Wednesday it opens on last week, so click the right arrow for this week. On this week, under At risk this week, clicking a habit shows it on Today. Notes lists the week's check-in notes (a click opens that day in the habit's History). To add one, on Today Control-click a habit that is done today (for example Stretch, once checked in) and choose Add Note; it appears under Notes on this week. Share Week shares it as an image, without notes unless Include notes is turned on; nothing is uploaded.
- The Monday notification: the Weekly Review on Mondays row in Stride > Settings…, under Weekly Review. Turning it on asks for notification permission if Stride has not asked before, and schedules one local notification repeating on Mondays at 9:00 local time ("Your Weekly Review is ready"); clicking it while Stride's window is open opens last week's review. It cannot be sent on demand and is removed if Pro ends; as with the reminders, nothing is sent from a server.
- Habit Groups: New Group in Settings under Groups, or in the Group section of New Habit or Edit Habit (a name and a colour).

New in 1.5.1 (free): each group's header on Today shows how many of its habits due that day are done (for example 2/3), also when collapsed; Control-click a header to edit or delete the group. In Settings under Groups, click a group to edit it, drag it to reorder, or Control-click it to delete. A delete asks first and keeps the habits, ungrouped.

Free trial: Yearly has a 7-day free trial. The paywall states it only when the App Store returns the introductory offer for Yearly and the account is eligible for it; otherwise it shows the plan's price alone.

Ratings: Settings > About has a Rate Stride row that opens the App Store review page. Stride also calls the system rating request (StoreKit requestReview) at most once per app version, only right after a check-in that brings a streak to 7 days (or a multiple of 7) or meets a weekly goal, and never in the first 3 days, during onboarding or while a sheet is showing. There is no custom rating prompt.
```

## Checked against the code (b8108ec)

- Sign-in, Upgrade to Pro, the Mac menu, Today's week card, the trial and Rate Stride: unchanged
  since 1.5.0's notes. Since `v1.5.0`, ReviewPromptRule.swift is untouched and TodayCards.swift
  changed only its green text (adfc019, Q4).
- The Pro sentence: the paywall rows (ProPaywallView.swift:547-552), the `.groups` subtitle
  "Create groups and see an Overview of each" (:511), Statistics' locked cards (StatsView.swift:305,
  :326), New Habit's footer (AddHabitView.swift:506), metadata/en-US/description.txt:39-41; pinned
  by LocalizationSourceScanTests.
- Statistics: the chips are All, then each group with a live member, then the habits; with nothing
  picked it still opens on the first habit (`StatsScope.resolve`), hence "tap the All or Health
  chip". Pro: the Overview's "30-Day Rate" and "Strength", the ranking, the "8-Week Trend"
  (OverviewCard.swift). Free or lapsed: the locked card is Advanced Analytics' for All, Habit
  Groups' for a group, each with "Unlock with Pro".
- Today: the header's "2/3", drawn collapsed too; its Edit… and Delete… as a context menu on both
  platforms and as accessibility actions (TodayView.swift:765-782). A habit's menu offers Add Note
  only once it is done that day (:1152, :1209).
- Settings: the Weekly Review section after Reminders; Groups shown when a group exists or for Pro
  (SettingsView.swift:437); a row is a Button that opens the editor (:1286), its context menu is
  `#if os(macOS)` (:1308-1323), the swipe asks first, `.onMove` writes one row (:442); New Group
  with the crown and the paywall `.groups`.
- The Monday notification: "Weekly Review on Mondays" for Pro, the crown and the paywall
  `.weeklyReview` otherwise (ReviewNotificationRow.swift:83, :138); `stride.review.weekly`, weekday
  2, 09:00, repeating, no time zone (ReminderPlan.swift); "Your Weekly Review is ready"; the tap
  opens the week before the delivery's, for Pro only, never the paywall; on the Mac a click with
  no window open activates the app and opens nothing (D4). Gate 3 on the iOS simulator, 12-08:
  on, cold launch, tap (Pro and free), lapse and renewal by proxy, upgrade from 1.5.0 (25). No
  entitlements file has `aps-environment`.
- The review: Monday to Wednesday it opens on last week (WeeklyReviewMath.swift:80, :109); the
  arrows are "Previous week" / "Next week", ⌘← / ⌘→ (WeeklyReviewView.swift:318-325); "At risk
  this week" on this week only (:165, :460); "Notes", hidden for a week with none (:529-552), a
  note's tap opens History on its day; "Share Week" (:633) and "Include notes", off by default.

# App Review notes, 1.5.2

`scripts/review_notes.py 1.5.2` (dry run; `--yes` applies). iOS ships first (step A), so a run before
the Mac record exists sets iOS and then stops at "MAC_OS 1.5.2: 0 version records": expected.

- Text is 1.5.1's (its evidence is in review-notes-1.5.1.md) with one paragraph added: the exact
  percentages (S3.1). Sign-In Information stays as it is; no token or password goes in here.
- **The Mac block is a draft until step B:** add S3.2 (Statistics' chips by keyboard), S3.3 and S3.4
  before 28 is submitted, and cut something for the length.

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

Groups on Today (free): each group's header on Today shows how many of its habits due that day are done, also when collapsed; touch and hold a header to edit or delete the group. In Settings > Groups, tap a group to edit it, touch and hold it and drag to reorder, or swipe left to delete. A delete asks first and keeps the habits, ungrouped.

New in 1.5.2: Today and the widgets show exact percentages (29 of 50 reads 58%, not 57%).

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
- Habit Groups: New Group in Settings under Groups, or in the Group section of New Habit or Edit Habit.

Groups on Today (free): each group's header on Today shows how many of its habits due that day are done; Control-click a header to edit or delete the group. In Settings under Groups, click a group to edit it, drag it to reorder, or Control-click it to delete. A delete asks first and keeps the habits, ungrouped.

New in 1.5.2: Today and the widgets show exact percentages (29 of 50 reads 58%, not 57%).

Free trial: Yearly has a 7-day free trial. The paywall states it only when the App Store returns the introductory offer for Yearly and the account is eligible for it; otherwise it shows the plan's price alone.

Ratings: Settings > About has a Rate Stride row that opens the App Store review page. Stride also calls the system rating request (StoreKit requestReview) at most once per app version, only right after a check-in that brings a streak to 7 days (or a multiple of 7) or meets a weekly goal, and never in the first 3 days, during onboarding or while a sheet is showing. There is no custom rating prompt.
```

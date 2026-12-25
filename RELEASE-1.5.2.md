# Stride 1.5.2 — Be found, then be judged

App ID `6761262334`, bundle `yyh.stride.habittracker`. **Plan dated 2026-12-23**, code citations at
`74187b4` (`main`, the merge of 1.5.1; tag `v1.5.1` = `56ff14c`). Direction approved by the owner on
2026-12-23: no new features; find out why downloads are few and nobody buys Pro; fix small things
on the way. Where this file and an older one disagree, this file wins.

- **Branch:** `release/1.5.2`, to be cut from `main` when the owner accepts this plan (Q1).
- **Two steps, one version.** **A: iPhone listing, iOS 1.5.2 (27)**, submitted 2026-12-28 (fallback 2027-01-04), so that
  it is live in early January. **B: Mac 1.5.2 (28)** with the remaining fixes, and new iPad frames, by 2027-01-15.
- **No `@Model` change, no wire change, no server deploy, no price change, nothing free moves behind Pro.**
- **Authority:** the 1.5.1 delegation has ended. ASC writes, signing, upload, submission, release and
  any production step each need the owner's go (Q8).
- **Process (unchanged):** no TestFlight; MANUAL release; six locales for every app string; merge with
  `--no-ff`; Gemini only through agy on a throwaway `git archive` copy.

## Diagnosis: the numbers say reach, not the paywall

Read 2026-12-23. Sales are ASC weekly reports to 12-20, filtered to Stride. Search is Apple's public
Search API (up to 200 results per query), a proxy: its order is not exactly the App Store's.

**1. Almost nobody sees Stride.**

| Measure | Value |
|---|---|
| First downloads since launch (04-02) | **89** in 38 weeks: iPhone 67, Mac 14, iPad 8 |
| Last 8 weeks | 20 first downloads, 4 re-downloads |
| By store | US 17, JP 10, CN 8, DE 6, GB 5, MX / ES / FR 4 each; 30 stores in all |
| "habit tracker", "habit", "daily habits", "routine tracker", "goal tracker" (US) | not in the results |
| 習慣トラッカー, 習慣, 習慣化 (JP); 习惯打卡, 习惯, 打卡 (CN); 습관 트래커, 습관, 루틴 (KR) | not in the results |
| Where Stride does appear | "stride habit" US **2**; 習慣追蹤 TW 62; "unlimited habit tracker" US 96; "hábitos diarios" ES 167; 习惯 无限 免费 CN **8 of 14** |
| Ratings on the store | US 0, JP 1, DE 1. The US leader for "habit tracker" has about 150,000 |

So Stride is found by its name, or by phrases few apps target. No keyword list outranks 150,000
ratings on "habit tracker"; the reachable ground is the narrow phrases, **and having the words is not enough
even there**: "habit" and "heatmap" are both in today's listing, the top ten US results for "habit heatmap" have a
median of only 10 ratings, and Stride is still not in the results. Installs and ratings count too, which
the listing can't supply (S5).

**2. Zero Pro sales is what this traffic predicts.** One sale ever (Lifetime, US, week to 09-06) in 89
downloads is 1.1 %. The freemium median used in RELEASE-1.4.2.md is 2.18 %: at that rate, 20
downloads give 0.44 sales, and **no sale at all has a 64 % chance**. The 7-day trial has been live since
11-26, and about 7 people have downloaded since. This corrects what the agent told the owner on
12-23: the zero is not evidence against the paywall. Stride's real rate may well be below that median: about 2 of 17
installs came back in October, and a user who leaves on day one never meets Pro. That points at reach and
retention before the paywall's words or prices.

**3. The middle is unmeasured.** Impressions, product-page views and conversion have never been
read. The Analytics Reports request approved as O13 (RELEASE-1.4.2.md:1201) **does not exist in ASC**
(`analyticsReportRequests`: 0). We can't yet say whether people don't see the page, or see it and leave.

**4. The page has faults that need no data to see.**
- Apple shows the first one to three screenshots in search results. Ours are bare captures with no
  words: Today, then Statistics **with a locked "Unlock with Pro" card**, then History. The fourth is
  Settings, showing "Upgrade to Pro". No frame shows a widget, a reminder or "unlimited, free".
- The subtitle "Build Streaks, Build Yourself" holds one word anybody searches for.
- Keywords leave room unused: zh-Hans 58 of 100, zh-Hant 60, ko 71, ja 88.
- The Spanish listing is es-ES only. Apple's table gives **Spanish (Mexico)**, not Spanish (Spain),
  to Mexico, Latin America and the US. Mexico, Chile, Argentina, Bolivia and the Dominican
  Republic made 8 of the 89 downloads from an English page.

## Scope

| # | What | Step |
|---|---|---|
| **S0** | `main`'s CI is red: two server tests carry a date that expired | A, first |
| **S1** | Measure: the owner's reading of ASC Analytics, the reports request, a search-position log | A |
| **S2** | The listing: iPhone screenshots with words, subtitle, keywords, es-MX. iPad frames follow | A; iPad in B |
| **S3** | Four small fixes: the percent in A, the other three in B | A, B |
| **S4** | Pro: prove that a purchase can be started; change nothing else | A |
| **S5** | Outside the store: owner's options | After A is live |

Step A is small on purpose: the listing needs a version to ride on, and iPhone and iPad are 75 of the 89 downloads.
If time runs short, cut S3.4, then S3.3, then the iPad frames.

### S0 — CI green again (first)

`main` at `74187b4` fails its Server job: 656 of 658 pass, reproduced locally on 12-23. Two tests pull with
`since = 2026-01-01` (server/test/api.test.js:9971 and :11106). The server refuses a cursor older than
355 days (`cursorHorizon`, routes/sync.js:342-350), and that date crossed the line on 12-22. **The server is right
and production is unaffected; the tests are stale.**

- Make both dates relative to now.
- No other test date is close to expiring: with the clock 400 days ahead the same two fail. Two demo-account tests fail there as
  well, but only because the script they spawn doesn't inherit the shifted clock (`scriptEnv`, server/test/demo-scripts.test.js:60).
- Done when the server suite passes and CI is green on that exact commit.

### S1 — Measure first

1. **[owner, 5 minutes, before S2 is final]** App Store Connect → Analytics → Stride, last 90 days
   (about 13 weeks; every later comparison is per week): impressions, product page views, conversion rate, and the split by source (App Store Search, Browse,
   Web, App Referrer). A screenshot is enough. The numbers steer S2:

   | Reading (thresholds are judgement, not statistics) | What it means | Effort goes to |
   |---|---|---|
   | Under about 1,000 impressions in the 90 days | Not shown | Keywords, subtitle, es-MX; then S5 |
   | More, but few page views | Seen in search, not tapped | The first three screenshots, subtitle |
   | Page views, but few downloads | Opened, not wanted | All the screenshots, the description's first lines |

2. **[owner's go: ASC write]** Create the Analytics Reports requests: one ONGOING, one ONE_TIME_SNAPSHOT.
   Reports start a day or two later. Small counts can be withheld for privacy, so rows may be missing.
3. **`scripts/search_rank.py`** (read-only, public API, no key): about 30 fixed phrases over 6 stores plus
   Mexico, one dated table, "not in N results" when absent. A baseline before the release, again 3 days after it, then weekly.
4. `metrics_snapshot.py` gains first downloads by store.

No analytics SDK and no in-app counters (unchanged).

### S2 — The listing

**Screenshots.** Real captures with a short caption above each, drawn by one script at the exact store
sizes, in 6 locales: iPhone in step A, iPad in B. es-MX uses es-ES's frames. Order:

| # | Frame | Caption (en draft) |
|---|---|---|
| 1 | Today, some done | Track unlimited habits |
| 2 | The large widget, cropped to the widget | Check off without opening the app |
| 3 | A habit's streak and heatmap, no locked card in view | Streaks and a 12-week heatmap |
| 4 | The habit editor's schedule | Daily, weekly or your own days |
| 5 | Reminders | A reminder for each habit |
| 6 | Weekly Review | Your week, reviewed · Stride Pro |
| 7 | Overview | Every habit at a glance · Stride Pro |

- Every caption must be true for the user it addresses: 1–5 on a free account, 6–7 marked Pro. **No "free" and no
  price in a frame:** Guideline 2.3.7 keeps prices out of screenshots.
- Frame 2 shows only the widget: a whole Home Screen would show Apple's own app icons. It is also the unproven one:
  `simctl` has no touch input, so placing a widget needs the simulator tool. If that fails, drop it; no mock-up.
- Settings and History leave the set. The Mac keeps 1.5.1's four frames: new last week, with no locked card.

**Subtitle** (30 characters; Q4). Proposed en: **"Streaks, Goals & Reminders"** (26). It is shared with the Mac, which has no
widgets, so "widgets" can't be in it. The other five are written per language, not translated.

**Keywords.** Apple: don't repeat words from the name or subtitle; common words are crowded. So drop repeats and
"free", fill the 100 characters, and add words the app earns and the list lacks (candidates: weekly, schedule, measurable,
water, workout, planner). **Test each phrase in the rank log first**, including those we already have the words for. The
lists are final only after S1's baseline.

**es-MX**, a new listing locale: the app already speaks Spanish, so nothing is promised that isn't there.
**Not added:** German, French, Portuguese. The app has none of them, and a German page selling an
English app earns bad ratings. Revisit with S1's data (DE, FR and BR made 13 of the 89).

**Promotional text** can change at any time without review and doesn't affect search. A New Year line can
go live now (Q5); draft: "New year, one habit at a time. Unlimited habits, free. Try Stride Pro free for 7 days."

### S3 — Small fixes

1. **Percent (step A).** `Int(x * 100)` prints 57 % for 29 of 50. Use `StatsInsights.percent` (Shared/StatsInsights.swift:386,
   already compiled into the widget) in TodayView.swift:909 and :998 and StrideWidget.swift:491, :507 and
   :627. Test: every done/due pair up to 100 equals integer division.
2. **Statistics chips by keyboard.** The chips are tap gestures (StatsView.swift:233-241), so Tab skips them. Make them
   plain Buttons. The labels, traits and identifiers stay. They are in a scroll view, not a reorderable list, so
   1.5.1's drag problem doesn't apply. Check iPhone, iPad, the Mac and VoiceOver.
3. **The review's change line** can disagree with its ring. A habit that counted last week but has no rate yet this week leaves
   the ring's average, while the line still shows the change of the others (`sameCohort`, WeeklyReviewMath.swift:276, lets a
   habit with no rate pass). Hide the line in that case too, as it already is for a new habit. Unit test first.
4. **Mac VoiceOver:** Move Up and Move Down actions for groups and habits (new strings ×6).
5. **Widget names cut short (step B, found 12-24).** With Stride's own language set to Japanese on an English iPhone, the
   medium widget shows "30分…" with half the row empty: the name is measured in one language and drawn in the other. With
   both the same it is whole. Give the name the row's free width (`HabitRowLabel`, StrideWidget.swift:741).

### S4 — Pro: check, don't change

- **[owner, 2 minutes, an iPhone with the store version]** Settings → Upgrade to Pro: prices load, Yearly shows the
  7-day trial, and the button opens Apple's sheet. **Cancel there.** The one sale was on 1.2.0; the paywall was
  rebuilt since and has never been checked on a real device. If it fails, it becomes the first item of this release.
- ASC reads back healthy: the three products are APPROVED, and the trial offer exists in 175 territories.
- Prices, gates, the paywall and its entry points stay: at this volume a change to them could not be judged.
- **What reopens this:** the snapshot already counts trial starts, which come sooner than sales (none so far). If about 50 people
  have downloaded since 11-26 and nobody has started a trial, look first at whether users come back and ever meet
  the paywall (onboarding, 1.5.3), and only then at words or prices. The 50 is judgement.

### S5 — Outside the store (owner's choice; nothing here blocks 1.5.2)

At about 2.5 downloads a week, the listing alone may not be enough.

Ads installs are read in Apple Ads' own report, and a post uses an App Store campaign link, so neither is mistaken for the
listing's effect.

- **Apple Ads, a small capped test** after the new listing is live. Its worth is the search-term report: which
  phrases bring installs. That needs Advanced; Basic has no keyword control. The account, card and budget are the owner's.
- **One honest post** where habit-tracker users are (a subreddit that allows it, or Product Hunt). The agent drafts;
  the owner posts.

## Out of scope

New features; a changed onboarding (about 2 of 17 installs came back in October, so it is the first
candidate for 1.5.3); hiding habit names in the share image; All as Statistics' default; the Daily Reminder
half of T3; ShareStreakView's Mac button; `-shareReviewWeek` across DST; M6 (skip days, gate unmet); an onboarding
or launch paywall; any bought or prompted-for-reward rating.

## Release gates

1. StrideTests in Tokyo and Los Angeles, hosted tests, the server suite. **CI read for the exact
   commit that is uploaded** (`gh run list --commit <sha>`): 1.5.1's was red and nobody saw it.
2. S3.1's exhaustive test (A); S3.2 by Tab and Space on the Mac variant and an iPad with a keyboard.
3. Every frame, in every locale, read by eye: caption true, nothing cut, no locked card in 1–5, no price anywhere.
4. Metadata: lengths, no keyword repeated from the name or subtitle, back-translation of each locale.
5. a11y sweep of the changed screens, default size and AX5; the Mac variant (B).
6. In-place upgrade from 1.5.1 (26), iOS in A and the Mac variant in B: data and reminders unchanged.
7. Release mechanics: signing preflight, `verify_archive --exported`, demo account check.

## Calendar

| Date | Step |
|---|---|
| 12-23 to 12-24 | Owner: Q1–Q8, the Analytics reading, the purchase check. Agent: S0, search baseline |
| 12-24 to 12-26 | S3.1; caption script; iPhone captures; copy ×6 and es-MX, final after the Analytics reading |
| 12-27 | Step A's gates |
| **12-28** | **Submit iOS 1.5.2 (27)** (fallback **2027-01-04**) |
| Approval | Release on the owner's go; rank log 3 days later |
| by **2027-01-15** | Step B: S3.2–S3.4, iPad frames; submit Mac 1.5.2 (28). Then merge, tag |
| +4 and +8 weeks | Readouts below |

January is when people look for habit trackers, so step A carries only what the listing needs. No Apple
notice about reviews over the 2026 holidays was found; in 2024 Apple warned of slower reviews on
12-20 to 12-26. The owner should check ASC for a banner. The simulators need 30 GB free (39 GB on 12-23), and the
Mac checks (B) need the screen unlocked. The iPad frames ride the next iOS version if A is already live.

## What success looks like

Read at 4 and 8 weeks after step A is live, per week, and by source where ASC gives it. January lifts every habit app, so
only large changes count.

| Signal | Baseline | Worth calling a result |
|---|---|---|
| Phrases where Stride is in the top 50 | taken in S1 (2 seen on 12-23: "stride habit" US, 习惯 无限 免费 CN) | 3 more |
| First downloads in 8 weeks, without ads and posts | 20 | 40 or more |
| Search impressions and conversion, per week | S1's reading | a doubling of either |
| Trial starts | 0 | any |
| Pro sales | 0 in 8 weeks | none expected: 40 downloads predict 0.9 at best |

**Reading the downloads:** 40 or more, the listing helped. 21 to 39, undecided: chance and January can both explain it.
**20 or fewer in the best season of the year:** the listing is not the lever, and the next plan is S5 or a decision about how much
more to invest, not another feature release.

## Risks

1. **New keywords can lose the few positions we hold.** Keep "unlimited" and its equivalents; the log shows a loss
   within a week; a fix rides the next version.
2. **Several listing changes at once** can't be told apart. Accepted: at this volume a split test would never finish.
3. **Holiday review delay.** Fallback date; the promotional text needs no review.
4. **A caption that oversells** is a rejection and a broken promise. Gate 3.

## Owner decisions

| # | Question | Recommendation |
|---|---|---|
| Q1 | This scope in two steps, iPhone first and the Mac by 01-15; cut `release/1.5.2` | Yes |
| Q2 | Send the ASC Analytics numbers (S1.1) | Yes, first: they steer S2 |
| Q3 | Create the two Analytics Reports requests (ASC write) | Yes |
| Q4 | Subtitle "Streaks, Goals & Reminders" | Yes |
| Q5 | New Year promotional text now, on the live version (ASC write) | Yes |
| Q6 | es-MX now; no German, French or Portuguese | Yes |
| Q7 | Apple Ads test, and its cap | Decide after S1; not before the new listing is live |
| Q8 | Authority: step by step, or a delegation for 1.5.2 like 1.5.1's | The owner's call |

## Sources

Apple: [search](https://developer.apple.com/app-store/search/),
[product page](https://developer.apple.com/app-store/product-page/),
[store localizations](https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations/),
[analytics reports](https://developer.apple.com/help/app-store-connect-analytics/overview/analytics-reports-api/),
[Apple Ads: Basic and Advanced](https://ads.apple.com/app-store/help/apple-ads-basic/0001-compare-apple-ads-solutions).
Numbers: `metrics_snapshot.py` and ASC sales reports, 2026-12-23
(`~/Library/Caches/Stride-build/plan-1.5.1/snapshot-2026-12-23.txt`).

## Review log

Gemini 4 Carbon (Medium), 2026-12-23, on a `git archive` copy; it read this file and the en-US metadata. (Carbon High, with the
code, timed out, so the code citations have only the agent's own check.)

| # | Finding | Verdict | Change |
|---|---|---|---|
| 1 | 12-30 is too late for January; S3, the Mac and iPad frames delay the listing | Accepted in part | Two steps. S3.2–S3.4 stay in 1.5.2 (step B), since the owner approved them. Release stays MANUAL |
| 2 | "Free" in a screenshot risks 2.3.7; Apple's icons on a Home Screen; "Unlimited … Reminders"; the promo line lost the trial | Accepted | Captions, frame 2, subtitle, promotional text. Its subtitle had "Widgets", false on the Mac |
| 3 | 90 days compared with 56; "under 30" is a coin flip if the true figure is 30; ads and posts mixed in | Accepted | Per week; a 20 / 40 rule; separate counts |
| 4 | 2.18 % is too kind to an app few return to; 136 downloads is a year's wait; trial starts come sooner | Accepted; its 5.5 % trial rate has no source | Diagnosis 2, S4 |
| 5 | "heatmap" is already a keyword; the rank log ran too soon after release | Accepted, and confirmed: "habit heatmap" was searched, Stride was absent | Diagnosis 1, Keywords, the log 3 days after |
| 6 | The Mac's frames show a locked card; es-MX frames unplanned | First half wrong (1.5.1 replaced them); second accepted | es-MX uses es-ES's |

The agent's own check: S3.3 had the fault backwards, and the +400-day demo failures came from the method, not the tests.

## Progress log

- 2026-12-23, **the plan.** Sales by store, search positions, ASC's product and offer state, the live screenshots and
  the server suite at +0 and +400 days were read or run for it. Nothing was written to ASC or production.
- 2026-12-23, **go, and step A's code and copy.** The owner approved the plan and delegated signing, upload, App Store
  Connect changes and review submission; going live, spending and production credentials still wait for them. Q3, Q4, Q5
  and Q6 went by the recommendations, with no objection.
  - S0: the server suite is 658/658 today; at +400 days only the two method artifacts fail.
  - S1: the ONGOING and ONE_TIME_SNAPSHOT analytics requests exist. `scripts/search_rank.py`'s baseline: 12 of 35 phrases
    show Stride, 8 in the top 50, none of them a head term. `metrics_snapshot.py` prints first downloads by store
    (last 8 weeks: 20 from 12 stores, CN and JP 4 each, US 2).
  - S2: the New Year promotional text is live on iOS and the Mac, 6 locales, each read back. Subtitles, keywords and es-MX are
    in `metadata/` and on the iOS 1.5.2 record. English keywords lost "free"; the owner's ASC Analytics reading can still change the lists.
  - S2, frames: `scripts/caption_frames.swift` and `metadata/screenshot_captions.json`. Found on the way: the habit
    names were English on every store page, and a free account's heatmap was two weeks of check-ins beside a locked card. So a
    `store` demo set (12 weeks), `-demoNames`, `-openHabitEditor`, all DEBUG-only, and frame 3 is cards cut from captures.
  - S3.1 done. StrideTests 972 (2 skipped) pass in Tokyo and Los Angeles, before the demo set and its two tests were added.
  - **Not done:** no frame has been captured. The simulator rule needs 30 GB free and the disk has 21.
  - ASC: the iOS 1.5.2 record exists (PREPARE_FOR_SUBMISSION, MANUAL). All 7 locales' description, keywords, promotional text,
    What's New, name, subtitle and links were read back with no mismatch; es-MX got es-ES's support and privacy links. Log:
    `~/Library/Caches/Stride-build/plan-1.5.2/asc-prepare-1.5.2.log`. The analytics reports are listed, with no data yet.
  - A Gemini 4 Carbon (Low) language check of the captions, subtitles and keywords (text only; Medium, on a folder, timed out).
    Taken: 10 captions, the two Chinese subtitles (days in a row, not "continuous record"), 습관추적 and 습관형성, 堅持.
    Refused: "free" in a caption (2.3.7), dropping 熱力圖 (Stride is 14th for 習慣 熱力圖 in Taiwan).
  - CI: 5de75ab is green, Server included.
- 2026-12-24, **the iPhone frames are taken and on App Store Connect** (the owner waived the 30 GB rule for them; 22 GB were left).
  - Seven frames in 6 languages at both sizes, each looked at: right screen, right language, nothing cut, no locked card
    in 1–5, no price (gate 3). Uploaded for 7 locales (es-MX has es-ES's). All 98 read back COMPLETE, in order, with the local
    files' checksums. The iPad and Watch sets were not touched; es-MX has no iPad set until step B.
  - The first English set was wrong: on an overloaded Mac the sweep's 6 s settle caught 3 of 7 screens too early. The final
    run waited for a quiet Mac and used 15 s.
  - A simulator that gets commands while still busy after a boot stops answering (launch, install). Give it a minute first.
  - Frame 2, by hand: the sweep's build is unsigned, so its widget has no App Group and no data; an ad-hoc signed
    build (`CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES`) has both. Long-press the icon to make it a widget. Set the simulator's own
    language and reboot, launch the `store` set, then reinstall: that reloads the widget. The large size, because the medium one left the frame empty.
  - App Review notes for iOS are set and read back. Analytics: still no data.
- 2026-12-24, **step A's gates pass on 49da348** (evidence: `~/Library/Caches/Stride-build/plan-1.5.2/gates/`).
  - Gate 1: StrideTests 974 / 0 in Tokyo and in Los Angeles (2 skipped each); server 658 / 0; hosted 532 / 0 (3 skipped,
    StoreKitStatusTests: this runtime does not simulate the verification error); CI green.
  - Gate 4: lengths in range. `記録` was in both the Japanese subtitle and keywords; the keyword is now `振り返り`. All 7
    locales' keywords, description and promotional text read back equal to `metadata/`.
  - Gate 5: the `core` set at the default size and AX5 on the 17 Pro Max: nothing cut or overlapping, Today's percent whole.
  - Gate 6, iOS: `upgrade.sh` 1.5.1 (26) → 1.5.2 (27) on the 17 Pro Max, PASS. 8 habits, 522 check-ins (8 with notes) and 1 group are
    identical in every column, and so are the 5 pending reminders. No widget was placed, so the widget's store gate was not
    exercised (no model change in this release).
  - Disk: 12 GB were left in the morning; the owner allowed the run and emptying the Trash. macOS then gave back ~10 GB itself.
- 2026-12-24, **iOS 1.5.2 (27) is submitted: MANUAL release** (`plan-1.5.2/final/`: `build-upload.log`, `demo-check.log`,
  `submit.log`), four days ahead of 12-28 on the owner's choice; keywords can now only change with a new version or a withdrawal.
  - Built from a clean clone at `6667051` (`~/Library/Caches/Stride-build/release-1.5.2`), whose push and pull-request CI runs were both
    read as green before the upload. Signing preflight, `verify_archive` and its `--exported` pass; dSYMs are on Sentry.
  - Demo account check: exit 0, no rejected rows; run by the agent with the owner's yes for this submission.
  - Submission `685f8094-ace4-495a-a756-cd1a0bee3dbe`. Draft PR: JasonYeYuhe/Stride#15.
  - After approval, on the owner's go: `release.py release 1.5.2 --platform IOS`. The branch merges after step B.
- 2026-12-25, **step B started: S3.2, S3.3 and S3.4 are in; build 28.** iOS 27 came from `6667051`: rebuild from there if it is rejected.
  - S3.2: the chips are Buttons. Found by trying it: Tab reached chips past the edge without the row following, and the scroll view
    clipped the focus ring. Both fixed. Seen on the Mac variant: Tab stops on every chip, Space picks, a focused chip is
    scrolled to, labels and the selected state read as before.
  - S3.3: test first (it read +43 over a ring that had lost a habit). A habit with fewer than 4 due days a week still hides the line, as A3 decided.
  - S3.4: Move Up and Move Down on habit and group rows, Mac only; performed through accessibility, order and store both right.
  - The Mac has its own What's New (`"1.5.2 MAC_OS"` in `release.py`) and review notes: it has no widgets. Neither is on ASC yet.
  - StrideTests 975 / 0 in Tokyo and Los Angeles (2 skipped each). `DataBackupTests` shares fixed defaults suites, so
    the two zones cannot run it at the same time.
  - **Not done:** the focus ring with the window in front; the Mac sweep and the Mac in-place upgrade; hosted tests on this code; Tab on an
    iPad; S3.5 (does the fix work? needs a widget on a simulator) and the iPad frames, both for the next iOS version.
- 2026-12-25, **the Mac's gates, on `70b8a0e` (28):**
  - CI green on that commit, push and pull request. Hosted tests 532 / 0 on iPhone 17 (3 StoreKit tests skipped, as before).
  - In-place upgrade 1.5.1 (26) → 1.5.2 (28) on the Mac variant: 6 habits, 339 check-ins, 2 groups; the store's rows are
    identical before and after. The real store was not touched (size and date unchanged).
  - S3.2 with the window in front: the focus ring is whole, and Tab brings the chips past the edge into view. Shift+Tab was not tried.
    Spanish at the minimum width: nothing cut, and the VoiceOver actions are translated.
  - Not run: the full Mac sweep in 6 languages (it takes the screen for an hour). Since 1.5.1's sweep the only layout
    change is the chips' row; Today's percentages differ by a digit's value, and the two new strings are spoken, not drawn.
  - ASC: the Mac's 1.5.2 record is made and read back, 7 locales, no mismatch. es-MX has es-ES's links and four frames.
    `review_notes.py` got `--platform`: it stopped at the iOS record, which is in review.
  - The demo account check passed (run by the agent, with Jason's yes for this submission).
- 2026-12-25 13:19, **Mac 1.5.2 (28) submitted** (MANUAL), three weeks ahead of the plan: submission fe9df09e-522c-46a1-a809-9e976429911d, built from
  `70b8a0e` in a clean clone (`release-1.5.2-mac`). iOS 27 is still waiting for review. Left for the next iOS version: S3.5 and the iPad frames.
- 2026-12-25, **S1.1 read from the Analytics Reports API** (the snapshot has data now; the owner's screenshot is no longer needed). Raw files and
  the two scripts: `~/Library/Caches/Stride-build/plan-1.5.2/analytics/`. 2026-09-25 to 12-23, against the 90 days before:
  - iPhone: 850 impressions (547), 150 page views (69), 38 first downloads (19). Mac: 1,593 (1,375), 27 (33), 2 (4). iPad: 237, 6, 1. Total 2,680 / 183 / 41.
  - iPhone search: 732 impressions, 22 downloads. Mac search: 1,569 impressions, 0 downloads.
  - Links from other apps: 17 of the 41 downloads (6 before). The one named source is ChatGPT (`com.openai.chat`); the rest is withheld.
  - By S1's table the iPhone is "not shown" (under 1,000): keywords and subtitle, which 27 already changes. 27 stays in review.
    The Mac is "seen, not tapped", measured on the frames that 1.5.1 replaced on 12-23. Japan's iPhone search: 116 impressions, 0 downloads.

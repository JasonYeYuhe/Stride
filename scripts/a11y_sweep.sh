#!/bin/bash
# Dynamic Type sweep: capture every tab of Stride, plus the Pro paywall and a habit's History, at
# one text size on a simulator, as PNGs a person reviews before a release.
#
#   scripts/a11y_sweep.sh [--size <content size>|default] [--out <dir>] [--device <name|UDID>]
#                         [--app <path to Stride.app>] [--lang <code>]
#                         [--set core|history|sync|all|pro|store|firstrun] [--pro] [extra xcodebuild args...]
#
#   --pro     the Pro sweep (RELEASE-1.4.2.md W8, gate 8): the same as `--set pro`, below. The free
#             sets and what they capture are unchanged by it; its PNGs go to their own folder.
#
#   --size    a `simctl ui content_size` value (default: accessibility-extra-extra-extra-large,
#             the largest one). `default` means `large`, the size a fresh device ships with; that
#             mode is the store-screenshot layout check (M1 acceptance 7): a set taken before a
#             Dynamic Type change and one after must match up to sub-pixel text rendering.
#   --out     where the PNGs go (default: build/a11y/<size>/, with `default` for `large`, plus
#             `-<lang>` when --lang is given).
#   --device  the simulator (default "iPhone 17 Pro Max", the screenshot device — see the
#             global notes; the E2E kit holds "iPhone 17 Pro", and from 1.4.0 the hosted tests
#             run on "iPhone 17" under /tmp/lock-iphone-17, scripts/ci/run_hosted_tests.sh). An
#             existing simulator is always reused: this never creates, erases or clones one.
#             The iPad captures (RELEASE-1.4.0.md D7) use "iPad Pro 13-inch (M5)". CLI Pulse's
#             capture script drives that iPad and takes no lock, so check it is not in use first.
#             A UDID is taken as it is; a name must match exactly one device on the runtime
#             STRIDE_SIM_RUNTIME (default 27.0), or the run stops naming every match (the global
#             simulator rule: exact name and runtime, never a guess).
#   --app     skip the build and install this .app instead — e.g. one built from another
#             checkout, to capture a before/after pair from the same script. It must be a
#             Debug build: `-demo`, `-paywall` and `-openHistory` are compiled out of Release.
#   --lang    run every launch in this system language: en, es, ja, ko, zh-Hans or zh-Hant
#             (`-AppleLanguages (<code>)` plus the matching `-AppleLocale`, e.g. ja_JP). The in-app
#             picker is pinned to "System Default" for the launch (`-stride_app_language ""`, the
#             argument domain again), so a language picked on the device earlier cannot win.
#             Without --lang the launches carry no language arguments at all, as before.
#   --set     which captures: `core` (the tabs, the paywall and History — the 1.3.0 set plus
#             1.4.1's), `history` (History alone, for RELEASE-1.4.1.md gate 8), `sync` (the M2 sync
#             UI, below) or `all` (default) — the FREE sets; `pro` (the Pro sweep, below; its own
#             default folder, build/a11y/pro-<size>[-<lang>]); `store` (the App Store frames
#             scripts/screenshots.sh takes through this script, below; build/a11y/store-…).
#   Anything else is passed to xcodebuild (the package-cache flags, typically).
#
# The Pro sweep (`--pro`, RELEASE-1.4.2.md W8 and gate 8; D14's DEBUG switches). `-demoPro` makes
# the app Pro and, with `-demo`, seeds DemoData.Scenario.pro (two groups, Morning Run with Insights'
# lines — 2 Monday to Wednesday, 3 from Thursday, when momentum has 4 counted days to compare —
# one started 10 days ago, last week with both highlights; DemoData.swift). Where a
# FREE user is drawn over the same data it passes `-demoScenario pro` without `-demoPro`. Wave A
# only (RELEASE-1.4.2.md N1): no Wave B navigation.
#   20_pro_today            Today, Pro, with the two groups (no card: `-inlineCard none`).
#   21_today_card_pro       Today with the "Your week" card, Pro (`-inlineCard week`: "Last week:
#   21_today_card_free      N%"), and free over the same data (no number).
#   22_stats_pro[_<anchor>] Statistics, Pro: the top, then each Pro card (insights, trend, strength,
#                           beststreaks); at accessibility sizes also the detail card.
#   23_stats_young_<anchor> the habit started 10 days ago (`-statsHabit "Drink Water"`): Insights'
#                           first-week or true line, Strength "Not started" and one tile (D7).
#   24_stats_locked_preview free over the Pro data: the locked card's preview ("Stride Pro has N
#                           insights", D12).
#   25_review_this, _last   the Weekly Review on this week and on last week (DEBUG `-openReview`).
#   26_review_free_paywall  free, the same request: the paywall with the `.weeklyReview` trigger.
#   1.5.0 (RELEASE-1.5.0.md V5, gate 5; the scenario adds Swim, met from Wednesday, a Journal
#   left open yesterday, and a perfect Saturday last week):
#   25_review_two_weeks_back the review on the week before last (`-openReview <yyyy-mm-dd>`).
#   25_review_this_at_reviewAtRisk, _at_reviewBreakdown, 25_review_last_at_reviewBreakdown
#                           the review's lower rows (`-scrollTo`, SweepScroll): "At risk this
#                           week" (Yoga, Friday to Sunday; none Monday to Thursday) and the strips.
#   27_today_missed_pro, _free  Today's missed-yesterday card (`-inlineCard missed`: Journal, 1).
#   27_today_reminder_offer the reminder offer (`-inlineCard reminder`).
#   28_today_rows_pro, _free Today scrolled to its rows (`-scrollTo todayHabits`): the D7 words,
#                           at risk first; free over the same data shows the same words (X0 free).
#   30_paywall_<fixture>    every PaywallFixture (`-paywall -paywallFixture <name>`); at
#                           accessibility sizes also `_at_cta` and `_at_terms`
#                           (`-paywallScrollTo`), where the bar is in the scroll (gate 2).
#   Top-only still: the review's highlights at the very bottom.
#   1.5.1 (RELEASE-1.5.1.md G6, gate 5):
#   40_stats_all_pro[_at_overview], 40_stats_group_Health_pro[_at_overview]
#                           Statistics on All and on Health (`-openStats all|group:<name>`): the
#                           chips and the Overview; at accessibility sizes also _at_overviewMembers
#                           and _at_overviewTrend.
#   41_stats_*_free_at_overview  free over the same data: the locked Overview card.
#   42_review_last_at_reviewNotes  the review's notes (`-scrollTo reviewNotes`).
#   43_group_editor_new, _edit     the group editor sheet (`-openGroupEditor new|<name>`).
#   44_settings_groups_*, 44_settings_weekly_review_*  Settings' Groups (`settingsGroups@bottom`)
#                           and Weekly Review sections, Pro and free (the crowns).
#   45_review_from_notification_pro, _free  the notification's tap, cold (`-reviewNotification`).
#   46_share_notes_off, _on last week's share image (the demo's notes are there), written by the
#                           app (`-shareReview <path> -shareReviewWeek last`).
# The first-run set (`--set firstrun`; RELEASE-1.5.3.md S2, gate 4): 60_firstrun_habits and
# 60_firstrun_reminder (`-firstRun`), the tops of both screens; at accessibility sizes scroll by hand.
# The store set (`--set store`; RELEASE-1.5.2.md S2): 01_today, stats_top, stats_heatmap,
# 04_schedule and 05_reminders on a free account (`-demoScenario store`: 12 weeks of history, 3 of
# 5 done today; the editor is Meditate's, Monday to Friday at 7:30), then 06_weekly_review (last
# week) and 07_overview, both `-demoPro`. `-demoNames` puts the habits' names in the run's
# language. scripts/screenshots.sh cuts the two stats_* captures into the third frame and draws
# the captions.
#
# Every PNG this run writes goes through a blank-frame check (scripts/frame_check.swift), and the
# app must still be running when it is taken (the pid `simctl launch` printed; a launch crash
# leaves the Home screen in the PNG). One that comes back blank (a window with nothing drawn, as
# three 1.4.1 store frames did under load) or without the app is retaken once after a longer
# wait; one that fails again is reported with ✗ and the sweep exits 1 after putting the simulator
# back. SETTLE must be whole seconds.
#
# What it does: builds Stride (Debug, its own derived data) unless --app is given; boots the
# simulator if it is not booted; sets the content size, light appearance and a fixed 9:41
# status bar (so two runs diff cleanly); launches with `-demo -tab <n>` for Today, Stats and
# Settings, with `-demo -paywall` for the paywall and with `-demo -openHistory` for History;
# captures each with `simctl io screenshot`.
# Stats is captured seven times: the top, then scrolled to Insights, the 8-week trend, Strength,
# the top 5 streaks (1.4.1), By Weekday and the Activity heatmap with the DEBUG-only
# `-statsScrollTo <anchor>` (StatsView).
# The default-size run (`--size default`) also takes the habit's detail card at the two sizes
# between it and the accessibility ones, which no run of its own covers:
# 02_stats_detail_extra-large.png and 02_stats_detail_extra-extra-extra-large.png. The card's
# header keeps Edit history and Share beside the name only while the name's widest word fits
# there (DetailCardHeaderLayout), so these are the sizes where it changes. The habit shown is
# "Morning Run", the demo set's first. The header depends on the width too: for the narrow case
# add `--device "iPhone 17e"` (about 390 pt, the narrowest iPhone simulator on this Mac in
# 2026-10) and `--lang es`, whose "Editar historial" is the widest button. The hosted
# StatsRenderTests measure the header at 375 pt.
# History (RELEASE-1.4.1.md D6; gate 8 needs it at default and AX5 sizes) is a shell sheet that only
# a tap opens, so it comes from the DEBUG-only `-openHistory <habit name | index>
# [-historyDay <days from today>]` (StrideApp.launchHistoryRequest), over Stats (`-tab 1`, where
# "Edit history" is), for "Read 30 min", the demo set's second habit:
#   05_history             today, a checked day: the toggle on and the note field open;
#   05_history_past        twenty days back (`-historyDay -20`), older than the demo set's 15 days
#                          of check-ins: an unchecked day, whose note field says to check in first;
#   05_history*_at_historyEditor
#                          at accessibility sizes only: the same two scrolled to the day's editor
#                          (`-scrollTo historyEditor`, SweepScroll), which sits below the month
#                          grid there. The grid itself stops growing at accessibility2.
# At accessibility sizes Stats is also taken at the detail card (02_stats_detail.png,
# `-statsScrollTo detail`): its four tiles, stacked there, are under the tab bar in 02_stats.
# The standard set never draws a light habit colour, a Description, a noted day or a count habit,
# so the 15_details_* captures (2026-10-17, gate 8) launch `-demoScenario details` (DemoData):
# Morning Run in Yellow with a Description and notes on today's and two days back's check-ins,
# and Drink Water counted, 5 of 8 glasses today.
#   15_details_today       Today: the Description line and today's note under the row; at
#                          accessibility sizes also _at_todayHabits (`-scrollTo todayHabits`), the
#                          rows the tab bar covers in the first frame.
#   15_details_stats       Stats at the detail card: Edit history and Share in a shade of Yellow
#                          that reads on the card.
#   15_details_heatmap     the heatmap's Yellow days and their note dots.
#   15_details_history     Morning Run's History: dark digits on Yellow, today's note, the dots.
#   15_details_history_count
#                          Drink Water's: Orange days, today's ring under its goal, the stepper.
#                          Both also _at_historyEditor at accessibility sizes.
# The `sync` set (1.3.1, DEV-PLAN-1.3.md M2 phase C) draws every new sync state from its DEBUG
# launch scenario, since none of them can be produced on a simulator with no server:
#   10_today_sync_<state>  Today's line under the progress card, `-syncStatus <state>` for
#                          signInAgain, paused, offline, waiting, held, synced, justSynced
#                          (SyncStatusRow.swift; drawn whatever the session says).
#   11_account_<case>      the account screen as the sheet a one-tap sign-in link opens,
#                          `-demoScenario accountConflict | accountUnknownOwner` (fake accounts,
#                          no request; AccountChoiceRouter.demoRequest).
#   12_settings_sync_<s>   Settings' Sync section, `-demoScenario heldRows | recoveredEdits |
#                          syncPaused | syncAll` (SyncSectionDemo; seeds held rows and recovery-
#                          log lines into the demo store when Settings appears).
#   13_settings_deleteAccount  Delete Account's last step (export offer + final button),
#                          `-demoScenario deleteAccount` (a fake signed-in owner; buttons only close).
#   14_restore_handover    the restore's hand-over step "Before You Restore",
#                          `-demoScenario restoreHandover` (a fake previous owner).
#   *_at_<anchor>          at accessibility sizes only: the same screen scrolled to a row with the
#                          DEBUG-only `-scrollTo <anchor>` (SweepScroll in SyncSectionView.swift) —
#                          the account screen's holdings / export / choice buttons, every Sync row
#                          of `syncAll`, and the lower rows of the two sheets (`<anchor>@bottom`
#                          scrolls a row to the bottom edge instead of the top). These replace the
#                          `*_scrollN` frames phase C swiped by hand, which went stale with the
#                          first fix after them and could not be re-taken by the script.
# Not reachable from a launch argument, so not captured: the Settings row that reopens the account
# screen (needs a real signed-in owner conflict).
# The recovery log lives outside the SwiftData store, so `-demo` does not erase it: lines a
# `recoveredEdits` run seeded used to stay on the device and draw "Recovered Edits (3)" into the
# next 03_settings and into the App Store screenshots taken on the same simulator. The sweep
# therefore removes the app's SyncRecoveryLog directory before the first capture and after the
# last, and ends with a plain `-demo` launch that replaces the seeded held rows with the standard
# set. On this screenshot simulator the only writer of either is a DEBUG scenario.
# The simulator's previous content size, appearance, status bar and boot state are ALWAYS put
# back (trap), because the same device takes the App Store screenshots — a sweep that died
# half-way used to leave it at the largest text size, and the next screenshot run would have
# uploaded that.
#
# Known limits (read before trusting a "looks fine"):
#   - `simctl` has no touch input to scroll with, so a screen is captured below the fold only
#     where the app scrolls itself on launch: Stats, via `-statsScrollTo`; History and the sync
#     screens, via `-scrollTo`. The first version of this script took the top of each screen
#     only, and at accessibility-XXXL that proved nothing about the charts 1.3.0 made scale —
#     they start two screens down (the 2026-09-27 baseline needed two to three screens of
#     scrolling). Still top-only: Today's lower rows,
#     the Settings habit rows and the paywall price cards; review those by scrolling the booted
#     simulator.
#   - Insights, the 8-week trend, Strength and the top 5 streaks are Pro-only. On a simulator
#     with no purchase (the normal case) 02_stats_insights, _trend, _strength and _beststreaks
#     all show the "Advanced Analytics" locked card.
#   - The paywall's prices come from whatever StoreKit answers `simctl launch` (not Xcode's
#     scheme configuration). On 2026-09-27 they loaded; if they do not, the PNG shows the
#     spinner where the price cards go — raise STRIDE_A11Y_SETTLE or review them in Xcode.
#   - `-demo` REPLACES the app's data on that simulator with the demo set (DemoData.populate:
#     habits, check-ins AND groups — a leftover group once drew a header into the default set).
#   - At the default size the account screen and the Settings Sync section are captured top-only
#     (the `*_at_<anchor>` frames are taken at accessibility sizes, where the fold matters). In the
#     heldRows state the Discard rows are below the fold at every size; `syncAll`'s anchors show
#     them.
#
# Environment:
#   STRIDE_A11Y_DERIVED_DATA  derived data for the build (default
#                             ~/Library/Caches/Stride-build/a11y-dd, persistent and shared by every
#                             checkout; until 1.4.1 it was build/a11y/DerivedData, inside iCloud).
#                             Builds into it take its lock (build_lock_path in
#                             scripts/ci/build_cache.sh), so an iPhone and an iPad sweep started
#                             together build one after the other; Swift packages come from the
#                             shared checkout (spm_cache_args, same file).
#   STRIDE_SPM_DIR            the shared Swift package checkout (scripts/ci/build_cache.sh)
#   STRIDE_A11Y_SETTLE        seconds to wait after each launch before capturing (default 4)
#   STRIDE_SIM_RUNTIME        the iOS runtime a --device NAME is matched on (default 27.0)
#   STRIDE_SIM_LOCK_ROOT      directory for the per-device mutex `lock-<device-slug>` (default
#                             /tmp, the root every project and scripts/sim_e2e/lock.sh use; it
#                             was $TMPDIR before 1.4.0, which excluded nobody). Several agents
#                             or scripts share these simulators; the lock is a directory because
#                             mkdir is atomic. The slug keeps a-z, 0-9 and '-' only:
#                             /tmp/lock-ipad-pro-13-inch-m5, /tmp/lock-iphone-17-pro-max.
#   STRIDE_SIM_LOCK_LABEL     your lock label. When the device's lock is already held under it
#                             (its holder file says label=<it>, e.g. `scripts/sim_e2e/lock.sh
#                             acquire promax <it>`), the sweep runs inside that hold and leaves it
#                             held. Otherwise the sweep takes the lock itself, with a holder file.
#   STRIDE_SIM_LOCK_WAIT      minutes to wait for someone else's lock (default 40); then the
#                             sweep prints BLOCKED and exits 2, touching nothing.
#   (scripts/ci/sim_lock.sh has the lock's details.)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=ci/sim_lock.sh
source "$SCRIPT_DIR/ci/sim_lock.sh"
# shellcheck source=ci/build_cache.sh
source "$SCRIPT_DIR/ci/build_cache.sh"

SIZE="accessibility-extra-extra-extra-large"
OUT=""
WANT="iPhone 17 Pro Max"
APP=""
LANG_CODE=""
SET="all"
XCB_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --size)   SIZE="${2:?--size needs a value}"; shift 2 ;;
        --out)    OUT="${2:?--out needs a value}"; shift 2 ;;
        --device) WANT="${2:?--device needs a value}"; shift 2 ;;
        --app)    APP="${2:?--app needs a value}"; shift 2 ;;
        --lang)   LANG_CODE="${2:?--lang needs a value}"; shift 2 ;;
        --set)    SET="${2:?--set needs a value}"; shift 2 ;;
        --pro)    SET="pro"; shift ;;
        -h|--help) awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
        *)        XCB_ARGS+=("$1"); shift ;;
    esac
done

LABEL="$SIZE"
[[ "$SIZE" == "default" ]] && SIZE="large"
case "$SIZE" in
    extra-small|small|medium|large|extra-large|extra-extra-large|extra-extra-extra-large) ;;
    accessibility-medium|accessibility-large|accessibility-extra-large) ;;
    accessibility-extra-extra-large|accessibility-extra-extra-extra-large) ;;
    *) echo "✗ Unknown content size '$SIZE' (see: xcrun simctl help ui)"; exit 2 ;;
esac
case "$SET" in
    core|history|sync|all) ;;
    pro|store) LABEL="$SET-$LABEL" ;;
    firstrun) ;;
    *) echo "✗ Unknown --set '$SET' (core, history, sync, all, pro, store or firstrun)"; exit 2 ;;
esac
# The language for every launch, in the argument domain (nothing is written to the device).
LANG_ARGS=()
if [[ -n "$LANG_CODE" ]]; then
    case "$LANG_CODE" in
        en) LOCALE_ID=en_US ;; es) LOCALE_ID=es_ES ;; ja) LOCALE_ID=ja_JP ;; ko) LOCALE_ID=ko_KR ;;
        zh-Hans) LOCALE_ID=zh_CN ;; zh-Hant) LOCALE_ID=zh_TW ;;
        *) echo "✗ Unknown --lang '$LANG_CODE' (en, es, ja, ko, zh-Hans, zh-Hant)"; exit 2 ;;
    esac
    LANG_ARGS=(-AppleLanguages "($LANG_CODE)" -AppleLocale "$LOCALE_ID" -stride_app_language "")
    LABEL="$LABEL-$LANG_CODE"
fi
OUT="${OUT:-$PROJECT_DIR/build/a11y/$LABEL}"
SETTLE="${STRIDE_A11Y_SETTLE:-4}"

# Resolve to ONE UDID by the global simulator rule: a UDID as given, or the exact name on exactly
# one runtime, STRIDE_SIM_RUNTIME (default iOS 27.0, the current runtime; "18.5" for the legacy
# device). No match, or more than one, stops the run with the matches named: it never guesses
# between devices (until 1.4.2 it preferred a booted one, then the newest runtime).
RUNTIME="${STRIDE_SIM_RUNTIME:-27.0}"
RESOLVED="$(xcrun simctl list devices available -j | WANT="$WANT" RUNTIME="$RUNTIME" /usr/bin/python3 -I -c '
import json, os, sys
want, runtime_wanted = os.environ["WANT"], os.environ["RUNTIME"]
key_wanted = "com.apple.CoreSimulator.SimRuntime.iOS-" + runtime_wanted.replace(".", "-")
by_udid, by_name = [], []
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if ".SimRuntime.iOS-" not in runtime:
        continue
    version = runtime.split("iOS-")[-1].replace("-", ".")
    for d in devs:
        if d["udid"] == want:
            by_udid.append((d, version))
        elif d["name"] == want:
            by_name.append((d, version, runtime == key_wanted))
if by_udid:
    print("ok " + by_udid[0][0]["udid"])
    sys.exit()
exact = [m for m in by_name if m[2]]
if len(exact) == 1:
    print("ok " + exact[0][0]["udid"])
else:
    named = "; ".join(d["name"] + " iOS " + v + " " + d["udid"] for d, v, _ in by_name) or "none"
    print("%d matches for %r on iOS %s (every runtime: %s)" % (len(exact), want, runtime_wanted, named))
')" || { echo "✗ xcrun simctl list failed (CoreSimulator wedged? killall -9 com.apple.CoreSimulator.CoreSimulatorService)"; exit 1; }
if [[ "$RESOLVED" != "ok "* ]]; then
    echo "✗ $RESOLVED."
    echo "  Pass --device <UDID>, or STRIDE_SIM_RUNTIME=<x.y> for another runtime. This script never creates one."
    exit 1
fi
UDID="${RESOLVED#ok }"
NAME="$(xcrun simctl list devices available | grep -F "$UDID" | sed -E 's/^ *(.*) \([0-9A-F-]{36}\).*/\1/' | head -1)"

# ---- build (outside the lock: it does not touch the simulator) ----------------------------
if [[ -z "$APP" ]]; then
    DERIVED="${STRIDE_A11Y_DERIVED_DATA:-$HOME/Library/Caches/Stride-build/a11y-dd}"
    spm_cache_args "$PROJECT_DIR" "${XCB_ARGS[@]+"${XCB_ARGS[@]}"}" || exit 1
    DD_LOCK="$(build_lock_path "$DERIVED")"
    build_lock_take "$DD_LOCK" "a11y_sweep.sh build" || exit 1
    trap 'build_lock_release "$DD_LOCK"' EXIT
    LOG="$(mktemp "${TMPDIR:-/tmp}/stride-a11y-build.XXXXXX")"
    echo "==> Building Stride (Debug) into $DERIVED"
    # CODE_SIGNING_ALLOWED=NO: a simulator runs unsigned apps, and the sweep must not depend on
    # the login keychain being unlocked (see the global notes on codesign under a locked screen).
    if ! xcodebuild build \
        -project "$PROJECT_DIR/Stride.xcodeproj" \
        -scheme Stride \
        -configuration Debug \
        -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$DERIVED" \
        ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES \
        CODE_SIGNING_ALLOWED=NO \
        "${SPM_ARGS[@]+"${SPM_ARGS[@]}"}" \
        "${XCB_ARGS[@]+"${XCB_ARGS[@]}"}" > "$LOG" 2>&1; then
        grep -E "error:" "$LOG" | head -20 | sed 's/^/    /' || true
        echo "✗ Build failed. Full log: $LOG"
        exit 1
    fi
    rm -f "$LOG"
    # A private copy, taken while the lock is held: the derived data is shared by every
    # checkout, and the install happens only after the simulator's lock and a boot, by which
    # time another checkout's sweep may have rebuilt the app there. The lock is released before
    # the simulator's lock is taken, so a sweep never holds one while waiting for the other.
    APP_COPY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stride-a11y-app.XXXXXX")"
    ditto "$DERIVED/Build/Products/Debug-iphonesimulator/Stride.app" "$APP_COPY_DIR/Stride.app"
    build_lock_release "$DD_LOCK"
    trap 'rm -rf "$APP_COPY_DIR"' EXIT
    APP="$APP_COPY_DIR/Stride.app"
fi
[[ -d "$APP" ]] || { echo "✗ No app at $APP"; exit 1; }
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"

# ---- the blank-frame check (header), compiled before the simulator is touched --------------
FRAME_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stride-a11y-frame.XXXXXX")"
trap 'rm -rf "$FRAME_DIR"; [[ -n "${APP_COPY_DIR:-}" ]] && rm -rf "$APP_COPY_DIR"' EXIT
FRAME_CHECK="$FRAME_DIR/frame_check"
if ! xcrun swiftc -O -o "$FRAME_CHECK" "$SCRIPT_DIR/frame_check.swift" >"$FRAME_DIR/build.log" 2>&1; then
    sed 's/^/    /' "$FRAME_DIR/build.log" | head -20
    echo "✗ Could not compile scripts/frame_check.swift (the blank-frame check)"
    exit 1
fi

# ---- the simulator: lock, remember, change, and always put back ---------------------------
LOCK="${STRIDE_SIM_LOCK_ROOT:-/tmp}/lock-$(sim_lock_slug "$NAME")"
LOCK_RC=0
sim_lock_take "$LOCK" a11y_sweep || LOCK_RC=$?
[[ $LOCK_RC -eq 0 ]] || exit "$LOCK_RC"
# Until restore() below takes over: a signal during the next lines must not strand the lock.
trap 'sim_lock_release; rm -rf "$FRAME_DIR"; [[ -n "${APP_COPY_DIR:-}" ]] && rm -rf "$APP_COPY_DIR"' EXIT

APP_COPY_DIR="${APP_COPY_DIR:-}"
BLANK_FILES=()
CAPTURED=0
WAS_BOOTED=0
PREV_SIZE=""
PREV_LOOK=""
restore() {
    local status=$?
    if [[ -n "$PREV_SIZE" ]]; then
        xcrun simctl ui "$UDID" content_size "$PREV_SIZE" >/dev/null 2>&1 \
            || echo "⚠ Could not restore content size $PREV_SIZE on $NAME — set it by hand."
    fi
    [[ -n "$PREV_LOOK" ]] && xcrun simctl ui "$UDID" appearance "$PREV_LOOK" >/dev/null 2>&1 || true
    xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1 || true
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    # A sync run that died half-way still takes its seeded recovery log with it.
    if [[ "$SET" == sync || "$SET" == all ]] && declare -f clear_recovery_log >/dev/null; then clear_recovery_log || true; fi
    [[ $WAS_BOOTED -eq 0 ]] && xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
    # Only a lock this run took (never the caller's STRIDE_SIM_LOCK_LABEL hold).
    sim_lock_release
    rm -rf "$FRAME_DIR"
    [[ -n "$APP_COPY_DIR" ]] && rm -rf "$APP_COPY_DIR"
    # Blank frames (header) fail the run, after everything above is put back.
    if [[ $status -eq 0 && ${#BLANK_FILES[@]} -gt 0 ]]; then
        echo "✗ ${#BLANK_FILES[@]} blank frame(s), still blank after a retake:"
        printf '    %s\n' "${BLANK_FILES[@]}"
        status=1
    fi
    exit $status
}
trap restore EXIT
trap 'exit 130' INT TERM

if xcrun simctl list devices | grep -F "$UDID" | grep -q "(Booted)"; then
    WAS_BOOTED=1
else
    echo "==> Booting $NAME"
    xcrun simctl boot "$UDID"
fi
xcrun simctl bootstatus "$UDID" -b >/dev/null

# Read before writing: the trap restores whatever these were, so a value we could not read
# (unknown/unsupported) is left alone rather than "restored" to something invented.
cur="$(xcrun simctl ui "$UDID" content_size 2>/dev/null || true)"
[[ "$cur" =~ ^(extra-|small|medium|large|accessibility-) ]] && PREV_SIZE="$cur"
cur="$(xcrun simctl ui "$UDID" appearance 2>/dev/null || true)"
[[ "$cur" == light || "$cur" == dark ]] && PREV_LOOK="$cur"

echo "==> $NAME ($UDID): content size $SIZE (was ${PREV_SIZE:-unknown}), light, 9:41"
xcrun simctl ui "$UDID" content_size "$SIZE"
xcrun simctl ui "$UDID" appearance light
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl install "$UDID" "$APP"

mkdir -p "$OUT"
# The recovery log a `recoveredEdits` scenario seeds (see the header): gone before the first
# capture, so 03_settings shows no Recovered Edits row, and again after the last.
clear_recovery_log() {
    local data
    data="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null)" || return 0
    rm -rf "$data/Library/Application Support/SyncRecoveryLog"
}
clear_recovery_log
# -stride_onboarding_completed YES lands in UserDefaults' argument domain for this launch only,
# so StrideApp skips the first-run onboarding cover without writing anything to the device.
# -inlineCard none (RELEASE-1.4.2.md D14): no "Your week" card on Today, whatever the weekday, so a
# run on a Monday or Tuesday draws the same Today as any other day, and the app writes none of the
# card's state (the free cap's weeks) into the device's defaults. Every launch here is a FREE one.
# The Pro sweep captures the card on purpose: `capture --card week <file> …` REPLACES `none` here
# for that one call (an argument, so nothing in the environment can change a free launch). A second
# `-inlineCard` in "$@" would not be read (the app takes the first).
#
# Each PNG then goes through two checks; a failure is retaken once, after twice the settle time,
# and one that fails again is listed in BLANK_FILES, which fails the run:
#   - the app is still running after the screenshot: `simctl launch` prints its pid, a host
#     process, so a launch that crashed (the Home screen in the PNG) is caught however it looks;
#   - the blank-frame check (header).
capture() {
    local card=none
    if [[ "$1" == --card ]]; then card="$2"; shift 2; fi
    local file="$1"; shift
    local attempt verdict launched pid
    for attempt in 1 2; do
        xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
        launched="$(xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -stride_onboarding_completed YES -inlineCard "$card" \
            "${LANG_ARGS[@]+"${LANG_ARGS[@]}"}" "$@" 2>&1)" || true
        pid="$(sed -n "s/^$BUNDLE_ID: *\([0-9][0-9]*\)$/\1/p" <<<"$launched" | head -1)"
        sleep $(( SETTLE * attempt ))
        xcrun simctl io "$UDID" screenshot --type=png "$OUT/$file" >/dev/null 2>&1
        if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
            echo "    ⚠ $file: the app is not running after the screenshot (launch said: $(tr '\n' ' ' <<<"$launched")) — retaking"
            continue
        fi
        if verdict="$("$FRAME_CHECK" "$OUT/$file")"; then
            CAPTURED=$((CAPTURED + 1))
            echo "    ✓ $file"
            return 0
        fi
        echo "    ⚠ $file: $(awk '{ print $1, $2 }' <<<"$verdict") ink — retaking after $(( SETTLE * 2 )) s"
    done
    BLANK_FILES+=("$OUT/$file")
    echo "    ✗ $file is blank, or the app was not running, after a retake"
}
if [[ "$SET" == core || "$SET" == all ]]; then
    capture 01_today.png    -tab 0
    capture 02_stats.png    -tab 1
    if [[ "$SIZE" == large ]]; then
        # The sizes between the default and the accessibility ones (header), then back.
        for between in extra-large extra-extra-extra-large; do
            xcrun simctl ui "$UDID" content_size "$between"
            capture "02_stats_detail_$between.png" -tab 1 -statsScrollTo detail
        done
        xcrun simctl ui "$UDID" content_size "$SIZE"
    fi
    capture 02_stats_insights.png -tab 1 -statsScrollTo insights
    capture 02_stats_trend.png    -tab 1 -statsScrollTo trend
    capture 02_stats_strength.png -tab 1 -statsScrollTo strength
    capture 02_stats_beststreaks.png -tab 1 -statsScrollTo beststreaks
    capture 02_stats_weekday.png  -tab 1 -statsScrollTo weekday
    capture 02_stats_heatmap.png  -tab 1 -statsScrollTo heatmap
    if [[ "$SIZE" == accessibility-* ]]; then
        capture 02_stats_detail.png -tab 1 -statsScrollTo detail
    fi
    capture 03_settings.png -tab 2
    capture 04_paywall.png  -tab 0 -paywall
    # What the standard set never draws (header): `-demoScenario details`.
    capture 15_details_today.png   -tab 0 -demoScenario details
    if [[ "$SIZE" == accessibility-* ]]; then
        capture 15_details_today_at_todayHabits.png -tab 0 -demoScenario details -scrollTo todayHabits
    fi
    capture 15_details_stats.png   -tab 1 -demoScenario details -statsScrollTo detail
    capture 15_details_heatmap.png -tab 1 -demoScenario details -statsScrollTo heatmap
fi
if [[ "$SET" == pro ]]; then
    # The Pro sweep (header). `-demoPro` with `-demo` seeds DemoData.Scenario.pro; `-demoScenario
    # pro` without it draws the same data for a free user.
    PRO=(-demoPro)
    FREE_OVER_PRO=(-demoScenario pro)
    capture 20_pro_today.png -tab 0 "${PRO[@]}"
    capture --card week 21_today_card_pro.png -tab 0 "${PRO[@]}"
    capture --card week 21_today_card_free.png -tab 0 "${FREE_OVER_PRO[@]}"
    capture 22_stats_pro.png -tab 1 "${PRO[@]}"
    for anchor in insights trend strength beststreaks; do
        capture "22_stats_pro_$anchor.png" -tab 1 "${PRO[@]}" -statsScrollTo "$anchor"
    done
    if [[ "$SIZE" == accessibility-* ]]; then
        capture 22_stats_pro_detail.png -tab 1 "${PRO[@]}" -statsScrollTo detail
    fi
    for anchor in insights strength; do
        capture "23_stats_young_$anchor.png" -tab 1 "${PRO[@]}" -statsHabit "Drink Water" -statsScrollTo "$anchor"
    done
    capture 24_stats_locked_preview.png -tab 1 "${FREE_OVER_PRO[@]}" -statsScrollTo insights
    capture 25_review_this.png -tab 1 "${PRO[@]}" -openReview this
    capture 25_review_last.png -tab 1 "${PRO[@]}" -openReview last
    capture 26_review_free_paywall.png -tab 1 "${FREE_OVER_PRO[@]}" -openReview last
    # RELEASE-1.5.0.md V5 and gate 5 (header): a third week, the review's lower rows, Today's two
    # D5 cards, Today's rows (the at-risk words), free and Pro.
    capture 25_review_two_weeks_back.png -tab 1 "${PRO[@]}" -openReview "$(date -v-14d +%F)"
    for anchor in reviewAtRisk reviewBreakdown; do
        capture "25_review_this_at_$anchor.png" -tab 1 "${PRO[@]}" -openReview this -scrollTo "$anchor"
    done
    capture 25_review_last_at_reviewBreakdown.png -tab 1 "${PRO[@]}" -openReview last -scrollTo reviewBreakdown
    capture --card missed 27_today_missed_pro.png -tab 0 "${PRO[@]}"
    capture --card missed 27_today_missed_free.png -tab 0 "${FREE_OVER_PRO[@]}"
    capture --card reminder 27_today_reminder_offer.png -tab 0 "${PRO[@]}"
    capture 28_today_rows_pro.png -tab 0 "${PRO[@]}" -scrollTo todayHabits
    capture 28_today_rows_free.png -tab 0 "${FREE_OVER_PRO[@]}" -scrollTo todayHabits
    # RELEASE-1.5.1.md G6 and gate 5 (header): Statistics' All and a group (the Overview, and the
    # locked card for free), the group editor, Settings' Groups and Weekly Review sections, the
    # review's notes, the notification's tap, and the share image. Today's "2/3" headers are in
    # 20_pro_today and 28_today_rows_*.
    for scope in all group:Health; do
        name="${scope/group:/group_}"
        capture "40_stats_${name}_pro.png" -tab 1 "${PRO[@]}" -openStats "$scope"
        capture "40_stats_${name}_pro_at_overview.png" -tab 1 "${PRO[@]}" -openStats "$scope" -statsScrollTo overview
        if [[ "$SIZE" == accessibility-* ]]; then
            for anchor in overviewMembers overviewTrend; do
                capture "40_stats_${name}_pro_at_$anchor.png" -tab 1 "${PRO[@]}" -openStats "$scope" -statsScrollTo "$anchor"
            done
        fi
        capture "41_stats_${name}_free_at_overview.png" -tab 1 "${FREE_OVER_PRO[@]}" -openStats "$scope" -statsScrollTo overview
    done
    capture 42_review_last_at_reviewNotes.png -tab 1 "${PRO[@]}" -openReview last -scrollTo reviewNotes
    capture 43_group_editor_new.png -tab 2 "${PRO[@]}" -openGroupEditor new
    capture 43_group_editor_edit.png -tab 2 "${PRO[@]}" -openGroupEditor Health
    capture 44_settings_groups_pro.png -tab 2 "${PRO[@]}" -scrollTo settingsGroups@bottom
    capture 44_settings_groups_free.png -tab 2 "${FREE_OVER_PRO[@]}" -scrollTo settingsGroups@bottom
    capture 44_settings_weekly_review_pro.png -tab 2 "${PRO[@]}" -scrollTo settingsWeeklyReview
    capture 44_settings_weekly_review_free.png -tab 2 "${FREE_OVER_PRO[@]}" -scrollTo settingsWeeklyReview
    # `-reviewNotification`: the tap, cold. Pro opens last week's review; free stays on Today.
    capture 45_review_from_notification_pro.png -tab 0 "${PRO[@]}" -reviewNotification
    capture 45_review_from_notification_free.png -tab 0 "${FREE_OVER_PRO[@]}" -reviewNotification
    # The share image (`-shareReview <path>`, D6), notes off and on: the app writes the PNG
    # itself (simctl cannot tap Share) into its own container's tmp, which it may always write
    # (a path under ~/Documents may be refused it), and it is copied out from there; then the same
    # blank-frame check.
    container="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)"
    for notes in off on; do
        file="46_share_notes_$notes.png"
        extra=(); [[ "$notes" == on ]] && extra=(-shareReviewNotes)
        /usr/bin/trash "$OUT/$file" "$container/tmp/$file" 2>/dev/null || true
        xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
        xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -stride_onboarding_completed YES -inlineCard none \
            "${LANG_ARGS[@]+"${LANG_ARGS[@]}"}" "${PRO[@]}" -shareReview "$container/tmp/$file" -shareReviewWeek last \
            "${extra[@]+"${extra[@]}"}" >/dev/null 2>&1 || true
        # Up to three settles: a first launch after a size change draws late.
        for _ in 1 2 3; do
            sleep "$SETTLE"
            [[ -f "$container/tmp/$file" ]] && break
        done
        [[ -f "$container/tmp/$file" ]] && cp "$container/tmp/$file" "$OUT/$file"
        if [[ -f "$OUT/$file" ]] && "$FRAME_CHECK" "$OUT/$file" >/dev/null; then
            CAPTURED=$((CAPTURED + 1))
            echo "    ✓ $file"
        else
            BLANK_FILES+=("$OUT/$file")
            echo "    ✗ $file was not written, or is blank"
        fi
    done
    # Every fixture PaywallFixture names (Shared/PaywallModel.swift), in its order.
    for fixture in loading loadFailed trial ineligible unknownEligibility noOffer pro yen \
                   purchasing pending restored nothingFound restoreFailed purchaseFailed unlocked; do
        capture "30_paywall_$fixture.png" -tab 0 -paywall -paywallFixture "$fixture"
        if [[ "$SIZE" == accessibility-* ]]; then
            for anchor in cta terms; do
                capture "30_paywall_${fixture}_at_$anchor.png" -tab 0 -paywall -paywallFixture "$fixture" \
                    -paywallScrollTo "$anchor"
            done
        fi
    done
    # Back to the plain demo set, as the sync set ends: the next run on this device starts clean.
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -stride_onboarding_completed YES -inlineCard none >/dev/null
    sleep "$SETTLE"
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
fi
if [[ "$SET" == firstrun ]]; then
    capture 60_firstrun_habits.png   -tab 0 -firstRun habits
    capture 60_firstrun_reminder.png -tab 0 -firstRun reminder
fi
if [[ "$SET" == store ]]; then
    # What the App Store frames are made of (header; RELEASE-1.5.2.md S2).
    FREE=(-demoScenario store -demoNames)
    capture 01_today.png         -tab 0 "${FREE[@]}"
    capture stats_top.png        -tab 1 "${FREE[@]}" -statsHabit 1
    capture stats_heatmap.png    -tab 1 "${FREE[@]}" -statsHabit 1 -statsScrollTo heatmap
    capture 04_schedule.png      -tab 0 "${FREE[@]}" -openHabitEditor 3
    capture 05_reminders.png     -tab 0 "${FREE[@]}" -openHabitEditor 3 -scrollTo reminder
    capture 06_weekly_review.png -tab 1 -demoPro -demoNames -openReview last
    capture 07_overview.png      -tab 1 -demoPro -demoNames -openStats all -statsScrollTo overview
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -stride_onboarding_completed YES -inlineCard none >/dev/null
    sleep "$SETTLE"
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
fi
if [[ "$SET" != sync && "$SET" != pro && "$SET" != store && "$SET" != firstrun ]]; then
    # History (header): over Stats, on today and twenty days back; at accessibility sizes each
    # again at its editor, which the month grid pushes below the fold there.
    HISTORY_HABIT="Read 30 min"
    # The details set's two first (header), so the run still ends on the standard set.
    for which in "history:Morning Run" "history_count:Drink Water"; do
        name="15_details_${which%%:*}"; habit="${which#*:}"
        capture "$name.png" -tab 1 -demoScenario details -openHistory "$habit"
        if [[ "$SIZE" == accessibility-* ]]; then
            capture "${name}_at_historyEditor.png" -tab 1 -demoScenario details -openHistory "$habit" \
                -scrollTo historyEditor
        fi
    done
    capture 05_history.png      -tab 1 -openHistory "$HISTORY_HABIT"
    capture 05_history_past.png -tab 1 -openHistory "$HISTORY_HABIT" -historyDay -20
    if [[ "$SIZE" == accessibility-* ]]; then
        capture 05_history_at_historyEditor.png -tab 1 -openHistory "$HISTORY_HABIT" -scrollTo historyEditor
        capture 05_history_past_at_historyEditor.png -tab 1 -openHistory "$HISTORY_HABIT" -historyDay -20 \
            -scrollTo historyEditor
    fi
fi
if [[ "$SET" == sync || "$SET" == all ]]; then
    for state in signInAgain paused offline waiting held synced justSynced; do
        capture "10_today_sync_$state.png" -tab 0 -syncStatus "$state"
    done
    # Below the fold only where there is one: accessibility sizes.
    SCROLLED=0
    [[ "$SIZE" == accessibility-* ]] && SCROLLED=1
    for case in conflict unknownOwner; do
        scenario="account$(tr '[:lower:]' '[:upper:]' <<<"${case:0:1}")${case:1}"
        capture "11_account_$case.png" -tab 0 -demoScenario "$scenario"
        if [[ $SCROLLED -eq 1 ]]; then
            for anchor in accountHoldings accountExport accountChoices; do
                capture "11_account_${case}_at_$anchor.png" -tab 0 -demoScenario "$scenario" -scrollTo "$anchor"
            done
        fi
    done
    for scenario in heldRows recoveredEdits syncPaused syncAll; do
        # Each state on its own: `recoveredEdits` otherwise leaves its three lines for the
        # `syncPaused` capture after it (the first run drew "Recovered Edits (3)" there).
        xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
        clear_recovery_log
        capture "12_settings_sync_$scenario.png" -tab 2 -demoScenario "$scenario"
    done
    if [[ $SCROLLED -eq 1 ]]; then
        # `syncAll` re-seeds the same three lines on every launch (it clears them first).
        for anchor in syncPaused syncHeld syncConvertible-not_owned syncConvertible-tombstoned \
                      syncRecovered syncFullResync; do
            capture "12_settings_sync_syncAll_at_$anchor.png" -tab 2 -demoScenario syncAll -scrollTo "$anchor"
        done
    fi
    # The two sheets, over a Settings with no seeded rows behind them.
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    clear_recovery_log
    capture 13_settings_deleteAccount.png -tab 2 -demoScenario deleteAccount
    capture 14_restore_handover.png       -tab 2 -demoScenario restoreHandover
    if [[ $SCROLLED -eq 1 ]]; then
        # deleteExport is taken bottom-aligned (`@bottom`): the message fills the first frame, and
        # what sits between it and the export rows is the "Signed in as" address line.
        capture 13_settings_deleteAccount_at_deleteExport.png -tab 2 -demoScenario deleteAccount -scrollTo deleteExport@bottom
        for anchor in deleteRecoveredEdits deleteConfirm; do
            capture "13_settings_deleteAccount_at_$anchor.png" -tab 2 -demoScenario deleteAccount -scrollTo "$anchor"
        done
        capture 14_restore_handover_at_handoverRestore.png -tab 2 -demoScenario restoreHandover -scrollTo handoverRestore
    fi
    # Put the store back to the plain demo set (the scenarios above seeded held rows into it),
    # then drop the seeded recovery log: the next screenshot run on this device starts clean.
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -stride_onboarding_completed YES -inlineCard none >/dev/null
    sleep "$SETTLE"
    xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    clear_recovery_log
fi

echo "✓ $CAPTURED PNGs at $SIZE in $OUT, each past the blank-frame check$([[ ${#BLANK_FILES[@]} -gt 0 ]] && echo " (${#BLANK_FILES[@]} blank: below)")"

#!/bin/bash
# The App Store Connect writes for Stride 1.5.0, in order, stopping at the first failure. Each
# one is the owner's go: run it yourself, in a terminal, from the repo root, after the gates are
# green on the final tree (RELEASE-1.5.0.md, Submission checklist):
#
#   scripts/asc_writes_1_5_0.sh              # every step
#   scripts/asc_writes_1_5_0.sh --dry-run    # steps 3-5 as their own dry runs; nothing is written
#
# Every step is re-runnable: each one reads what is live and changes only what differs, so after a
# failure, fix the cause and run the whole script again.
#   1. the 1.5.0 version records on iOS and macOS, MANUAL release, with What's New x6
#      (release.py prepare; it has no dry run, so --dry-run skips it and the steps that need its
#      records say so themselves)
#   2. store metadata: D8's description blocks; the trial clause and the keywords as they are
#      (push_metadata.py; no dry run either, skipped by --dry-run)
#   3. App Review notes from docs/review-notes-1.5.0.md, both platforms (review_notes.py; the demo
#      sign-in fields are kept)
#   4. the three in-app purchases' review notes, D8's Weekly Review sentence (iap_copy.py)
#   5. iOS screenshots, six locales x four display types x six frames, from
#      build/store-screenshots/1.5.0 (scripts/screenshots.sh --all-langs, taken Thursday to
#      Sunday, every frame read by eye). The Mac's APP_DESKTOP set is not touched.
#   6. a read-back of both records (release.py show)
# It uploads no build and submits nothing. After it:
#   scripts/build-appstore.sh all --upload      (never ship.sh)
#   scripts/release.py finish 1.5.0 25 --platform IOS
#   scripts/release.py finish 1.5.0 25 --platform MAC_OS
set -euo pipefail
cd "$(dirname "$0")/.."
V=1.5.0
S=build/store-screenshots/$V
DRY=0
[[ "${1:-}" == "--dry-run" ]] && DRY=1
yes=(--yes); [[ $DRY -eq 1 ]] && yes=()

step() { echo; echo "━━ $* ━━"; }

# The screenshots are checked before anything is written: a missing frame found at step 5 would
# leave the records made and the set half there.
FRAMES=(01_today 02_stats 03_history 04_settings 05_weekly_review 06_advanced_analytics)
LOCALES=(en-US es-ES ja ko zh-Hans zh-Hant)
PAIRS=(APP_IPHONE_67:iphone69 APP_IPHONE_65:iphone65 APP_IPAD_PRO_3GEN_129:ipad13 APP_IPAD_PRO_129:ipad129)
missing=0
for locale in "${LOCALES[@]}"; do
    for pair in "${PAIRS[@]}"; do
        for frame in "${FRAMES[@]}"; do
            f="$S/$locale/${pair##*:}/$frame.png"
            [[ -f "$f" ]] || { echo "✗ missing $f"; missing=1; }
        done
    done
done
if [[ $missing -ne 0 ]]; then
    echo "✗ $S is not a complete set (scripts/screenshots.sh --version $V --all-langs). Nothing was written."
    exit 1
fi

if [[ $DRY -eq 1 ]]; then
    step "1/6 version records: skipped (release.py prepare has no dry run)"
else
    step "1/6 version records";       python3 scripts/release.py prepare $V
fi
if [[ $DRY -eq 1 ]]; then
    step "2/6 store metadata: skipped (push_metadata.py has no dry run)"
else
    step "2/6 store metadata";        python3 scripts/push_metadata.py $V
fi
step "3/6 App Review notes";          python3 scripts/review_notes.py $V ${yes[@]+"${yes[@]}"}
step "4/6 in-app purchase notes";     python3 scripts/iap_copy.py ${yes[@]+"${yes[@]}"}
step "5/6 screenshots (iOS, ${#LOCALES[@]} locales)"
for locale in "${LOCALES[@]}"; do
    sets=()
    for pair in "${PAIRS[@]}"; do
        sets+=(--set "${pair%%:*}")
        for frame in "${FRAMES[@]}"; do sets+=("$S/$locale/${pair##*:}/$frame.png"); done
    done
    python3 scripts/store_screenshots.py upload --platform IOS --version $V --locale "$locale" \
        "${sets[@]}" ${yes[@]+"${yes[@]}"}
done
step "6/6 read-back";                 python3 scripts/release.py show $V

echo
if [[ $DRY -eq 1 ]]; then
    echo "✓ Dry run: nothing was written."
else
    echo "✓ All $V App Store Connect writes done. No build was uploaded and nothing was submitted."
fi

#!/bin/bash
# The iOS App Store screenshot sets, captured from the app on the simulators, for every locale
# (RELEASE-1.4.2.md O9 and D19; W8).
#
#   scripts/screenshots.sh [--version <x.y.z>] [--lang <code>]... [--all-langs]
#                          [--device iphone] [--out <dir>] [--app <Stride.app>]
#                          [extra xcodebuild args...]
#
#   --version    the folder's version (default: MARKETING_VERSION in project.yml)
#   --lang       en, es, ja, ko, zh-Hans or zh-Hant; repeatable (default: en only)
#   --all-langs  all six, en first
#   --device     only iphone ("iPhone 17 Pro Max") since the frames have captions (1.5.2); the
#                iPad's come with 1.5.2's step B
#   --out        the version folder (default build/store-screenshots/<version>, where
#                scripts/store_screenshots.py expects a fresh capture)
#   --app        a Debug Stride.app to install instead of building one
#
# The frames, in the store's order (RELEASE-1.5.2.md S2), are captures from
# `scripts/a11y_sweep.sh --set store --size default` (which also locks the simulator, fixes light
# appearance and a 9:41 status bar, and puts the device back afterwards) under the captions of
# metadata/screenshot_captions.json, drawn by scripts/caption_frames.swift:
#   01_today, 04_schedule, 05_reminders   free, the `store` demo set;
#   02_widget                             free: the large widget alone, cut by hand from a Home
#                                         Screen into <out>/widget/<lang>.png (`simctl` cannot
#                                         place a widget). Without that file the frame is left out.
#                                         How it was taken for 1.5.2 is in RELEASE-1.5.2.md (S2, frames);
#   03_history                            free: three cards cut from two Statistics captures (a
#                                         habit's streaks, By Weekday, the heatmap), without the
#                                         locked Pro card between them;
#   06_weekly_review, 07_overview         `-demoPro`; their captions say Stride Pro.
# Take the store's Pro frames Thursday to Sunday (the simulator's local day): Insights compares
# this week with last only from its fourth counted day, so Monday to Wednesday Morning Run's card
# has 2 lines (the record and Sunday) instead of 3 (StatsInsights.momentum(for:)). And not on a
# weekend: the `store` set's Meditate rests then. So: Thursday or Friday.
# Each locale's launch carries `-AppleLanguages` / `-AppleLocale` (a11y_sweep.sh --lang), so the
# app's text is that locale's, and `-demoNames` puts the demo habits' names in it too.
# On a busy Mac a screen can take 12 s to appear: set STRIDE_A11Y_SETTLE=15, and look at every frame.
#
# Laid out for scripts/store_screenshots.py, one folder per App Store locale and display type:
#   <out>/<locale>/iphone69   APP_IPHONE_67   1320×2868
#   <out>/<locale>/iphone65   APP_IPHONE_65   1284×2778
# with <locale> en-US, es-ES, ja, ko, zh-Hans or zh-Hant. The raw captures stay in <out>/raw/.
# Each size is drawn from the capture itself, never resized from another size.
#
# Every PNG written goes through scripts/frame_check.swift, the sweep's
# blank-frame check, and its pixel size is checked against the display type; any failure exits 1.
# Nothing is uploaded: the script ends by printing the dry-run upload commands. Each `--yes` is the
# owner's go (O9), after `release.py prepare`.
#
# Until 1.4.2 this script ran generate_screenshots.swift, which draws AppKit mock-ups into
# build/ios-screenshots; store_screenshots.py refuses that folder (the stale pre-1.4.0 captures),
# and no set has used them since 1.4.0. The generator is left as it was, unused.
#
# Environment: STRIDE_A11Y_SETTLE (seconds per launch; default 8 here, as 1.4.1's store run under
# load needed more than the sweep's 4), STRIDE_SIM_LOCK_LABEL, STRIDE_SIM_RUNTIME (the runtime the
# two device names are matched on, default 27.0: exactly one device each, or the sweep stops),
# STRIDE_A11Y_DERIVED_DATA and STRIDE_SPM_DIR, all as in a11y_sweep.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=ci/build_cache.sh
source "$SCRIPT_DIR/ci/build_cache.sh"

VERSION=""
LANGS=()
DEVICES="iphone"
OUT=""
APP=""
XCB_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)   VERSION="${2:?--version needs a value}"; shift 2 ;;
        --lang)      LANGS+=("${2:?--lang needs a value}"); shift 2 ;;
        --all-langs) LANGS=(en es ja ko zh-Hans zh-Hant); shift ;;
        --device)    DEVICES="${2:?--device needs iphone}"; shift 2 ;;
        --out)       OUT="${2:?--out needs a value}"; shift 2 ;;
        --app)       APP="${2:?--app needs a value}"; shift 2 ;;
        -h|--help)   awk 'NR > 1 && !/^#/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
        *)           XCB_ARGS+=("$1"); shift ;;
    esac
done
[[ ${#LANGS[@]} -gt 0 ]] || LANGS=(en)
case "$DEVICES" in
    iphone) DEVICE_KEYS=(iphone) ;;
    *) echo "✗ --device must be iphone (got '$DEVICES'); the captioned iPad frames are 1.5.2's step B"; exit 2 ;;
esac
asc_locale() {
    case "$1" in
        en) echo en-US ;; es) echo es-ES ;; ja|ko|zh-Hans|zh-Hant) echo "$1" ;;
        *) return 1 ;;
    esac
}
for lang in "${LANGS[@]}"; do
    asc_locale "$lang" >/dev/null || { echo "✗ Unknown --lang '$lang' (en, es, ja, ko, zh-Hans, zh-Hant)"; exit 2; }
done
if [[ -z "$VERSION" ]]; then
    VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([0-9.]*\)"\{0,1\} *$/\1/p' "$PROJECT_DIR/project.yml" | head -1)"
    [[ -n "$VERSION" ]] || { echo "✗ No MARKETING_VERSION in project.yml; pass --version"; exit 2; }
fi
OUT="${OUT:-$PROJECT_DIR/build/store-screenshots/$VERSION}"
export STRIDE_A11Y_SETTLE="${STRIDE_A11Y_SETTLE:-8}"
FRAMES=(01_today 02_widget 03_history 04_schedule 05_reminders 06_weekly_review 07_overview)

WORK="$(mktemp -d "${TMPDIR:-/tmp}/stride-screenshots.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---- one Debug build for every run (a11y_sweep.sh would build once per call) --------------
if [[ -z "$APP" ]]; then
    DERIVED="${STRIDE_A11Y_DERIVED_DATA:-$HOME/Library/Caches/Stride-build/a11y-dd}"
    spm_cache_args "$PROJECT_DIR" "${XCB_ARGS[@]+"${XCB_ARGS[@]}"}" || exit 1
    DD_LOCK="$(build_lock_path "$DERIVED")"
    build_lock_take "$DD_LOCK" "screenshots.sh build" || exit 1
    trap 'build_lock_release "$DD_LOCK"; rm -rf "$WORK"' EXIT
    echo "==> Building Stride (Debug) into $DERIVED"
    if ! xcodebuild build -project "$PROJECT_DIR/Stride.xcodeproj" -scheme Stride -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" \
        ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
        "${SPM_ARGS[@]+"${SPM_ARGS[@]}"}" "${XCB_ARGS[@]+"${XCB_ARGS[@]}"}" > "$WORK/build.log" 2>&1; then
        grep -E "error:" "$WORK/build.log" | head -20 | sed 's/^/    /' || true
        echo "✗ Build failed"
        exit 1
    fi
    # A private copy while the lock is held (a11y_sweep.sh does the same, for the same reason).
    ditto "$DERIVED/Build/Products/Debug-iphonesimulator/Stride.app" "$WORK/Stride.app"
    build_lock_release "$DD_LOCK"
    trap 'rm -rf "$WORK"' EXIT
    APP="$WORK/Stride.app"
fi
[[ -d "$APP" ]] || { echo "✗ No app at $APP"; exit 1; }

FRAME_CHECK="$WORK/frame_check"
xcrun swiftc -O -o "$FRAME_CHECK" "$SCRIPT_DIR/frame_check.swift" >"$WORK/frame_check.log" 2>&1 \
    || { cat "$WORK/frame_check.log"; echo "✗ Could not compile scripts/frame_check.swift"; exit 1; }

CAPTION="$WORK/caption_frames"
xcrun swiftc -O -o "$CAPTION" "$SCRIPT_DIR/caption_frames.swift" >"$WORK/caption_frames.log" 2>&1 \
    || { cat "$WORK/caption_frames.log"; echo "✗ Could not compile scripts/caption_frames.swift"; exit 1; }

device_name() { [[ "$1" == iphone ]] && echo "iPhone 17 Pro Max" || echo "iPad Pro 13-inch (M5)"; }

# ---- capture: one store-set sweep per locale and device ----------------------------------
FAILED=0
for lang in "${LANGS[@]}"; do
    for key in "${DEVICE_KEYS[@]}"; do
        raw="$OUT/raw/$lang/$key"
        echo "==> $lang, $(device_name "$key")"
        rm -rf "$raw"
        if ! "$SCRIPT_DIR/a11y_sweep.sh" --set store --size default --lang "$lang" \
                --device "$(device_name "$key")" --app "$APP" --out "$raw"; then
            echo "✗ The store sweep failed for $lang on $(device_name "$key") (above)"
            FAILED=1
        fi
    done
done

# ---- cut the cards, draw the captions, check ----------------------------------------------
LAYOUT=("iphone69 iphone 1320x2868" "iphone65 iphone 1284x2778")   # <display folder> <raw device> <size>
WRITTEN=()
for lang in "${LANGS[@]}"; do
    locale="$(asc_locale "$lang")"
    raw="$OUT/raw/$lang/iphone"
    frames=("${FRAMES[@]}")
    if [[ -f "$OUT/widget/$lang.png" ]]; then
        cp "$OUT/widget/$lang.png" "$raw/02_widget.1.png"
    else
        echo "  ⚠ $locale: no $OUT/widget/$lang.png, so no widget frame"
        frames=("${FRAMES[@]/02_widget/}")
    fi
    # Cards of a free habit's Statistics: the totals, the habit's streaks, the locked card, By
    # Weekday, the heatmap. The third frame takes the second, and the last two.
    "$CAPTION" --crop-card "$raw/stats_top.png" "$raw/03_history.1.png" 2 \
        && "$CAPTION" --crop-card "$raw/stats_heatmap.png" "$raw/03_history.2.png" -2 \
        && "$CAPTION" --crop-card "$raw/stats_heatmap.png" "$raw/03_history.3.png" -1 || FAILED=1
    for entry in "${LAYOUT[@]}"; do
        read -r folder key size <<<"$entry"
        dest="$OUT/$locale/$folder"
        rm -rf "$dest"
        # Unquoted on purpose: the frame left out above is an empty word.
        # shellcheck disable=SC2068
        "$CAPTION" "$PROJECT_DIR/metadata/screenshot_captions.json" "$locale" "$raw" "$dest" "$size" ${frames[@]} || FAILED=1
        for frame in ${frames[@]}; do
            [[ -f "$dest/$frame.png" ]] || { echo "  ✗ $locale/$folder/$frame.png was not drawn"; FAILED=1; continue; }
            dims="$(sips -g pixelWidth -g pixelHeight "$dest/$frame.png" | awk '/pixelWidth:/ { w = $2 } /pixelHeight:/ { h = $2 } END { print w "x" h }')"
            [[ "$dims" == "$size" ]] || { echo "  ✗ $locale/$folder/$frame.png is $dims, not $size"; FAILED=1; }
            WRITTEN+=("$dest/$frame.png")
        done
    done
done

echo "==> Blank-frame check of all ${#WRITTEN[@]} PNGs"
if [[ ${#WRITTEN[@]} -gt 0 ]]; then
    if ! "$FRAME_CHECK" "${WRITTEN[@]}" > "$WORK/frames.txt"; then
        grep -v '^ok' "$WORK/frames.txt" | sed 's/^/  ✗ /'
        FAILED=1
    else
        echo "  ✓ none blank"
    fi
fi

if [[ $FAILED -ne 0 ]]; then
    echo "✗ Not a complete set: fix the above before any upload."
    exit 1
fi

echo ""
echo "✓ ${#WRITTEN[@]} PNGs in $OUT (${#LANGS[@]} locale(s): ${LANGS[*]})."
echo "  Dry runs (no --yes; the owner's go per --yes, after \`release.py prepare\`):"
for lang in "${LANGS[@]}"; do
    locale="$(asc_locale "$lang")"
    line="  scripts/store_screenshots.py upload --platform IOS --version $VERSION --locale $locale"
    for entry in "${LAYOUT[@]}"; do
        read -r folder key size <<<"$entry"
        case "$folder" in iphone69) type=APP_IPHONE_67 ;; iphone65) type=APP_IPHONE_65 ;; esac
        line+=" --set $type"
        for file in "$OUT/$locale/$folder"/*.png; do line+=" $file"; done
    done
    echo "$line"
done

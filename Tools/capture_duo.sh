#!/usr/bin/env bash
#
# Captures Pinline's MAIN APP on the iPhone Duo: the COVER panel (1398x2034) and the INNER
# panel (2853x2007 landscape when unfolded) — App Store slot APP_IPHONE_DUO. Mirrors the
# main-app leg of Tools/capture_store_screenshots.sh (CAP_ONLY=app): same four scenes, same
# -pinlineScreenshotRoute launch routes. The iMessage store leg is out of scope.
#
# Differences from the iPhone rig (a Duo sim must never be erased, rebooted or shut down —
# a reboot drops the unfolded posture):
#   - no simulator erase and no SYSTEM-language change + reboot; per-locale sets use
#     -AppleLanguages/-AppleLocale launch arguments only (so Messages/status bar stay English;
#     the app's own strings localize);
#   - no two-frame stability loop: one settled capture per scene via cap_duo_shot.
#
# PRECONDITION: two booted iPhone Duo simulators, one folded (cover live) and one unfolded
# (inner live). A fresh boot always comes up folded and the fold cannot be scripted, so unfold
# one in Xcode's device hub once. See _shared/screenshots/capture-lib.sh (cap_duo_*).
#
# Each scene is captured ONLY on the panel DUO_PLAN (.local-screenshots.conf) assigns it.
# Output: screenshots/iphone-duo-cover/ and screenshots/iphone-duo-inner/ (+ <locale>/ subdirs
# when CAP_LOCALES is set, e.g. CAP_LOCALES=big8 or a space list).
# Env: CAP_SKIP_CLEAN=1 keeps existing frames/locale dirs (English recapture over other sets).
# Usage: ./Tools/capture_duo.sh
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
# shellcheck disable=SC1091
source "$PROJECT_ROOT/../_shared/screenshots/capture-lib.sh"

BUNDLE_ID="com.blainemiller.pinline"
export CAP_APP_NAME="Pinline"
export CAP_STATUSBAR_STRIP=0.032   # wide panels: keep the OCR leak band shallow
OUT_DIR="$PROJECT_ROOT/screenshots"

# "<file>|<route>|<settle seconds>" — identical to APP_SCENES in capture_store_screenshots.sh
SCENES=(
    "01-menu|menu|5"
    "02-gameplay-olympic|game-olympic|12"
    "03-gameplay-animals|game-animals|12"
    "04-results|results|5"
)

xcodegen generate > /dev/null
cap_duo_prepare "Pinline.xcodeproj" "Pinline" "$BUNDLE_ID" "$HOME/Library/Developer/Xcode/DerivedData/pinline-shots-duo"

# Each screen is shown ONCE, opened (inner) or folded (cover) — the plan lives in
# .local-screenshots.conf (DUO_PLAN=(01:inner 02:cover ...)).
# shellcheck disable=SC1091
source "$PROJECT_ROOT/.local-screenshots.conf"
plan_posture() { local e; for e in "${DUO_PLAN[@]}"; do [ "${e%%:*}" = "$1" ] && { echo "${e##*:}"; return; }; done; }

# CAP_SKIP_CLEAN=1 keeps the existing frames (e.g. an English-only recapture over the other languages' sets).
for POSTURE in cover inner; do
    [ "${CAP_SKIP_CLEAN:-0}" = 1 ] || rm -rf "$OUT_DIR/iphone-duo-$POSTURE"
    mkdir -p "$OUT_DIR/iphone-duo-$POSTURE"
done

capture_locale() {  # capture_locale <locale or "" for the English base>
    local locale="$1" entry file route settle nn posture udid dir
    local args=""; [ -n "$locale" ] && args="$(cap_locale_args "$locale")"
    echo "  — ${locale:-en-US}"
    for entry in "${SCENES[@]}"; do
        IFS='|' read -r file route settle <<<"$entry"
        nn="${file%%-*}"; posture="$(plan_posture "$nn")"
        [ -n "$posture" ] || { echo "  ✗ $file is not in DUO_PLAN" >&2; return 1; }
        udid="$(cap_duo_udid "$posture")"
        dir="$OUT_DIR/iphone-duo-$posture"; [ -n "$locale" ] && dir="$dir/$locale"; mkdir -p "$dir"
        cap_terminate_foreign "$udid" "$BUNDLE_ID"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        # shellcheck disable=SC2086
        xcrun simctl launch "$udid" "$BUNDLE_ID" -pinlineScreenshotRoute "$route" $args >/dev/null
        cap_duo_shot "$posture" "$dir/$file.png" "$settle"
    done
}

capture_locale ""
for LOCALE in $(cap_locales); do capture_locale "$LOCALE"; done
for POSTURE in cover inner; do xcrun simctl terminate "$(cap_duo_udid "$POSTURE")" "$BUNDLE_ID" >/dev/null 2>&1 || true; done
echo "✓ Duo captures: $OUT_DIR/iphone-duo-{cover,inner}"

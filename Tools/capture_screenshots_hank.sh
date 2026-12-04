#!/usr/bin/env bash
#
# The iPhone, iPad and iMessage legs of capture_screenshots.sh, driven by Hank (see _shared/screenshots/hank-capture.sh): the four
# app scenes and the four iMessage drawer states, all nine listing locales, in Tools/pinline.shots.json. The iMessage scenes run the
# UI-test scheme while the frame is taken. The watch leg is capture_watch_hank.sh.
# Same environment: CAP_LOCALES="de-DE ja", CAP_ONLY=app|imessage, CAP_SKIP_BUILD=1, PINLINE_SHOT_WORK.
# (CAP_SCENES retakes stay in the shell script.)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_ROOT="$ROOT"
cd "$ROOT"
SHARED=""; d="$ROOT"
while [ "$d" != "/" ]; do [ -d "$d/_shared/screenshots" ] && { SHARED="$d/_shared"; break; }; d="$(dirname "$d")"; done
[ -n "$SHARED" ] || { echo "could not locate _shared" >&2; exit 1; }
# shellcheck disable=SC1091
source "$SHARED/screenshots/hank-capture.sh"

BUNDLE_ID="com.blainemiller.pinline"
PROJECT="Pinline.xcodeproj"
SCHEME="Pinline"
WORK="${PINLINE_SHOT_WORK:-${TMPDIR:-/tmp}/pinline-shots}"   # outside iCloud
DD="$WORK/dd"
export PINLINE_DD="$DD"
APP="$DD/Build/Products/Debug-iphonesimulator/Pinline.app"
DEVICES=(
    "Pinline Shots iPhone 18 Pro Max|com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max:iphone-6.9"
    "Pinline Shots iPad Pro 13 (M5)|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB:ipad-13"
)
SCENES_FILE="Tools/pinline.shots.json"
ERASE_FIRST=1; export ERASE_FIRST
OUT_DIR="$ROOT/screenshots"
HANK_SHOTS_ARGS="--allow-commands"
CAP_SKIP_BASE=1; export CAP_SKIP_BASE
case "${1:-all}" in all) ;; esac
case "${ONLY_DEVICES:-${1:-}}" in *iphone*ipad*|*ipad*iphone*|all|"") ;; *iphone*) export CAP_DEVICES="iphone-6.9" ;; *ipad*) export CAP_DEVICES="ipad-13" ;; esac

# Every locale (English included) goes to <key>/<locale>/; the English set is mirrored into <key>/ afterwards (the .monkr base).
LOC="${CAP_LOCALES:-en-US de-DE es-ES fr-FR it ja ko pt-BR zh-Hans}"
if [ "${CAP_ONLY:-}" = imessage ]; then export HANK_APP_LOCALES=""; else export HANK_APP_LOCALES="$LOC"; fi
if [ "${CAP_ONLY:-}" = app ]; then export HANK_LOCALES=""; else export HANK_LOCALES="$LOC"; fi

# One build (app + embedded watch app + iMessage extension + UI-test runner) serves both simulators.
HANK_BUILT=0
hank_build_install() {  # udid key
    if [ "$HANK_BUILT" = 0 ] && [ "${CAP_SKIP_BUILD:-0}" != 1 ]; then
        mkdir -p "$WORK" "$DD"
        xcodegen generate >/dev/null
        xcodebuild build-for-testing -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO >"$WORK/build.log" 2>&1 \
            || { echo "build failed — see $WORK/build.log" >&2; return 1; }
        HANK_BUILT=1
    fi
    [ -d "$APP" ] || { echo "no built app at $APP" >&2; return 1; }
    xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
    xcrun simctl uninstall "$1" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl install "$1" "$APP"
}
# Simulators play app audio out loud: mute for the capture window and restore the exact previous state, also on abnormal exit.
SAVED_MUTED="$(osascript -e 'output muted of (get volume settings)' 2>/dev/null || true)"
osascript -e 'set volume output muted true' >/dev/null 2>&1 || true
unmute() { case "$SAVED_MUTED" in true|false) osascript -e "set volume output muted $SAVED_MUTED" >/dev/null 2>&1 || true ;; esac; }
trap unmute EXIT
rc=0
hank_capture || rc=$?
# the English set is also the base set the .monkr designs embed (the shell script mirrors en-US both ways)
MIRROR="${HANK_SHOTS_OUT:-$OUT_DIR}"
for key in iphone-6.9 ipad-13 imessage-iphone imessage-ipad; do
    if ls "$MIRROR/$key"/*.png >/dev/null 2>&1; then mkdir -p "$MIRROR/$key/en-US" && cp "$MIRROR/$key"/*.png "$MIRROR/$key/en-US/"; fi
done
exit $rc

#!/usr/bin/env bash
#
# Captures App Store iMessage screenshots for Pinline by driving the Messages
# app with the PinlineScreenshotUITests XCUITest. Each scene is selected by the
# extension's `pinlineIMessageScreenshotMode` default; the test opens the demo
# conversation and the Pinline app, then screenshots. Screenshots are exported
# from the .xcresult into screenshots/<device-key>/.
#
# Usage: ./Tools/capture_imessage.sh

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

# Locate Apps/_shared by ascending.
SHARED=""; d="$PROJECT_ROOT"
while [ "$d" != "/" ]; do [ -d "$d/_shared/screenshots" ] && { SHARED="$d/_shared"; break; }; d="$(dirname "$d")"; done
[ -n "$SHARED" ] || { echo "could not locate _shared" >&2; exit 1; }
# shellcheck disable=SC1091
source "$SHARED/screenshots/capture-lib.sh"

EXT_BUNDLE="com.blainemiller.pinline.messages"
SCHEME="Pinline"
PROJECT="Pinline.xcodeproj"
TEST_ID="PinlineScreenshotUITests/ScreenshotUITests/testCaptureIMessageScene"

DEVICES=(
    "iPhone 17 Pro Max:imessage-iphone"
    "iPad Pro 13-inch (M4):imessage-ipad"
)

# "<output-name>:<screenshot mode>"
SCENES=(
    "01-take-turn:landing-take-turn"
    "02-gameplay:expanded-gameplay"
    "03-waiting:in-progress-bubble"
    "04-victory:game-over-bubble"
)

OUT_DIR="$PROJECT_ROOT/screenshots"

xcodegen generate >/dev/null 2>&1 || true

DERIVED_SHARED="$PROJECT_ROOT/.build-screenshots-imsg"

# The test navigates Messages, opens the Pinline app, and HOLDS ~30s. We sample
# the hold window with `simctl io screenshot` (works headless, unlike the
# XCUIScreen attachment which returns black) and keep the richest frame.
run_and_grab() {  # udid out
    local udid="$1" out="$2"
    xcodebuild test-without-building -project "$PROJECT" -scheme "$SCHEME" \
        -destination "platform=iOS Simulator,id=$udid" \
        -only-testing:"$TEST_ID" -derivedDataPath "$DERIVED_SHARED" \
        CODE_SIGNING_ALLOWED=NO >/dev/null 2>&1 &
    local testpid=$! got=1
    cap_grab_best "$udid" "$out" 14 30 2 && got=0
    kill "$testpid" >/dev/null 2>&1 || true
    wait "$testpid" 2>/dev/null || true
    return $got
}

for entry in "${DEVICES[@]}"; do
    DEVICE_NAME="${entry%%:*}"; KEY="${entry##*:}"; DEVICE_OUT="$OUT_DIR/$KEY"
    rm -rf "$DEVICE_OUT"
    echo ""; echo "==> $DEVICE_NAME (real Messages app)"
    UDID="${IMSG_UDID:-$(cap_resolve_udid "$DEVICE_NAME")}"; echo "  UDID: $UDID"
    cap_boot "$UDID"
    cap_clean_statusbar "$UDID" || true
    echo "  building test bundle…"
    xcodebuild build-for-testing -project "$PROJECT" -scheme "$SCHEME" \
        -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED_SHARED" \
        CODE_SIGNING_ALLOWED=NO >/dev/null 2>&1 || { echo "  !! test build failed"; continue; }
    for sc in "${SCENES[@]}"; do
        name="${sc%%:*}"; mode="${sc##*:}"
        echo "  → $name ($mode)"
        xcrun simctl spawn "$UDID" defaults write "$EXT_BUNDLE" pinlineIMessageScreenshotMode -string "$mode" >/dev/null 2>&1
        xcrun simctl openurl "$UDID" "sms:+18885551212" >/dev/null 2>&1 || true
        run_and_grab "$UDID" "$DEVICE_OUT/$name.png" && echo "    saved" || echo "    !! capture weak"
    done
    xcrun simctl spawn "$UDID" defaults delete "$EXT_BUNDLE" pinlineIMessageScreenshotMode >/dev/null 2>&1 || true
    cap_clear_statusbar "$UDID" || true
done

echo ""; echo "==> Done. iMessage screenshots in: $OUT_DIR"
ls "$OUT_DIR"/imessage-*/ 2>/dev/null || true

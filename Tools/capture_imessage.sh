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

run_test() {  # udid derived out
    local udid="$1" derived="$2" result="$3"
    rm -rf "$result"
    xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -sdk iphonesimulator \
        -destination "platform=iOS Simulator,id=$udid" \
        -only-testing:"$TEST_ID" -derivedDataPath "$derived" \
        -resultBundlePath "$result" CODE_SIGNING_ALLOWED=NO >/dev/null 2>&1
}

export_shot() {  # result outpng
    local result="$1" out="$2" att; att="${result%.xcresult}-att"
    rm -rf "$att"
    xcrun xcresulttool export attachments --path "$result" --output-path "$att" >/dev/null 2>&1
    local big; big=$(ls -S "$att"/* 2>/dev/null | grep -vE "manifest|\.txt|\.mp4" | head -1)
    [ -n "$big" ] || return 1
    mkdir -p "$(dirname "$out")"; cp "$big" "$out"
}

for entry in "${DEVICES[@]}"; do
    DEVICE_NAME="${entry%%:*}"; KEY="${entry##*:}"; DEVICE_OUT="$OUT_DIR/$KEY"
    DERIVED="$PROJECT_ROOT/.build-screenshots-$KEY"
    rm -rf "$DEVICE_OUT"
    echo ""; echo "==> $DEVICE_NAME"
    UDID="$(cap_resolve_udid "$DEVICE_NAME")"; echo "  UDID: $UDID"
    cap_boot "$UDID"
    cap_clean_statusbar "$UDID"
    xcrun simctl openurl "$UDID" "sms:+18885551212" >/dev/null 2>&1 || true
    sleep 2

    for sc in "${SCENES[@]}"; do
        name="${sc%%:*}"; mode="${sc##*:}"
        echo "  → $name ($mode)"
        xcrun simctl spawn "$UDID" defaults write "$EXT_BUNDLE" pinlineIMessageScreenshotMode -string "$mode" >/dev/null 2>&1
        RESULT="$DERIVED/imsg-$name.xcresult"
        # one retry on flake
        if ! run_test "$UDID" "$DERIVED" "$RESULT"; then
            echo "    (retry)"; run_test "$UDID" "$DERIVED" "$RESULT" || true
        fi
        export_shot "$RESULT" "$DEVICE_OUT/$name.png" && echo "    saved" || echo "    !! no screenshot"
    done
    cap_clear_statusbar "$UDID"
done

echo ""; echo "==> Done. iMessage screenshots in: $OUT_DIR"
ls "$OUT_DIR"/imessage-*/ 2>/dev/null || true

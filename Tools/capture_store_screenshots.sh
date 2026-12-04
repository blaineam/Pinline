#!/usr/bin/env bash
#
# Localized App Store captures for Pinline: the main app (4 scenes) AND the
# iMessage extension (4 drawer states), per listing locale, on DEDICATED
# simulators that hold nothing but Pinline.
#
# Why this rig exists (1.3.2): the 1.3.1 listing shipped
#   - a "◀ Tri-Add" / "◀ Sami" back link in the menu status bar (captured on
#     a SHARED simulator right after another app launched Pinline),
#   - iMessage sets that were English in every locale, three of four iPhone
#     frames and all four iPad frames blank,
#   - French/German/… main-app frames full of English (plain-String UI).
# So, per device:
#   1. a simulator used only by this rig ("Pinline Shots …"), ERASED first;
#   2. per locale, the SYSTEM language is set and the simulator REBOOTED, so
#      Messages, the status bar and the app all render in that language
#      (launch arguments alone leave Messages and the status bar English);
#   3. light appearance forced, status bar pinned to 9:41;
#   4. a frame is kept only after two consecutive captures agree (identical,
#      or within a hair for the animated 3D scenes) and it is not blank.
# The run ABORTS on a blank/splash frame rather than writing it.
#
# Output: screenshots/<key>/<locale>/<scene>.png for
#   key = iphone-6.9 | ipad-13 | imessage-iphone | imessage-ipad
# plus the en-US set copied to screenshots/<key>/ (the .monkr's base).
#
# Usage: Tools/capture_store_screenshots.sh [iphone|ipad|all]
# Env:   CAP_LOCALES="en-US fr-FR"  (default: all 9 listing locales)
#        CAP_SKIP_BUILD=1           (reuse the last build in $DD)
#        CAP_ONLY=app|imessage      (one leg only)
#        CAP_SCENES="02-gameplay"   (re-shoot just these files; the rest of
#                                    each locale's set is kept)
#
# Every simulator this script boots is shut down on exit.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUNDLE_ID="com.blainemiller.pinline"
EXT_BUNDLE="com.blainemiller.pinline.messages"
SCHEME="Pinline"
PROJECT="Pinline.xcodeproj"
TEST_ID="PinlineScreenshotUITests/ScreenshotUITests/testCaptureIMessageScene"
DD="${CAP_DERIVED_DATA:-${TMPDIR:-/tmp}/pinline-store-shots-dd}"
OUT="${SHOTS_OUT:-$ROOT/screenshots}"
WORK="${TMPDIR:-/tmp}/pinline-store-shots-$$"
mkdir -p "$WORK"

ALL_LOCALES="en-US de-DE es-ES fr-FR it ja ko pt-BR zh-Hans"
LOCALES="${CAP_LOCALES:-$ALL_LOCALES}"
WHICH="${1:-all}"

# name|device type
IPHONE_SIM="Pinline Shots iPhone 18 Pro Max|com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max"
IPAD_SIM="Pinline Shots iPad Pro 13 (M5)|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB"

# "<file>|<route>|<settle seconds>"
APP_SCENES=(
    "01-menu|menu|5"
    "02-gameplay-olympic|game-olympic|12"
    "03-gameplay-animals|game-animals|12"
    "04-results|results|5"
)
# "<file>|<extension screenshot mode>"
IMSG_SCENES=(
    "01-take-turn|landing-take-turn"
    "02-gameplay|expanded-gameplay"
    "03-waiting|in-progress-bubble"
    "04-victory|game-over-bubble"
)

BOOTED=()
cleanup() {
    local rc=$?
    for u in "${BOOTED[@]:-}"; do
        [ -n "$u" ] && xcrun simctl shutdown "$u" >/dev/null 2>&1 || true
    done
    rm -rf "$WORK"
    exit "$rc"
}
trap cleanup EXIT

log()  { printf '\033[36m▶\033[0m %s\n' "$*"; }
ok()   { printf '\033[32m✓\033[0m %s\n' "$*"; }
die()  { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

lang_of()   { case "$1" in en-US) echo en;; zh-Hans) echo zh-Hans;; pt-BR) echo pt-BR;; *) echo "${1%%-*}";; esac; }
locale_of() { case "$1" in zh-Hans) echo zh_CN;; pt-BR) echo pt_BR;; it) echo it_IT;; ja) echo ja_JP;; ko) echo ko_KR;; *) echo "${1//-/_}";; esac; }

# dedicated_sim "<name>|<devicetype>" -> udid (creates it on first use)
dedicated_sim() {
    local name="${1%%|*}" dtype="${1#*|}" udid
    udid="$(xcrun simctl list devices -j | python3 -c '
import json,sys
name=sys.argv[1]
for rt,devs in json.load(sys.stdin)["devices"].items():
    if "iOS-27" not in rt: continue
    for d in devs:
        if d["name"]==name and d.get("isAvailable"): print(d["udid"]); raise SystemExit
' "$name")"
    if [ -z "$udid" ]; then
        udid="$(xcrun simctl create "$name" "$dtype" com.apple.CoreSimulator.SimRuntime.iOS-27-0)"
    fi
    echo "$udid"
}

boot_wait() {
    local udid="$1"
    xcrun simctl boot "$udid" >/dev/null 2>&1 || true
    BOOTED+=("$udid")
    # A fresh iOS 27 simulator can sit in data migration for a very long
    # time under load; a shutdown + boot finishes it in seconds.
    # bootstatus has no timeout flag — bound it ourselves (10 min).
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 &
    local bpid=$! waited=0
    while kill -0 "$bpid" 2>/dev/null && [ "$waited" -lt 600 ]; do sleep 5; waited=$((waited + 5)); done
    if kill -0 "$bpid" 2>/dev/null; then
        kill "$bpid" 2>/dev/null || true; wait "$bpid" 2>/dev/null || true
        log "bootstatus timed out — power-cycling $udid"
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        xcrun simctl boot "$udid"
        xcrun simctl bootstatus "$udid" -b >/dev/null
    else
        wait "$bpid" || die "bootstatus failed for $udid"
    fi
}

apply_capture_look() {  # udid — light mode + pinned status bar (lost on reboot)
    local udid="$1" tz
    xcrun simctl ui "$udid" appearance light
    # An ISO time also pins the DATE the iPad status bar shows, and it
    # renders in the locale's own format ("09:41", "Tue 1 Sep"). simctl
    # accepts only the fractional-seconds, colon-offset form.
    tz="$(date +%z | sed -E 's/(..)$/:\1/')"
    xcrun simctl status_bar "$udid" override --time "2026-09-01T09:41:00.000$tz" \
        --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active \
        --cellularBars 4 --batteryState discharging --batteryLevel 100 >/dev/null
}

# Under heavy load a simulator occasionally tears down mid-run ("Domain is
# tearing down"). Bring it back with the same look before retrying.
ensure_booted() {
    local udid="$1"
    xcrun simctl list devices | grep -q "$udid) (Booted)" && return 0
    log "simulator $udid is down — rebooting"
    boot_wait "$udid"
    apply_capture_look "$udid"
    sleep 5
}

wanted() {  # file — is this scene selected by CAP_SCENES?
    [ -z "${CAP_SCENES:-}" ] && return 0
    case " $CAP_SCENES " in *" $1 "*) return 0 ;; esac
    return 1
}

set_system_locale() {
    local udid="$1" loc="$2" lang lc
    lang="$(lang_of "$loc")"; lc="$(locale_of "$loc")"
    xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array "$lang"
    xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$lc"
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    boot_wait "$udid"
    local got; got="$(xcrun simctl spawn "$udid" defaults read -g AppleLanguages | tr -d ' \n()"')"
    [ "$got" = "$lang" ] || die "system language on $udid is '$got', wanted '$lang'"
    apply_capture_look "$udid"
    sleep 5
}

shot() {  # udid out — simctl writes via the CoreSimulator daemon, which has
          # no TCC grant for ~/Documents: capture to $WORK, then mv.
    xcrun simctl io "$1" screenshot "$2" >/dev/null 2>&1
}

is_blank() {  # png -> 0 when the frame is (nearly) one flat colour
    local sd
    sd="$(magick "$1" -colorspace Gray -format '%[fx:standard_deviation]' info:)"
    python3 -c "import sys; sys.exit(0 if float('$sd') < 0.03 else 1)"
}

# has_sight_ring png — the lime peep-sight housing is on screen. The in-bubble
# game's sight can vanish after several seconds of hold, which left the
# 1.3.2 iMessage gameplay frames showing a bare target; gate on it.
has_sight_ring() {
    local frac
    frac="$(magick "$1" -alpha off -fuzz 6% -fill black +opaque 'srgb(198,241,57)' \
        -fill white -opaque 'srgb(198,241,57)' -colorspace gray -format '%[fx:mean]' info:)"
    python3 -c "import sys; sys.exit(0 if float('$frac') > 0.005 else 1)"
}

# island_showing png — iPhone frame with the Dynamic Island drawn as a
# black pill (a transient system activity; two 1.3.2 frames caught one).
island_showing() {
    local w frac
    w="$(magick identify -format '%w' "$1")"
    [ "$w" = "1320" ] || return 1
    frac="$(magick "$1" -alpha off -crop 300x90+510+25 +repage -fuzz 4% -fill red -opaque black \
        -fuzz 0 -fill black +opaque red -fill white -opaque red -colorspace gray -format '%[fx:mean]' info:)"
    python3 -c "import sys; sys.exit(0 if float('$frac') > 0.3 else 1)"
}

# capture_stable udid out [tolerance-fraction] [require-ring]
# Returns 1 (instead of aborting) when require-ring is set and the sight
# never showed, so the caller can re-run the scene.
# Keeps a frame only when two consecutive captures agree: byte-identical,
# or (animated 3D scenes: swaying grass, drifting clouds, swaying trees — up to ~15% of an iPad frame; the HUD never moves, so eyeball the contact sheet) differing in at
# most <tolerance> of their pixels. Aborts on blank frames.
capture_stable() {
    local udid="$1" out="$2" tol="${3:-0}" ring="${4:-}" prev="" cur i diff total
    for i in 1 2 3 4 5 6 7 8; do
        cur="$WORK/cap-$i.png"
        shot "$udid" "$cur" || die "simctl screenshot failed ($out)"
        if island_showing "$cur"; then
            log "  Dynamic Island on screen"; prev=""; sleep 2; continue
        fi
        if [ -n "$ring" ] && ! has_sight_ring "$cur"; then
            log "  no sight ring on screen"; prev=""; sleep 1; continue
        fi
        if [ -n "$prev" ]; then
            if cmp -s "$prev" "$cur"; then
                is_blank "$cur" && die "blank/splash frame for $out"
                mkdir -p "$(dirname "$out")"; mv -f "$cur" "$out"; ok "$(basename "$(dirname "$out")")/$(basename "$out") (identical pair)"
                return 0
            fi
            if [ "$tol" != "0" ]; then
                diff="$(magick compare -metric AE -fuzz 3% "$prev" "$cur" null: 2>&1 | awk '{print int($1)}')" || true
                total="$(magick identify -format '%[fx:w*h]' "$cur")"
                if python3 -c "import sys; sys.exit(0 if int('${diff:-999999999}') <= float('$tol')*float('$total') else 1)"; then
                    is_blank "$cur" && die "blank/splash frame for $out"
                    mkdir -p "$(dirname "$out")"; mv -f "$cur" "$out"; ok "$(basename "$(dirname "$out")")/$(basename "$out") (stable pair, ${diff}px differ)"
                    return 0
                fi
            fi
        fi
        [ -n "${diff:-}" ] && log "  not settled yet: ${diff}px differ"
        prev="$cur"
        sleep 2
    done
    [ -n "$ring" ] && return 1
    die "frame never settled for $out"
}

build() {
    [ "${CAP_SKIP_BUILD:-0}" = "1" ] && [ -d "$DD/Build/Products/Debug-iphonesimulator/Pinline.app" ] && return 0
    log "xcodegen + build-for-testing → $DD"
    xcodegen generate >/dev/null
    local blog="$WORK/build.log"
    if ! xcodebuild build-for-testing -project "$PROJECT" -scheme "$SCHEME" \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DD" \
        CODE_SIGNING_ALLOWED=NO >"$blog" 2>&1; then
        tail -40 "$blog"; die "build-for-testing failed"
    fi
    ok "built"
}

capture_app_scenes() {  # udid key loc
    local udid="$1" key="$2" loc="$3" lang lc entry file route settle
    lang="$(lang_of "$loc")"; lc="$(locale_of "$loc")"
    for entry in "${APP_SCENES[@]}"; do
        IFS='|' read -r file route settle <<<"$entry"
        wanted "$file" || continue
        ensure_booted "$udid"
        xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
        xcrun simctl launch "$udid" "$BUNDLE_ID" -pinlineScreenshotRoute "$route" \
            -AppleLanguages "($lang)" -AppleLocale "$lc" >/dev/null
        sleep "$settle"
        case "$route" in game-*) capture_stable "$udid" "$OUT/$key/$loc/$file.png" 0.15 ;;
                         *)      capture_stable "$udid" "$OUT/$key/$loc/$file.png" ;; esac
    done
    xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
}

capture_imessage_scenes() {  # udid key loc
    local udid="$1" key="$2" loc="$3" entry file mode tlog pid attempt opened
    for entry in "${IMSG_SCENES[@]}"; do
        IFS='|' read -r file mode <<<"$entry"
        wanted "$file" || continue
        for attempt in 1 2 3 4 5 6; do
            ensure_booted "$udid"
            xcrun simctl spawn "$udid" defaults write "$EXT_BUNDLE" pinlineIMessageScreenshotMode -string "$mode" || continue
            tlog="$WORK/imsg-$file-$attempt.log"
            xcodebuild test-without-building -project "$PROJECT" -scheme "$SCHEME" \
                -destination "platform=iOS Simulator,id=$udid" -only-testing:"$TEST_ID" \
                -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO >"$tlog" 2>&1 &
            pid=$!
            opened=0
            for _ in $(seq 1 90); do
                grep -q "PINLINE-OPENED" "$tlog" 2>/dev/null && { opened=1; break; }
                kill -0 "$pid" 2>/dev/null || break
                sleep 2
            done
            if [ "$opened" = "1" ]; then
                local got=0
                if [ "$mode" = "expanded-gameplay" ]; then
                    sleep 2
                    capture_stable "$udid" "$OUT/$key/$loc/$file.png" 0.15 ring && got=1
                else
                    sleep 7
                    capture_stable "$udid" "$OUT/$key/$loc/$file.png" 0.15 && got=1
                fi
                kill "$pid" >/dev/null 2>&1 || true; wait "$pid" 2>/dev/null || true
                [ "$got" = "1" ] && break
                log "iMessage $file: sight never on screen (attempt $attempt)"
                [ "$attempt" = "6" ] && die "iMessage capture failed for $key/$loc/$file"
                continue
            fi
            kill "$pid" >/dev/null 2>&1 || true; wait "$pid" 2>/dev/null || true
            log "iMessage $file: Pinline never opened (attempt $attempt) — $(grep -m1 -E 'error|failed' "$tlog" || echo 'no marker')"
            [ "$attempt" = "6" ] && die "iMessage capture failed for $key/$loc/$file"
        done
    done
    xcrun simctl spawn "$udid" defaults delete "$EXT_BUNDLE" pinlineIMessageScreenshotMode >/dev/null 2>&1 || true
    xcrun simctl terminate "$udid" com.apple.MobileSMS >/dev/null 2>&1 || true
}

run_device() {  # sim-spec app-key imessage-key
    local spec="$1" akey="$2" ikey="$3" udid loc
    udid="$(dedicated_sim "$spec")"
    log "==== ${spec%%|*} ($udid) — erase, install Pinline only"
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    xcrun simctl erase "$udid"
    boot_wait "$udid"
    xcrun simctl install "$udid" "$DD/Build/Products/Debug-iphonesimulator/Pinline.app"
    for loc in $LOCALES; do
        log "── $akey / $ikey  [$loc]"
        set_system_locale "$udid" "$loc"
        if [ "${CAP_ONLY:-}" != "imessage" ]; then
            [ -z "${CAP_SCENES:-}" ] && rm -rf "${OUT:?}/$akey/$loc"; capture_app_scenes "$udid" "$akey" "$loc"
        fi
        if [ "${CAP_ONLY:-}" != "app" ]; then
            [ -z "${CAP_SCENES:-}" ] && rm -rf "${OUT:?}/$ikey/$loc"; capture_imessage_scenes "$udid" "$ikey" "$loc"
        fi
    done
    xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
    ok "shut down ${spec%%|*}"
}

build
case "$WHICH" in
    iphone) run_device "$IPHONE_SIM" iphone-6.9 imessage-iphone ;;
    ipad)   run_device "$IPAD_SIM" ipad-13 imessage-ipad ;;
    all)    run_device "$IPHONE_SIM" iphone-6.9 imessage-iphone
            run_device "$IPAD_SIM" ipad-13 imessage-ipad ;;
    *) die "usage: $0 [iphone|ipad|all]" ;;
esac

# The en-US set doubles as each key's base set (the .monkr's embedded shots).
for key in iphone-6.9 ipad-13 imessage-iphone imessage-ipad; do
    [ -d "$OUT/$key/en-US" ] || continue
    find "$OUT/$key" -maxdepth 1 -name '*.png' -delete
    cp "$OUT/$key/en-US/"*.png "$OUT/$key/"
done
ok "done — raw sets in $OUT/<key>/<locale>/"

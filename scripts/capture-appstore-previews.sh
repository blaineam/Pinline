#!/usr/bin/env zsh
# capture-appstore-previews.sh
#
# Boots the iOS Simulator at every App Store-required screen size, installs
# the current build, and grabs portrait PNGs into docs/appstore-screenshots/.
#
# Sizes captured (per Apple's current 2026 requirements):
#   * iPhone 6.9"  (iPhone 17 Pro Max) → 1320 × 2868
#   * iPad 13"     (iPad Pro 13" M4)  → 2064 × 2752
#
# Workflow:
#   1. xcodebuild → builds the app for the Simulator destination
#   2. xcrun simctl → boots the device, installs the .app, launches it
#   3. Pauses on each device so you can navigate to the screen you want
#   4. On Enter, snaps with `xcrun simctl io <udid> screenshot`
#   5. Cleans up between devices
#
# Usage:
#   ./scripts/capture-appstore-previews.sh
#
# Tip: pre-populate a known match state (a particular shot, full draw, etc.)
# before pressing Enter — this script doesn't drive the UI, only grabs the
# current frame.

set -euo pipefail

ROOT="${0:A:h:h}"
OUTDIR="$ROOT/docs/appstore-screenshots"
SCHEME="Pinline"
CONFIG="Debug"

mkdir -p "$OUTDIR"

# Each entry: "<label> <device-name>"
# The label becomes the screenshot filename prefix; the device name is fed
# into `simctl create` / `xcodebuild -destination`.
typeset -a DEVICES=(
  "iphone-6_9 iPhone 17 Pro Max"
  "ipad-13   iPad Pro (13-inch) (M4)"
)

# Shots to grab on each device. The script pauses for you to navigate the
# app to each frame, then hit Enter to capture.
typeset -a SHOTS=(
  "01-hero          Hero — full-draw on the bullseye"
  "02-sway          Sway — wandering pin under hold"
  "03-animals       3D Animals — broadside whitetail"
  "04-imessage      iMessage bubble with Take-my-turn CTA"
  "05-gamecenter    Game Center waiting-for-opponent overlay"
  "06-range         Atmospheric range — coastal bluff or alpine"
)

log()  { print -P "%F{cyan}▶%f $*" }
ok()   { print -P "%F{green}✓%f $*" }
warn() { print -P "%F{yellow}⚠%f $*" }

# Pick the .app bundle for the current Simulator build. Wraps a quick build.
build_for_simulator() {
  local device="$1"
  log "Building $SCHEME for Simulator ($device)…"
  xcodebuild \
    -project "$ROOT/Pinline.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -destination "platform=iOS Simulator,name=$device" \
    -derivedDataPath "$ROOT/build/sim-$device" \
    build >/dev/null
  print "$ROOT/build/sim-$device/Build/Products/$CONFIG-iphonesimulator/Pinline.app"
}

capture_one_device() {
  local label="$1" device="$2"
  log "==== $label ($device) ===="

  local app_path
  app_path="$(build_for_simulator "$device")"
  [[ -d "$app_path" ]] || { warn "missing app bundle at $app_path"; return 1; }

  # Locate (or create) the device.
  local udid
  udid="$(xcrun simctl list devices | grep -E "^\s*$device \(" | head -1 \
          | sed -E 's/.*\(([0-9A-F-]+)\).*/\1/')"
  if [[ -z "$udid" ]]; then
    warn "device '$device' not found — installing it via Xcode first."
    return 1
  fi

  log "Booting $device ($udid)…"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  open -a Simulator

  log "Installing app…"
  xcrun simctl install "$udid" "$app_path"

  log "Launching app…"
  xcrun simctl launch "$udid" com.blainemiller.pinline >/dev/null

  for shot in "${SHOTS[@]}"; do
    local slug=${shot%% *}
    local desc=${shot#* }
    print -P "\n%F{magenta}▶%f $slug — $desc"
    print -n "Press Enter when ready (or 's' Enter to skip): "
    read response
    if [[ "$response" == "s" ]]; then
      warn "skipped $slug"
      continue
    fi
    local outpath="$OUTDIR/${label}-${slug}.png"
    xcrun simctl io "$udid" screenshot "$outpath"
    ok "saved $outpath"
  done

  log "Shutting down $device…"
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
}

main() {
  log "Pinline App Store screenshot capture"
  log "Output → $OUTDIR"
  echo

  for entry in "${DEVICES[@]}"; do
    local label=${entry%% *}
    local device=${entry#* }
    capture_one_device "$label" "$device" || warn "device $device failed"
    echo
  done

  ok "All requested screenshots captured."
  ok "Review under $OUTDIR before uploading to App Store Connect."
}

main "$@"

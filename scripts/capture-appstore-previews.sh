#!/usr/bin/env zsh
# capture-appstore-previews.sh
#
# Automated App Store screenshot capture for Pinline.
#
# Boots the iPad Pro 13" and iPhone 17 Pro Max simulators, installs the
# current Pinline build, launches the app with a `pinlineScreenshotRoute`
# UserDefaults override that GameSession.bootstrap reads to route directly
# to the screen we want — no user interaction required.
#
# Apple's current screenshot requirements:
#   * iPhone 6.9" Display (1320 × 2868) — primary, satisfies 6.5"/6.7"/6.9"
#   * iPad 13" Display  (2064 × 2752) — required for iPad
#
# Output: docs/appstore-screenshots/<device-label>-<scene>.png
#
# Usage:
#   ./scripts/capture-appstore-previews.sh
#
# Requirements:
#   * Pinline.app already built for the iOS Simulator
#     (auto-built if missing)

set -euo pipefail

ROOT="${0:A:h:h}"
OUTDIR="$ROOT/docs/appstore-screenshots"
SCHEME="Pinline"
CONFIG="Debug"
BUNDLE_ID="com.blainemiller.pinline"

mkdir -p "$OUTDIR"

log()  { print -P "%F{cyan}▶%f $*" }
ok()   { print -P "%F{green}✓%f $*" }
warn() { print -P "%F{yellow}⚠%f $*" }

# (label|device-name) — pipe separator avoids any ambiguity with the
# space-containing device names. iPhone 17 Pro Max satisfies Apple's
# 6.9" requirement, which is the primary set; uploading that one
# auto-covers 6.7" and 6.5".
typeset -a DEVICES=(
  "iphone-17-pro-max|iPhone 17 Pro Max"
  "ipad-13|iPad Pro 13-inch (M5)"
)

# (slug|screenshot-route)
typeset -a SCENES=(
  "01-menu|menu"
  "02-gameplay-olympic|game-olympic"
  "03-gameplay-animals|game-animals"
  "04-results|results"
)

build_for_simulator() {
  local device="$1"
  # Sanitize device name into a directory name (spaces, parens → dashes).
  local devdir="${device//[ ()]/-}"
  local out_path="$ROOT/build/sim-${devdir}/Build/Products/$CONFIG-iphonesimulator/Pinline.app"
  if [[ -d "$out_path" ]]; then
    log "Using existing build at $out_path" >&2
    print -- "$out_path"
    return
  fi
  log "Building $SCHEME for Simulator ($device)…" >&2
  # Stream build output to a log so failures are debuggable.
  local log_path="$ROOT/build/sim-${devdir}/build.log"
  mkdir -p "$ROOT/build/sim-${devdir}"
  if ! xcodebuild \
    -project "$ROOT/Pinline.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$CONFIG" \
    -destination "platform=iOS Simulator,name=$device" \
    -derivedDataPath "$ROOT/build/sim-${devdir}" \
    CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
    build >"$log_path" 2>&1; then
    warn "Build failed — last 30 lines from $log_path:" >&2
    tail -30 "$log_path" >&2
    print -- ""
    return
  fi
  print -- "$out_path"
}

device_udid_for() {
  local device="$1"
  # `grep -F` does a literal substring match so device names with regex
  # metachars like parens (e.g. "iPad Pro 13-inch (M5)") work as-is.
  # The UDID is the last parenthesised group on the line.
  xcrun simctl list devices available \
    | grep -F " $device (" \
    | head -1 \
    | sed -E 's/.*\(([0-9A-F][0-9A-F-]+)\).*/\1/'
}

capture_one_device() {
  local label="$1" device="$2"
  log "==== $label ($device) ===="

  local udid
  udid="$(device_udid_for "$device")"
  if [[ -z "$udid" ]]; then
    warn "device '$device' not found — skipping"
    return 1
  fi

  local app_path
  app_path="$(build_for_simulator "$device")"
  if [[ ! -d "$app_path" ]]; then
    warn "build failed for $device — skipping"
    return 1
  fi

  log "Booting $device ($udid)…"
  xcrun simctl boot "$udid" 2>/dev/null || true
  # We don't open Simulator.app here — simctl can install + launch + capture
  # without it, which keeps the run faster and headless.
  xcrun simctl bootstatus "$udid" -b >/dev/null

  log "Installing app…"
  xcrun simctl install "$udid" "$app_path"

  for scene in "${SCENES[@]}"; do
    local slug=${scene%%|*}
    local route=${scene#*|}

    log "Capturing $slug (route=$route)…"
    # Terminate any prior instance + clear the route setting so the launch
    # arg below is what wins.
    xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true

    # Launch with `-pinlineScreenshotRoute <route>` — UserDefaults picks
    # this up automatically when the app reads `string(forKey:)`.
    xcrun simctl launch "$udid" "$BUNDLE_ID" \
      "-pinlineScreenshotRoute" "$route" \
      >/dev/null

    # Wait for the route to settle. Menu paints fast; gameplay routes
    # need to wait for ArcheryScene's decorate() pass on the next runloop
    # tick, plus enough time for the bow to fade in (~1s into the draw).
    case "$route" in
      menu|results|lobby) sleep 2 ;;
      *)                  sleep 6 ;;
    esac

    local outpath="$OUTDIR/${label}-${slug}.png"
    xcrun simctl io "$udid" screenshot "$outpath"
    ok "saved $outpath"
  done

  log "Shutting down $device…"
  xcrun simctl shutdown "$udid" 2>/dev/null || true
}

main() {
  log "Pinline App Store screenshot capture"
  log "Output → $OUTDIR"
  echo

  for entry in "${DEVICES[@]}"; do
    local label=${entry%%|*}
    local device=${entry#*|}
    capture_one_device "$label" "$device" || warn "device $device failed"
    echo
  done

  ok "Done. Screenshots in $OUTDIR"
  ls -la "$OUTDIR"
}

main "$@"

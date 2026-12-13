#!/bin/bash
set -euo pipefail

# Xcode Cloud post-clone for Pinline.
# project.yml is the source of truth — the .xcodeproj is generated, never
# committed (.gitignore excludes *.xcodeproj/). Install XcodeGen and produce it
# before Xcode Cloud looks for it, or the build fails with
# "Project Pinline.xcodeproj does not exist at the root of the repository".

echo "=== Pinline: Xcode Cloud post-clone ==="

cd "$CI_PRIMARY_REPOSITORY_PATH"

# Guard: this workflow should only run for app-code changes. The workflow's
# Files-and-Folders start condition is the real gate; this in-script check is
# the belt to that suspender so a docs-only build fails FAST and loud instead
# of burning compute-minutes.
if git rev-parse HEAD~1 >/dev/null 2>&1; then
    CHANGED=$(git diff --name-only HEAD~1 HEAD || true)
    if [ -n "$CHANGED" ] && ! echo "$CHANGED" | grep -qE '^(Pinline/|PinlineCore/|PinlineMessages/|Shared/|project\.yml|ci_scripts/)'; then
        echo "No app code changed in this commit:"
        echo "$CHANGED" | sed 's/^/  /'
        echo "Skipping — tighten the workflow's Files-and-Folders start condition if this keeps triggering."
        exit 1
    fi
fi

# project.yml / the Xcode project consume TetherKit as a local path package
# (../Tether/swift/TetherKit). A clean Xcode Cloud clone has no sibling checkout, so
# fetch it next to the repo, pinned for reproducible builds.
TETHER_REF="aed5599feb1ecf245f0068e6895514286bcea0d4"
__SIBLINGS="$(cd "$CI_PRIMARY_REPOSITORY_PATH/.." && pwd)"
rm -rf "$__SIBLINGS/Tether"
git clone --quiet https://github.com/blaineam/Tether.git "$__SIBLINGS/Tether"
git -C "$__SIBLINGS/Tether" checkout --quiet "$TETHER_REF"
test -f "$__SIBLINGS/Tether/swift/TetherKit/Package.swift" || { echo "TetherKit missing from Tether@$TETHER_REF"; exit 1; }

echo "Installing XcodeGen…"
brew install xcodegen

echo "Generating Xcode project…"
xcodegen generate

echo "=== post-clone complete ==="

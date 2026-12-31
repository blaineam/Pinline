#!/bin/bash
set -euo pipefail

# Xcode Cloud post-clone for Pinline.
# project.yml is the source of truth — the .xcodeproj is generated, never
# committed (.gitignore excludes *.xcodeproj/). Install XcodeGen and produce it
# before Xcode Cloud looks for it, or the build fails with
# "Project Pinline.xcodeproj does not exist at the root of the repository".

# Stop at once when this version is already on sale (shared guard, pinned). Goes on if it can't be fetched.
if guard=$(curl -fsSL --max-time 20 https://raw.githubusercontent.com/blaineam/ark/269cfb610acf7041a0ebe5f9124fed78f88bf99e/ci/xcc-version-guard.sh); then
  bash -c "$guard" xcc-version-guard "${CI_PRIMARY_REPOSITORY_PATH:-.}" || exit 1
fi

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

# The project consumes two local path packages that live in sibling public repos
# (../Tether/swift/TetherKit and ../_shared/MillerSuite). A clean Xcode Cloud clone has
# neither, so fetch them next to the checkout, pinned for reproducible builds.
TETHER_REF="aed5599feb1ecf245f0068e6895514286bcea0d4"
ARK_REF="17dcf0e9df52be466a12d7920c6997fd96a909c5"   # blaineam/ark feat/showcase-paywall: MillerSuite with the showcase paywall (public package; the app registry ships in-app)
__SIBLINGS="$(cd "$CI_PRIMARY_REPOSITORY_PATH/.." && pwd)"
fetch_sibling() { # <dir> <url> <ref>
    rm -rf "$__SIBLINGS/$1"
    git clone --quiet "$2" "$__SIBLINGS/$1"
    git -C "$__SIBLINGS/$1" checkout --quiet "$3"
}
fetch_sibling Tether https://github.com/blaineam/Tether.git "$TETHER_REF"
fetch_sibling _shared https://github.com/blaineam/ark.git "$ARK_REF"
test -f "$__SIBLINGS/_shared/MillerSuite/Package.swift" || { echo "MillerSuite missing from Ark@$ARK_REF"; exit 1; }
test -f "$__SIBLINGS/Tether/swift/TetherKit/Package.swift" || { echo "TetherKit missing from Tether@$TETHER_REF"; exit 1; }

# The private suite registry (the public package no longer lists the apps): supplied as the
# MILLER_SUITE_REGISTRY_B64 Xcode Cloud secret; falls back to the committed copy.
bash "$CI_PRIMARY_REPOSITORY_PATH/scripts/sync-suite-registry.sh" || true

echo "Installing XcodeGen…"
brew install xcodegen

echo "Generating Xcode project…"
xcodegen generate

echo "=== post-clone complete ==="

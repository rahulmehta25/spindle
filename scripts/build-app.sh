#!/usr/bin/env bash
# Builds Spindle.app into ./build. Usage: scripts/build-app.sh [--universal]
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH_FLAGS=()
if [[ "${1:-}" == "--universal" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c release "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}" --show-bin-path)"

APP="build/Spindle.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# install unlinks the old binary first, so a running Spindle keeps its own
# (still validly signed) pages instead of being killed mid-frame.
install -m 755 "$BIN_DIR/Spindle" "$APP/Contents/MacOS/Spindle"
cp -f Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
  cp -f Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Ad-hoc signature with the hardened runtime and the Apple Events entitlement.
# Swap "-" for a Developer ID identity to distribute outside your own Mac.
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime \
  --entitlements Resources/Spindle.entitlements "$APP"

echo "Built $APP"

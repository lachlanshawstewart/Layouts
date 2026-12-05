#!/bin/zsh
# Builds Layouts, puts it in ~/Applications and starts it.
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/Layouts.app"
BUILD="build/Layouts.app"

rm -rf build
mkdir -p "$BUILD/Contents/MacOS"
swiftc -O -swift-version 5 -o "$BUILD/Contents/MacOS/Layouts" Sources/*.swift
cp Info.plist "$BUILD/Contents/Info.plist"

# Sign with the Apple Development certificate when there is one, so macOS keeps
# the Accessibility and open-at-login choices across rebuilds. Otherwise sign locally.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$BUILD"

if [[ "${1:-}" == "--no-install" ]]; then
  echo "Built: $BUILD"
  exit 0
fi

pkill -x Layouts 2>/dev/null || true
while pgrep -x Layouts >/dev/null; do sleep 0.2; done
mkdir -p "$HOME/Applications"
rm -rf "$APP"
cp -R "$BUILD" "$APP"
open "$APP"
echo "Installed and started: $APP"

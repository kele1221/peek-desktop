#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

APP="PeekDesktop.app"

mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

swiftc -O \
  Preferences.swift HotKeyManager.swift SettingsWindow.swift \
  LoginItem.swift FinderWindows.swift main.swift \
  -o "$APP/Contents/MacOS/PeekDesktop"

codesign --force --deep -s - "$APP"
echo "built $APP"

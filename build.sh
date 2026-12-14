#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="RazerMacOS.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -swift-version 5 -O -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework IOKit \
  -framework ServiceManagement \
  -o "$APP/Contents/MacOS/RazerMacOS" \
  Sources/RazerProtocol.swift \
  Sources/RazerHID.swift \
  Sources/ViperApp.swift
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"

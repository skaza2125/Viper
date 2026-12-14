#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="Viper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -swift-version 5 -O -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework IOKit \
  -framework ServiceManagement \
  -o "$APP/Contents/MacOS/Viper" \
  Sources/RazerProtocol.swift \
  Sources/RazerHID.swift \
  Sources/ViperApp.swift
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"

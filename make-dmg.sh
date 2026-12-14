#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP=RazerMacOS.app
DMG=RazerMacOS-1.0.dmg
STAGE=.dmg-staging

if [[ ! -d $APP ]]; then
  echo "Run ./build.sh first" >&2
  exit 1
fi

rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/RazerMacOS.app"
ln -s /Applications "$STAGE/Applications"
cp DISTRIBUTION.md "$STAGE/README.txt"

codesign --verify --deep --strict "$STAGE/RazerMacOS.app"

rm -f /tmp/viper-rw.dmg "$DMG"
hdiutil create -volname "RazerMacOS" -srcfolder "$STAGE" -ov -format UDRW /tmp/viper-rw.dmg

ATTACH=$(hdiutil attach -readwrite -noverify -noautoopen /tmp/viper-rw.dmg)
MOUNT=$(printf '%s\n' "$ATTACH" | sed -n 's/.*\(\/Volumes\/RazerMacOS\).*/\1/p' | head -1)

sleep 1
osascript <<'EOF'
tell application "Finder"
  tell disk "RazerMacOS"
    open
    delay 1
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {240, 120, 780, 440}
    set viewOptions to icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set text size of viewOptions to 13
    set position of item "RazerMacOS.app" of container window to {130, 155}
    set position of item "Applications" of container window to {390, 155}
    try
      set position of item "README.txt" of container window to {260, 300}
    end try
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF

sync
hdiutil detach "$MOUNT"
hdiutil convert /tmp/viper-rw.dmg -format UDZO -imagekey zlib-level=9 -ov -o "$DMG"
rm -f /tmp/viper-rw.dmg
rm -rf "$STAGE"

hdiutil verify "$DMG"
ls -lh "$DMG"
echo "Created $DMG"
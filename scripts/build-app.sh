#!/bin/bash
# Builds build/Oversight.app.
#   scripts/build-app.sh             build only
#   scripts/build-app.sh --install   also copy the app to /Applications and the command line tools to ~/.claude/bin:
#                                    oversight (the API), night-schedule (the calendar), track-run.sh (the run log)
# OVERSIGHT_BUNDLE_ID changes the app's bundle id (default io.github.gogo6969.oversight).
set -euo pipefail
cd "$(dirname "$0")/.."
BUNDLE_ID="${OVERSIGHT_BUNDLE_ID:-io.github.gogo6969.oversight}"

swift build -c release
APP=build/Oversight.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Oversight "$APP/Contents/MacOS/Oversight"

if [ ! -f build/Oversight.icns ]; then
  swift scripts/make-icon.swift build/icon-1024.png
  rm -rf build/Oversight.iconset && mkdir -p build/Oversight.iconset
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out build/Oversight.iconset/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon-1024.png --out build/Oversight.iconset/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns build/Oversight.iconset -o build/Oversight.icns
fi
cp build/Oversight.icns "$APP/Contents/Resources/Oversight.icns"
cp tools/link-sessions.py "$APP/Contents/Resources/link-sessions.py"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Oversight</string>
  <key>CFBundleDisplayName</key><string>Oversight</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>Oversight</string>
  <key>CFBundleIconFile</key><string>Oversight</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "built $APP"

if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Oversight.app
  cp -R "$APP" /Applications/Oversight.app
  echo "installed /Applications/Oversight.app"
  mkdir -p "$HOME/.claude/bin"
  for tool in oversight night-schedule track-run.sh; do
    dest="$HOME/.claude/bin/$tool"
    if [ -f "$dest" ] && ! cmp -s "tools/$tool" "$dest"; then
      cp -p "$dest" "$dest.bak-$(date +%Y%m%d-%H%M%S)"          # keep the version that was there
    fi
    cp "tools/$tool" "$dest" && chmod +x "$dest"
    echo "installed ~/.claude/bin/$tool"
  done
fi

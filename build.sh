#!/bin/bash
# Build VectorLook, install it to ~/Applications and register the Quick Look extensions.
# Needs Xcode (free, App Store). No Apple developer account needed: the app is signed
# "to run locally" on this Mac.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Xcode is needed. Install it from the App Store, open it once, then run:"
  echo "  sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi

# The Xcode project is included. If XcodeGen is installed, regenerate it from project.yml
# so any edits there are picked up.
if command -v xcodegen >/dev/null 2>&1; then
  xcodegen generate --quiet
fi

echo "› Building…"
rm -rf build
xcodebuild -project VectorLook.xcodeproj -scheme VectorLook -configuration Release \
  -derivedDataPath build -quiet \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build

APP="build/Build/Products/Release/VectorLook.app"
DEST="$HOME/Applications"
mkdir -p "$DEST"
echo "› Installing to $DEST/VectorLook.app"
# Quit a running copy, replace it.
osascript -e 'quit app "VectorLook"' >/dev/null 2>&1 || true
rm -rf "$DEST/VectorLook.app"
ditto "$APP" "$DEST/VectorLook.app"
xattr -dr com.apple.quarantine "$DEST/VectorLook.app" 2>/dev/null || true

echo "› Registering extensions"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$DEST/VectorLook.app"
pluginkit -a "$DEST/VectorLook.app/Contents/PlugIns/VectorLookPreview.appex"
pluginkit -a "$DEST/VectorLook.app/Contents/PlugIns/VectorLookThumbnail.appex"
pluginkit -e use -i com.diwalihobby.VectorLook.Preview || true
pluginkit -e use -i com.diwalihobby.VectorLook.Thumbnail || true
open "$DEST/VectorLook.app"
qlmanage -r >/dev/null 2>&1
qlmanage -r cache >/dev/null 2>&1
killall Finder 2>/dev/null || true

echo
echo "Done. Registered extensions:"
pluginkit -m -v -i com.diwalihobby.VectorLook.Preview || true
pluginkit -m -v -i com.diwalihobby.VectorLook.Thumbnail || true
echo
echo "Try it:  select a .dxf or .cdr in Finder and press Space."
echo "Or:      qlmanage -p path/to/file.dxf"

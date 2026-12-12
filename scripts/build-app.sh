#!/bin/zsh
# Builds Tocsin and assembles Tocsin.app without Xcode (the Command Line Tools are enough).
#   scripts/build-app.sh            build and assemble in the build directory
#   scripts/build-app.sh install    also copy the app to /Applications (or ~/Applications if not writable)
# The build directory lives outside the project, so nothing compiled ends up in a synced folder.
set -euo pipefail

ROOT="${0:A:h:h}"
BUILD="${TOCSIN_BUILD_DIR:-$HOME/Library/Caches/Tocsin-build}"
VERSION="$(sed -n 's/.*static let version = "\(.*\)"/\1/p' "$ROOT/Sources/Tocsin/AppState.swift")"
APP="$BUILD/Tocsin.app"

cd "$ROOT"
swift build -c release --scratch-path "$BUILD" --product Tocsin

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/release/Tocsin" "$APP/Contents/MacOS/Tocsin"

# Declares both languages to macOS, so system-provided menus and panels follow the user's language.
# The app's own texts are inline in the code (see Sources/TocsinCore/Lang.swift).
for lang in en fr; do
  mkdir -p "$APP/Contents/Resources/$lang.lproj"
  echo "/* Tocsin texts are inline in the code; this file only declares the language. */" \
    > "$APP/Contents/Resources/$lang.lproj/Localizable.strings"
done

# Icon: 1024 px PNG, turned into an .icns.
ICONSET="$BUILD/Tocsin.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift "$ROOT/scripts/make-icon.swift" "$BUILD/icon-1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$BUILD/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Tocsin.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Tocsin</string>
  <key>CFBundleDisplayName</key><string>Tocsin</string>
  <key>CFBundleIdentifier</key><string>com.github.mrdindon.tocsin</string>
  <key>CFBundleExecutable</key><string>Tocsin</string>
  <key>CFBundleIconFile</key><string>Tocsin</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSLocalNetworkUsageDescription</key><string>Tocsin fetches camera alert pictures from the image server set in its settings.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
EOF

# Local (ad hoc) signature: required by Notification Center.
codesign --force --sign - "$APP"
echo "App assembled: $APP"

if [[ "${1:-}" == "install" ]]; then
  DEST="/Applications"
  [[ -w "$DEST" ]] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
  ditto "$APP" "$DEST/Tocsin.app"
  echo "Installed: $DEST/Tocsin.app"
fi

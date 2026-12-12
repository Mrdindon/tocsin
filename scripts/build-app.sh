#!/bin/zsh
# Compile Tocsin et assemble Tocsin.app, sans Xcode (Command Line Tools suffisent).
#   scripts/build-app.sh            compile et assemble dans le dossier de build
#   scripts/build-app.sh install    en plus, copie l'app dans ~/Applications
# Le dossier de build est hors du projet : rien de compilé n'y traîne, même s'il est dans un dossier synchronisé.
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

# Icône : PNG 1024 px, décliné en .icns.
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
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF

# Signature locale (ad hoc) : nécessaire au Centre de notifications.
codesign --force --sign - "$APP"
echo "Application assemblée : $APP"

if [[ "${1:-}" == "install" ]]; then
  mkdir -p "$HOME/Applications"
  ditto "$APP" "$HOME/Applications/Tocsin.app"
  echo "Installée : $HOME/Applications/Tocsin.app"
fi

#!/bin/bash
# Compila Velocità Rete e la mette in ~/Applications. Serve: macOS 13+ e Xcode Command Line Tools (xcode-select --install).
set -e
QUI="$(cd "$(dirname "$0")" && pwd)"; DEST="${DEST:-$HOME/Applications}"; APP="$DEST/Velocità Rete.app"
[ -z "$SOLO_COMPILA" ] && pkill -x VelocitaRete || true
mkdir -p "$APP/Contents/MacOS"
swiftc -O "$QUI/main.swift" -o "$APP/Contents/MacOS/VelocitaRete"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.velocitarete.app</string>
<key>CFBundleName</key><string>Velocità Rete</string>
<key>CFBundleExecutable</key><string>VelocitaRete</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.4.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "$APP" >/dev/null 2>&1
[ -n "$SOLO_COMPILA" ] && exit 0
open "$APP"; echo "✓ Fatto. Velocità Rete è nella barra dei menu."

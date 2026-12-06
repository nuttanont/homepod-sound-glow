#!/bin/bash
# Builds build/Sound Glow.app (no Xcode needed; Command Line Tools are enough).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Sound Glow.app"

# The app runs the engine with this venv's Python (path recorded in Info.plist),
# so rebuild after moving the repo.
VENV="$ROOT/.venv"
STAMP="$VENV/.requirements-installed"
if [ ! -x "$VENV/bin/python" ]; then
  echo "Creating Python venv…"
  python3.12 -m venv "$VENV"
fi
# Install on first run, after a failed install, or when requirements.txt changes.
if [ ! -f "$STAMP" ] || [ "$ROOT/engine/requirements.txt" -nt "$STAMP" ]; then
  "$VENV/bin/pip" install -q -r "$ROOT/engine/requirements.txt"
  touch "$STAMP"
fi

xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }
ROOT_XML="$(xml_escape "$ROOT")"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$ROOT"/GlowApp/Sources/SoundGlow/*.swift -o "$APP/Contents/MacOS/SoundGlow"
cp "$ROOT/engine/glow_engine.py" "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Sound Glow</string>
  <key>CFBundleDisplayName</key><string>Sound Glow</string>
  <key>CFBundleIdentifier</key><string>local.homepodmini2.soundglow</string>
  <key>CFBundleExecutable</key><string>SoundGlow</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Sound Glow captures app audio to send it to your HomePod.</string>
  <key>NSLocalNetworkUsageDescription</key><string>Sound Glow finds your HomePods and streams audio to them over the local network.</string>
  <key>NSBonjourServices</key><array><string>_raop._tcp</string><string>_airplay._tcp</string></array>
  <key>SGRepoPath</key><string>$ROOT_XML</string>
</dict></plist>
EOF

codesign --force --sign - "$APP"
echo "Built: $APP"

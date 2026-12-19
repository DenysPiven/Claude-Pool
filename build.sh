#!/bin/zsh
# Builds a universal "Claude-Pool.app" into ./build and installs it to ~/Applications.
set -e
cd "$(dirname "$0")"
APP="build/Claude-Pool.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos13 -o build/Claude-Pool-$arch Sources/*.swift
done
lipo -create build/Claude-Pool-arm64 build/Claude-Pool-x86_64 -output "$APP/Contents/MacOS/Claude-Pool"
rm build/Claude-Pool-*
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.local.claudepool</string>
  <key>CFBundleName</key><string>Claude-Pool</string>
  <key>CFBundleExecutable</key><string>Claude-Pool</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.3</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
mkdir -p "$APP/Contents/Resources" && cp showcase.sh "$APP/Contents/Resources/showcase.sh"
codesign --force -s - "$APP"
if [[ "$1" == "--install" ]]; then
  mkdir -p ~/Applications
  pkill -x Claude-Pool || true; pkill -x Claudepool || true; pkill -x Tidepool || true
  rm -rf ~/Applications/"Claude-Pool.app"
  cp -R "$APP" ~/Applications/
  echo "Installed to ~/Applications/Claude-Pool.app"
fi

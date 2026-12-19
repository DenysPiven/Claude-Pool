#!/bin/zsh
# Builds a universal "Claudepool.app" into ./build and installs it to ~/Applications.
set -e
cd "$(dirname "$0")"
APP="build/Claudepool.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos13 -o build/Claudepool-$arch Sources/*.swift
done
lipo -create build/Claudepool-arm64 build/Claudepool-x86_64 -output "$APP/Contents/MacOS/Claudepool"
rm build/Claudepool-*
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.local.claudepool</string>
  <key>CFBundleName</key><string>Claudepool</string>
  <key>CFBundleExecutable</key><string>Claudepool</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
mkdir -p "$APP/Contents/Resources" && cp showcase.sh "$APP/Contents/Resources/showcase.sh"
codesign --force -s - "$APP"
if [[ "$1" == "--install" ]]; then
  mkdir -p ~/Applications
  pkill -x Claudepool || true; pkill -x CrabDen || true
  rm -rf ~/Applications/"Claudepool.app"
  cp -R "$APP" ~/Applications/
  echo "Installed to ~/Applications/Claudepool.app"
fi

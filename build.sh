#!/bin/zsh
# Builds Їжак.app into ./build (Apple silicon + Intel, macOS 13 or later).
#   ./build.sh          build only
#   ./build.sh install  also copy it to /Applications
set -e
cd "$(dirname "$0")"

APP="build/Їжак.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos13.0 -o build/Ixak-$arch Sources/main.swift
done
lipo -create -output "$APP/Contents/MacOS/Ixak" build/Ixak-arm64 build/Ixak-x86_64
cp Info.plist "$APP/Contents/"

# App icon, drawn by Icon/make_icon.swift (also refreshes the website images in docs/)
rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
swift Icon/make_icon.swift build/AppIcon.iconset docs
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "$1" == "install" ]]; then
  rm -rf "/Applications/Їжак.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Їжак.app"
fi

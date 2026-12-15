#!/bin/zsh
# Builds Їжак and publishes it as a GitHub release.  Usage: ./release.sh 1.0
# The website's download button always points to the latest release's Ixak.zip.
set -e
cd "$(dirname "$0")"
VERSION="${1:?Give a version, e.g. ./release.sh 1.0}"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y%m%d%H%M)" Info.plist
./build.sh
ditto -c -k --keepParent "build/Їжак.app" build/Ixak.zip

gh release create "v$VERSION" build/Ixak.zip --title "Їжак $VERSION" \
  --notes "Download **Ixak.zip**, unzip it, and move Їжак to Applications. See https://gauthiervasseur.github.io/ixak/ for the first-launch steps."

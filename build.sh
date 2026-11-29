#!/bin/bash
# Builds Guitar Downloader as a self-contained app (yt-dlp, deno and ffmpeg inside)
# and installs it in /Applications. Nothing else needs to be installed to use it.
#
#   ./build.sh               for this Mac (Apple Silicon or Intel)
#   ./build.sh --universal   one app for every Mac, to share (about twice as big)
#   ./build.sh --refresh     download the newest tools before building
set -euo pipefail
cd "$(dirname "$0")"

for arg in "$@"; do
  case "$arg" in
    --universal) export UNIVERSAL=1 ;;
    --refresh) REFRESH=1 ;;
    *) echo "Unknown option: $arg"; exit 2 ;;
  esac
done

# Use the full Xcode even if only the command-line tools are selected.
if ! xcodebuild -version >/dev/null 2>&1; then
  XC=$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1 || true)
  if [ -n "$XC" ]; then
    export DEVELOPER_DIR="$XC/Contents/Developer"
  else
    echo "Xcode is needed to build the app (free on the Mac App Store). Install it, open it once, then run this again."
    exit 1
  fi
fi

echo "==> Getting yt-dlp, deno and ffmpeg"
if [ "${REFRESH:-0}" = 1 ]; then Scripts/fetch-tools.sh --force; else Scripts/fetch-tools.sh; fi

echo "==> Building with $(xcodebuild -version | head -1)"
xcodebuild -project GuitarDownloader.xcodeproj -target GuitarDownloader \
  -configuration Release SYMROOT="$PWD/build" build -quiet

APP="build/Release/Guitar Downloader.app"
codesign --verify --deep "$APP" >/dev/null 2>&1 || codesign --force --deep -s - "$APP"

echo "==> Installing to /Applications"
rm -rf "/Applications/Guitar Downloader.app"
ditto "$APP" "/Applications/Guitar Downloader.app"

# A zip you can copy to another Mac.
ditto -c -k --keepParent "$APP" "build/Guitar Downloader.zip"

echo
echo "Done: $(du -sh "/Applications/Guitar Downloader.app" | cut -f1) app in /Applications."
echo "To give it to another Mac, use build/Guitar Downloader.zip"
[ "${UNIVERSAL:-0}" = 1 ] || echo "(It runs on Macs with the same kind of processor as this one; use --universal for all Macs.)"
open "/Applications/Guitar Downloader.app"

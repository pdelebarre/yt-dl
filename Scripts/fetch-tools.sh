#!/bin/bash
# Downloads the tools Guitar Downloader carries inside the app:
#   yt-dlp (official macOS build), deno (YouTube's JS checks), ffmpeg + ffprobe.
# They go to ./Tools and are copied into the app by Xcode.
#
#   Scripts/fetch-tools.sh             tools for this Mac's processor (default)
#   UNIVERSAL=1 Scripts/fetch-tools.sh tools for Apple Silicon *and* Intel Macs (bigger)
#   Scripts/fetch-tools.sh --force     download again (newest versions)
#   YTDLP_TAG=2026.11.23 DENO_TAG=v2.6.0 FFMPEG_TAG=b6.1.1 ...   pin exact releases (used by CI)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Tools"
TOOLS="yt-dlp deno ffmpeg ffprobe"
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then HOST=arm64; else HOST=x86_64; fi
if [ "${UNIVERSAL:-0}" = "1" ]; then WANT=universal; ARCHS="arm64 x86_64"; else WANT=$HOST; ARCHS=$HOST; fi

have_all() {
  [ -f "$OUT/.arch" ] || return 1
  local have
  have="$(cat "$OUT/.arch")"
  # Universal tools also cover this Mac, so keep them (Xcode's build step calls us without UNIVERSAL).
  [ "$have" = "$WANT" ] || { [ "$have" = universal ] && [ "$WANT" = "$HOST" ]; } || return 1
  for t in $TOOLS; do [ -x "$OUT/$t" ] || return 1; done
  return 0
}
if [ "$FORCE" = 0 ] && have_all; then
  echo "Guitar Downloader tools already present ($WANT)."
  exit 0
fi

GH=https://github.com
# rel <owner/repo> <tag-or-empty> <file>: download URL for a release asset
rel() {
  if [ -n "$2" ]; then echo "$GH/$1/releases/download/$2/$3"; else echo "$GH/$1/releases/latest/download/$3"; fi
}
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

get() { echo "  downloading ${2##*/}"; curl -fsSL --retry 3 -o "$1" "$2"; }
check() {  # check <expected-sha256> <file>
  local actual
  actual="$(shasum -a 256 "$2" | awk '{print $1}')"
  if [ "$actual" != "$1" ]; then echo "error: checksum mismatch for ${2##*/}" >&2; exit 1; fi
}
combine() {  # combine <name> <files...>: one file as is, several merged into a universal binary
  local name=$1; shift
  if [ $# -eq 1 ]; then cp "$1" "$TMP/out/$name"; else lipo -create "$@" -output "$TMP/out/$name"; fi
  chmod 755 "$TMP/out/$name"
}

echo "Fetching Guitar Downloader tools ($WANT)…"
mkdir -p "$TMP/out"

# yt-dlp: the official build is already universal and includes the YouTube solver scripts.
get "$TMP/yt-dlp_macos" "$(rel yt-dlp/yt-dlp "${YTDLP_TAG:-}" yt-dlp_macos)"
get "$TMP/SUMS" "$(rel yt-dlp/yt-dlp "${YTDLP_TAG:-}" SHA2-256SUMS)"
check "$(awk '$2=="yt-dlp_macos"{print $1}' "$TMP/SUMS")" "$TMP/yt-dlp_macos"
combine yt-dlp "$TMP/yt-dlp_macos"

# deno and ffmpeg/ffprobe: one download per processor type.
DENO=(); FFMPEG=(); FFPROBE=()
for a in $ARCHS; do
  if [ "$a" = arm64 ]; then d=aarch64; f=arm64; else d=x86_64; f=x64; fi
  z="deno-$d-apple-darwin.zip"
  get "$TMP/$z" "$(rel denoland/deno "${DENO_TAG:-}" "$z")"
  get "$TMP/$z.sha" "$(rel denoland/deno "${DENO_TAG:-}" "$z.sha256sum")"
  check "$(awk '{print $1; exit}' "$TMP/$z.sha")" "$TMP/$z"
  mkdir -p "$TMP/deno-$a"
  unzip -q -o "$TMP/$z" -d "$TMP/deno-$a"
  DENO+=("$TMP/deno-$a/deno")

  for tool in ffmpeg ffprobe; do
    get "$TMP/$tool-$a.gz" "$(rel eugeneware/ffmpeg-static "${FFMPEG_TAG:-}" "$tool-darwin-$f.gz")"
    gunzip -f "$TMP/$tool-$a.gz"
  done
  FFMPEG+=("$TMP/ffmpeg-$a"); FFPROBE+=("$TMP/ffprobe-$a")
done
combine deno "${DENO[@]}"
combine ffmpeg "${FFMPEG[@]}"
combine ffprobe "${FFPROBE[@]}"

# Every executable on a Mac must be signed; sign locally any that aren't.
for t in $TOOLS; do
  codesign -v "$TMP/out/$t" 2>/dev/null || codesign --force -s - "$TMP/out/$t"
done

mkdir -p "$OUT"
for t in $TOOLS; do mv -f "$TMP/out/$t" "$OUT/$t"; done
echo "$WANT" > "$OUT/.arch"
{
  echo "yt-dlp  $("$OUT/yt-dlp" --version 2>/dev/null || echo '?')"
  echo "deno    $("$OUT/deno" --version 2>/dev/null | head -1 || echo '?')"
  echo "ffmpeg  $("$OUT/ffmpeg" -version 2>/dev/null | head -1 || echo '?')"
} > "$OUT/VERSIONS.txt"
cat "$OUT/VERSIONS.txt"
echo "Tools ready in $OUT"

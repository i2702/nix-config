#!/usr/bin/env bash
# render.py の本番画像から、Xcode / macOS 向けの配布形式を作る。
#
#   export.sh OUTDIR
#
# OUTDIR/ios-1024.png があれば   → OUTDIR/AppIcon.appiconset (Xcode 14 以降の単一サイズ形式)
# OUTDIR/macos-1024.png があれば → OUTDIR/AppIcon.icns
set -euo pipefail

outdir=${1:?usage: export.sh OUTDIR}

if [[ -f "$outdir/ios-1024.png" ]]; then
  set_dir="$outdir/AppIcon.appiconset"
  mkdir -p "$set_dir"
  cp "$outdir/ios-1024.png" "$set_dir/AppIcon-1024.png"
  cat >"$set_dir/Contents.json" <<'JSON'
{
  "images" : [
    {
      "filename" : "AppIcon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
  echo "$set_dir"
fi

if [[ -f "$outdir/macos-1024.png" ]]; then
  iconset="$outdir/AppIcon.iconset"
  rm -rf "$iconset"
  mkdir -p "$iconset"
  for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$outdir/macos-1024.png" --out "$iconset/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z "$d" "$d" "$outdir/macos-1024.png" --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$iconset" -o "$outdir/AppIcon.icns"
  rm -rf "$iconset"
  echo "$outdir/AppIcon.icns"
fi

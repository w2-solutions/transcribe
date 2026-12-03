#!/bin/sh
# The app icon is design/AppIcon.icon, an Icon Composer document (Liquid Glass) used by both apps: a light and a dark
# ground (fill-specializations in icon.json) under two glass groups. In front, Assets/Bars.svg (the seven prism bars,
# each lit on its own), drawn white in the tinted and clear looks. Behind them, Assets/Disc.svg, a frosted glass lens
# (a circle of radius 416, blue-grey in light, slate in dark, mostly see-through): the record key's disc, and the
# surface that gives the icon its glass rim, highlight and depth. design/AppIcon.svg is the flat master the bars come
# from (the record key's geometry test reads it too), so change the bars there and run this script; Disc.svg is
# written by hand.
#
#   design/render-icon.sh [output-dir]       regenerate Assets/Bars.svg from AppIcon.svg, then render iOS and macOS
#                                            in Default (light), Dark, TintedLight, TintedDark, ClearLight and
#                                            ClearDark to output-dir (default: a new temporary folder) for review
#   design/render-icon.sh --mac-fallback     also rewrite the PNGs of Apps/Mac/Resources/Assets.xcassets/
#                                            AppIcon.appiconset (needs ImageMagick's magick)
#
# The ground colours, glass, shadow and translucency are in AppIcon.icon/icon.json; Icon Composer
# (/Applications/Xcode.app/Contents/Applications/Icon Composer.app) opens the document too.
#
# The Mac appiconset is not compiled into the app: actool uses AppIcon.icon, which has the same name. It stays only
# because scripts/tests/release-scripts-test.sh builds its stub app's icon from those PNGs; --mac-fallback keeps
# them looking like the real icon (macOS light rendition, 824 of 1024 points with the system's margin).
set -eu
ICTOOL="${ICTOOL:-/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ICON="$HERE/AppIcon.icon"
MAC_FALLBACK=0
OUT=""
for arg in "$@"; do
  case "$arg" in
    --mac-fallback) MAC_FALLBACK=1 ;;
    *) OUT="$arg" ;;
  esac
done
[ -n "$OUT" ] || OUT="$(mktemp -d)"
mkdir -p "$OUT"

# Assets/Bars.svg = AppIcon.svg's prism gradient and bars, without its flat ground.
python3 -I - "$HERE/AppIcon.svg" "$ICON/Assets/Bars.svg" <<'EOF'
import re, sys
svg = open(sys.argv[1]).read()
prism = re.search(r'<linearGradient id="prism".*?</linearGradient>', svg, re.S).group(0)
bars = re.search(r'<g fill="url\(#prism\)">.*?</g>', svg, re.S).group(0)
open(sys.argv[2], "w").write(
    '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n'
    f'<defs>\n{prism}\n</defs>\n{bars}\n</svg>\n')
EOF

for platform in iOS macOS; do
  for rendition in Default Dark TintedLight TintedDark ClearLight ClearDark; do
    name="icon-$(echo "$platform" | tr 'A-Z' 'a-z')-$(echo "$rendition" | tr 'A-Z' 'a-z').png"
    "$ICTOOL" "$ICON" --export-image --output-file "$OUT/$name" --platform "$platform" \
      --rendition "$rendition" --width 1024 --height 1024 --scale 1 --tint-color 0.6 --tint-strength 0.75 >/dev/null
  done
done

if [ "$MAC_FALLBACK" = 1 ]; then
  SET="$HERE/../Apps/Mac/Resources/Assets.xcassets/AppIcon.appiconset"
  "$ICTOOL" "$ICON" --export-image --output-file "$OUT/mac-body.png" --platform macOS --rendition Default \
    --width 824 --height 824 --scale 1 >/dev/null
  magick "$OUT/mac-body.png" -background none -gravity center -extent 1024x1024 "$OUT/mac-1024.png"
  for size in 16 32 64 128 256 512 1024; do
    magick "$OUT/mac-1024.png" -filter Lanczos -resize "${size}x${size}" -strip "PNG32:$SET/icon_$size.png"
  done
fi
echo "$OUT"

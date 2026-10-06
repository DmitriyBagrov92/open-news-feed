#!/bin/bash
# The App Store creative assets (App Store Connect › Manage your App Store assets — the web only,
# the API has no endpoint yet): the product page header (21:9, 3840 × 1646) and the search results
# asset (3:2, 3840 × 2560), drawn by scripts/creative/creative.html over the App Store captures
# (run scripts/appstore-screenshots.sh first). Opaque JPEGs in screenshots/appstore/creative/.
#
#   ios/scripts/creative-assets.sh
set -euo pipefail
IOS="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$IOS/screenshots/appstore/creative"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
PAGE="file://$IOS/scripts/creative/creative.html"
mkdir -p "$OUT"
render() { # layout width height name
  local png="$OUT/$4.png"
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --allow-file-access-from-files --window-size="$2,$3" --screenshot="$png" "$PAGE?layout=$1" >/dev/null 2>&1
  # App Store Connect refuses an alpha channel: a JPEG has none
  sips -s format jpeg -s formatOptions 95 "$png" --out "$OUT/$4.jpg" >/dev/null
  rm -f "$png"
  echo "$OUT/$4.jpg ($(sips -g pixelWidth -g pixelHeight "$OUT/$4.jpg" | awk '/pixel/ { printf "%s ", $2 }'))"
}
render header 3840 1646 header-21x9
render search 3840 2560 search-3x2

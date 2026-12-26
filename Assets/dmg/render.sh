#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
chrome=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
profile=$(mktemp -d)
trap 'rm -rf "$profile"' EXIT

flags=(--headless=new --hide-scrollbars --user-data-dir="$profile")
"$chrome" "${flags[@]}" --window-size=680,420 --force-device-scale-factor=1 --screenshot="$here/background.png" "file://$here/background.html" >/dev/null 2>&1
"$chrome" "${flags[@]}" --window-size=680,420 --force-device-scale-factor=2 --screenshot="$here/background@2x.png" "file://$here/background.html" >/dev/null 2>&1

sips -s dpiWidth 144 -s dpiHeight 144 "$here/background@2x.png" >/dev/null
tiffutil -cathidpicheck "$here/background.png" "$here/background@2x.png" -out "$here/background.tiff" >/dev/null

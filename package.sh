#!/usr/bin/env bash
# Package build/Keyswap.app into a compressed drag-to-Applications DMG at dist/Keyswap.dmg
set -euo pipefail
cd "$(dirname "$0")"

if [[ "${1:-}" != "--skip-build" ]] || [[ ! -d "build/Keyswap.app" ]]; then
  ./build.sh
fi

mkdir -p dist
STAGE="$(mktemp -d /tmp/keyswap-dmg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

cp -R build/Keyswap.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

DMG="dist/Keyswap.dmg"
rm -f "$DMG"
hdiutil create -volname "Keyswap" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "Created $DMG ($(du -h "$DMG" | awk '{print $1}'))"

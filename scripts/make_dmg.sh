#!/usr/bin/env bash
# Packs mac-app/build.noindex/Plateau.app into Plateau-<version>.dmg: a window with the app
# and an Applications shortcut, so installing is "open, drag, done".
set -euo pipefail
cd "$(dirname "$0")/.."
APP="mac-app/build.noindex/Plateau.app"
[ -d "$APP" ] || { echo "Build first: cd mac-app && ./build_app.sh"; exit 1; }
VER=$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString)
OUT="Plateau-$VER.dmg"
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
# The DMG leaves this Mac: never ship vendor files (START-HERE rule 5). Without them
# the app still runs; the demo replay and the reference curves stay empty.
for f in Akku_Bild.jpg Referenzakku1.TXT Referenzakku2.TXT com3_transcript_full.txt; do
    rm -f "$STAGE/Plateau.app/Contents/Resources/$f"
done
codesign --force --deep --sign - "$STAGE/Plateau.app" >/dev/null 2>&1
ln -s /Applications "$STAGE/Applications"
rm -f "$OUT"
hdiutil create -volname "Plateau $VER" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
rm -rf "$STAGE"
echo "-> $OUT ($(du -h "$OUT" | cut -f1))"

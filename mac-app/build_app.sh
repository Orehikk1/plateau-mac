#!/usr/bin/env bash
# Builds SLSSMac and packages it as a real double-clickable Mac app
# (Plateau.app) instead of a `swift run` terminal process.
#
# Run this any time the Swift source changes:
#   ./build_app.sh
#
# Output: "build.noindex/Plateau.app" — double-click it, or drag it to
# Applications/Dock like any other Mac app.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Plateau"
# Built inside a ".noindex" folder so Spotlight and Launchpad never list a
# second Plateau next to the one in Applications (owner 23 Oct: "2 apps").
mkdir -p build.noindex
BUNDLE="build.noindex/$APP_NAME.app"

echo "1/4 Building release binary..."
swift build -c release

echo "2/4 Assembling app bundle..."
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp .build/release/SLSSMac "$BUNDLE/Contents/MacOS/SLSSMac"

# SwiftPM puts the target's resources in their own bundle. Bundle.module finds
# it via Bundle.main.resourceURL, so it belongs in Contents/Resources — not
# beside the executable, where codesign rejects it for having no Info.plist.
# Without this the battery photo and both reference discharge curves silently
# fail to load and the report has no curves to compare against.

# Also copy the assets flat into Resources. AppResources looks here first, so
# nothing has to go through CFBundle path probing to find them.
RES=.build/release/SLSSMac_SLSSMac.bundle
[ -d "$RES/Contents/Resources" ] && RES="$RES/Contents/Resources"   # newer SwiftPM (23 Oct) nests them
cp -R "$RES"/* "$BUNDLE/Contents/Resources/" 2>/dev/null || true
rm -f "$BUNDLE/Contents/Resources/Info.plist"   # resources once, flat (21 Oct audit; the app never uses Bundle.module)
strip -x "$BUNDLE/Contents/MacOS/SLSSMac" 2>/dev/null || true   # debug symbols are not needed to run
chmod -R a+r "$BUNDLE/Contents/Resources/"*

# SwiftPM emits that bundle as a bare directory with no Info.plist, which
# CFBundle will not open — so Bundle.module finds nothing and every vendor
# asset silently fails to load. Give it the minimum plist that makes it a real
# bundle.

cp Info.plist "$BUNDLE/Contents/Info.plist"
# The two books, for the Help menu.
cp ../docs/manual/Plateau-User-Guide.pdf ../docs/manual/Plateau-Field-Notes.pdf "$BUNDLE/Contents/Resources/" 2>/dev/null || true
printf 'APPL????' > "$BUNDLE/Contents/PkgInfo"

if [ -f build_tmp/AppIcon.icns ]; then
    cp build_tmp/AppIcon.icns "$BUNDLE/Contents/Resources/AppIcon.icns"
else
    echo "   (no icon found at build_tmp/AppIcon.icns — app will use a generic icon)"
fi

echo "3/4 Signing (ad-hoc, so macOS doesn't flag it as untrusted)..."
codesign --force --deep --sign - "$BUNDLE"

echo "4/4 Done."
echo ""
echo "-> \"$BUNDLE\" is ready. Double-click it in Finder, or run:"
echo "   open \"$BUNDLE\""

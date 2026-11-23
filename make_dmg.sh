#!/bin/zsh
# Builds Glint (Apple Silicon / arm64 only) and packages it into a drag-to-install DMG.
set -e
cd "$(dirname "$0")"
./build.sh
APP=build/Glint.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/Glint-${VERSION}-AppleSilicon.dmg"
STAGE=build/dmg-stage

# Refuse to package anything that isn't arm64-only.
ARCHS=$(lipo -archs "$APP/Contents/MacOS/Glint")
[[ "$ARCHS" == "arm64" ]] || { echo "Expected arm64-only binary, got: $ARCHS"; exit 1; }

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "Installer/How to Install.txt" "$STAGE/"
hdiutil create -volname "Glint" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
codesign --force --sign - "$DMG"
rm -rf "$STAGE"
echo "Created $DMG"

# Ship the DMG and the install guide (also inside the DMG) in dist/.
mkdir -p dist
cp "$DMG" dist/
cp "Installer/How to Install.txt" "dist/How to Install.txt"
echo "Copied to dist/: $(basename "$DMG"), How to Install.txt"

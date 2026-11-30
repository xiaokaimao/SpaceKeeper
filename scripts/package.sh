#!/bin/sh
set -eu
# Sign outside File Provider directories, which can attach FinderInfo to newly created bundles.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/SpaceKeeper.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X build/SpaceKeeper "$app/Contents/MacOS/"
cp -X Info.plist "$app/Contents/"
cp -X LICENSE NOTICE.md build/SpaceKeeper.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto --norsrc "$app" build/SpaceKeeper.app
codesign --verify build/SpaceKeeper.app
ditto -c -k --norsrc --keepParent "$app" "$stage/SpaceKeeper.zip"
mv "$stage/SpaceKeeper.zip" build/SpaceKeeper.zip

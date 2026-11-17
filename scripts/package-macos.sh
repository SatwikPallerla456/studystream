#!/usr/bin/env bash
# Package only the release app, never the local user's container or cache.
set -euo pipefail
version="${1:?Pass the release version}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.+~-][a-zA-Z0-9.]+)?$ ]] || { echo 'Invalid release version' >&2; exit 1; }
app=build/macos/Build/Products/Release/Tangerine.app
codesign --verify --deep --strict "$app"
python3 scripts/check-release-bundle.py "$app"
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/Tangerine"
profile="${TANGERINE_MACOS_NOTARY_PROFILE:-}"
if [[ -n "$profile" ]]; then
  codesign --verify --strict -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/volume"
ditto "$app" "$stage/volume/Tangerine.app"
ln -s /Applications "$stage/volume/Applications"
mkdir -p dist
name="Tangerine-${version}-macos-universal.dmg"
image="$stage/$name"
hdiutil create -volname Tangerine -srcfolder "$stage/volume" -format UDZO "$image"
if [[ -n "$profile" ]]; then
  xcrun notarytool submit "$image" --keychain-profile "$profile" --wait
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
fi
hdiutil verify "$image"
mv "$image" "dist/$name"

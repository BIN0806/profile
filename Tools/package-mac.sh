#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build Build
node Tools/beta.mjs
if [[ "${1:-}" != "--assemble" ]]; then
  swift build -c release
  npm run tauri -- build --bundles app --no-sign
fi
src=src-tauri/target/release/bundle/macos/Profile.app
test -x .build/release/profile-probe
test -x "$src/Contents/MacOS/profile-desktop"
staging=$(mktemp -d "$PWD/.build/profile-package.XXXXXXXX")
app="$staging/Profile.app"
ditto "$src" "$app"
title=$(node -p 'require("./src-tauri/tauri.conf.json").app.windows[0].title')
number=$(node -p 'require("./package.json").version.split("-")[0]')
plutil -replace CFBundleGetInfoString -string "$title" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$number" "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$number" "$app/Contents/Info.plist"
plutil -replace LSMinimumSystemVersion -string 13.0 "$app/Contents/Info.plist"
ditto integrations "$app/Contents/Resources/integrations"
ditto .build/release/profile-probe "$app/Contents/MacOS/profile-helper"
codesign --force --sign - --timestamp=none "$app/Contents/MacOS/profile-helper"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep --verbose=2 "$app"
plutil -lint "$app/Contents/Info.plist"
if [[ -e Build/Profile.app ]]; then
  previous=$(mktemp -d "$PWD/.build/previous-app.XXXXXXXX")
  mv Build/Profile.app "$previous/Profile.app"
fi
if ! mv "$app" Build/Profile.app; then
  if [[ -n "${previous:-}" ]]; then mv "$previous/Profile.app" Build/Profile.app; fi
  exit 1
fi
rmdir "$staging"
echo "Verified local build in Build/Profile.app"

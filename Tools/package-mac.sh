#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build Build
node Tools/beta.mjs
# An ad hoc signature is specific to a build. Reuse a pinned certificate when
# configured, and fail the build if that identity becomes unavailable.
pin="$HOME/Library/Application Support/Profile Build/signing-identity"
identity=${PROFILE_SIGNING_IDENTITY:-}
if [[ -z "$identity" && -f "$pin" ]]; then
  identity=$(cat "$pin")
elif [[ -z "$identity" ]]; then
  identity=-
  echo "No signing identity configured. This ad hoc build may need new Accessibility approval." >&2
fi
if [[ "$identity" != "-" && ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
  echo "Expected a code signing certificate fingerprint. Check PROFILE_SIGNING_IDENTITY or the signing-identity file." >&2
  exit 1
fi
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
codesign --force --sign "$identity" --identifier local.profile.workspace.helper --timestamp=none "$app/Contents/MacOS/profile-helper"
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --strict --deep --verbose=2 "$app"
if [[ "$identity" != "-" ]]; then
  for binary in "$app" "$app/Contents/MacOS/profile-helper"; do
    codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$binary"
    requirement=$(codesign --display -r- "$binary")
    if [[ "$requirement" != *"designated => identifier "* || "$requirement" == *cdhash* ]]; then
      echo "The new signature lacks a persistent signing identity. Keeping the prior build." >&2
      exit 1
    fi
  done
fi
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

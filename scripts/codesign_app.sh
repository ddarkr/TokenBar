#!/bin/bash
#   scripts/codesign_app.sh <TokenBar.app> <identity|-> [keychain]
#
# Only an explicit '-' opts into ad-hoc signing. Never inherit entitlements
# from the build artifact, including nested Sparkle code.
set -euo pipefail

APP="$1"
IDENTITY="${2:?provide a signing identity or - for ad-hoc signing}"
KEYCHAIN="${3:-}"

SIGN=(codesign --force --sign "$IDENTITY")
if [ "$IDENTITY" != - ]; then
  SIGN+=(--options runtime --timestamp)
  [ -n "$KEYCHAIN" ] && SIGN+=(--keychain "$KEYCHAIN")
fi

# Sign inside out, not with --deep.
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE="$FRAMEWORK/Versions/B"
for path in "$FRAMEWORK/XPCServices" "$SPARKLE/XPCServices"; do
  if [[ -e "$path" || -L "$path" ]]; then
    echo "error: unexpected Sparkle XPC services: $path" >&2
    exit 1
  fi
done
"${SIGN[@]}" "$SPARKLE/Autoupdate"
"${SIGN[@]}" "$SPARKLE/Updater.app"
"${SIGN[@]}" "$FRAMEWORK"

"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"

#!/bin/bash
# Sign TokenBar.app with Developer ID, hardened runtime and a secure timestamp.
#
#   scripts/codesign_app.sh <TokenBar.app> <identity> [keychain]
#
# No entitlements are passed: the app needs none (Keychain reads go through a
# child /usr/bin/security process, the Rust core is statically linked, nothing
# is loaded at runtime). Adding one is a maintainer decision, and
# verify_signed_app.sh fails a release whose main executable carries any.
set -euo pipefail

APP="$1"
IDENTITY="$2"
KEYCHAIN="${3:-}"

SIGN=(codesign --force --options runtime --timestamp --sign "$IDENTITY")
[ -n "$KEYCHAIN" ] && SIGN+=(--keychain "$KEYCHAIN")

"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"

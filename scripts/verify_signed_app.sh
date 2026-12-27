#!/bin/bash
# Verify the extracted release app, not the folder that was signed.
#   scripts/verify_signed_app.sh <TokenBar.app> <team-id|->
# '-' requires ad-hoc signatures instead of notarized Developer ID.
set -euo pipefail

APP="$1"
TEAM="$2"
fail() { echo "error: $*" >&2; exit 1; }

[ -n "$TEAM" ] || fail "no team id given"
codesign --verify --deep --strict "$APP" || fail "codesign --verify --deep --strict failed"

verify_signature() {
  local target="$1" info ent
  info=$(codesign -dv --verbose=2 "$target" 2>&1) || fail "cannot read signature: $target"
  if [ "$TEAM" = - ]; then
    grep -qx 'Signature=adhoc' <<<"$info" || fail "not ad-hoc signed: $target"
    if grep -q 'flags=.*runtime' <<<"$info"; then
      fail "unexpected hardened runtime on ad-hoc code: $target"
    fi
  else
    grep -q '^Authority=Developer ID Application: ' <<<"$info" || fail "not signed with a Developer ID Application certificate: $target"
    grep -Fqx "TeamIdentifier=$TEAM" <<<"$info" || fail "team identifier is not $TEAM: $target"
    grep -q 'flags=.*(runtime)' <<<"$info" || fail "hardened runtime flag missing: $target"
  fi
  ent=$(codesign -d --entitlements - --xml "$target" 2>/dev/null) || fail "cannot read entitlements: $target"
  [ -z "$ent" ] || fail "$target carries entitlements; adding any needs the maintainer's sign-off"
}

verify_signature "$APP"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE="$FRAMEWORK/Versions/B"
for path in "$FRAMEWORK/XPCServices" "$SPARKLE/XPCServices"; do
  if [[ -e "$path" || -L "$path" ]]; then
    fail "unexpected Sparkle XPC services: $path"
  fi
done
for target in "$FRAMEWORK" "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"; do
  codesign --verify --strict "$target" || fail "invalid nested signature: $target"
  verify_signature "$target"
done

if [ "$TEAM" = - ]; then
  echo "verified ad-hoc signatures: $APP"
  exit 0
fi

xcrun stapler validate "$APP" >/dev/null || fail "no stapled notarization ticket"
# Captured first: `spctl | grep -q` under pipefail can fail a passing check
# when grep exits early and spctl dies of SIGPIPE.
GATEKEEPER=$(spctl -a -vv -t exec "$APP" 2>&1 || true)
grep -qx 'source=Notarized Developer ID' <<<"$GATEKEEPER" || fail "Gatekeeper does not report Notarized Developer ID: $GATEKEEPER"
echo "verified: $APP"

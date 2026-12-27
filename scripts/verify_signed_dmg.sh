#!/bin/bash
# Assert that an installer DMG is what a release must ship: signed by the
# expected Developer ID team, notarized with the ticket stapled, accepted by
# Gatekeeper for opening, and holding a TokenBar.app that itself passes
# verify_signed_app.sh.
#
#   scripts/verify_signed_dmg.sh <TokenBar.dmg> <team-id>
set -euo pipefail

DMG="$1"
TEAM="$2"
fail() { echo "error: $*" >&2; exit 1; }

[ -n "$TEAM" ] || fail "no team id given"
codesign --verify --strict "$DMG" || fail "codesign --verify failed on the DMG"
INFO=$(codesign -dv --verbose=2 "$DMG" 2>&1)
grep -q '^Authority=Developer ID Application: ' <<<"$INFO" || fail "DMG not signed with a Developer ID Application certificate"
grep -qx "TeamIdentifier=$TEAM" <<<"$INFO" || fail "DMG team identifier is not $TEAM"
xcrun stapler validate "$DMG" >/dev/null || fail "no stapled notarization ticket on the DMG"
GATEKEEPER=$(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 || true)
grep -qx 'source=Notarized Developer ID' <<<"$GATEKEEPER" || fail "Gatekeeper does not report Notarized Developer ID for the DMG: $GATEKEEPER"

MNT=$(mktemp -d)
trap 'hdiutil detach "$MNT" -quiet 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true' EXIT
hdiutil attach "$DMG" -nobrowse -readonly -noverify -mountpoint "$MNT" -quiet
[ "$(diskutil info -plist "$MNT" | plutil -extract VolumeName raw -)" = TokenBar ] || fail "unexpected DMG volume name"
ENTRIES=$(ls -A1 "$MNT" | LC_ALL=C sort)
[ "$ENTRIES" = $'.VolumeIcon.icns\nApplications\nTokenBar.app' ] || fail "unexpected DMG contents: $ENTRIES"
[ -d "$MNT/TokenBar.app" ] && [ ! -L "$MNT/TokenBar.app" ] || fail "expected a TokenBar.app directory"
[ -f "$MNT/.VolumeIcon.icns" ] && [ ! -L "$MNT/.VolumeIcon.icns" ] || fail "expected a volume icon file"
cmp -s "$MNT/.VolumeIcon.icns" "$MNT/TokenBar.app/Contents/Resources/icon.icns" || fail "volume icon differs from TokenBar.app"
[ "$(xcrun GetFileInfo -aC "$MNT")" = 1 ] || fail "custom volume icon flag missing"
[ "$(readlink "$MNT/Applications" 2>/dev/null)" = /Applications ] || fail "DMG has no Applications link to /Applications"
"$(dirname "$0")/verify_signed_app.sh" "$MNT/TokenBar.app" "$TEAM"
echo "verified: $DMG"

#!/bin/bash
# Assemble the installer DMG around a signed TokenBar.app.
#
#   scripts/make_dmg.sh <TokenBar.app> <out.dmg>
set -euo pipefail

APP="$1"
OUT="$2"

WORK=$(mktemp -d)
STAGE="$WORK/stage"
MNT="$WORK/mount"
mkdir "$STAGE" "$MNT"
cleanup() {
  if [ -d "$MNT" ]; then
    hdiutil detach "$MNT" -quiet 2>/dev/null || true
    rmdir "$MNT" || return
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
ditto "$APP" "$STAGE/TokenBar.app"
ln -s /Applications "$STAGE/Applications"
# Use Finder's native layout and the signed app's icon for the volume.
cp "$STAGE/TokenBar.app/Contents/Resources/icon.icns" "$STAGE/.VolumeIcon.icns"
chmod 755 "$STAGE"
chmod 644 "$STAGE/.VolumeIcon.icns"

# hdiutil on hosted runners fails now and then with "Resource busy"; a
# retry here is cheaper than re-running a release after notarization.
for attempt in 1 2 3; do
  if hdiutil create -quiet -volname TokenBar -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/base.dmg"; then
    # -srcfolder copies entries, not the Finder flags on the source root.
    hdiutil attach "$WORK/base.dmg" -quiet -nobrowse -noautoopen -mountpoint "$MNT"
    xcrun SetFile -a C "$MNT"
    hdiutil detach "$MNT" -quiet
    rmdir "$MNT"
    hdiutil convert "$WORK/base.dmg" -quiet -format UDZO -ov -o "$OUT"
    echo "==> $OUT"
    exit 0
  fi
  echo "hdiutil create failed (attempt $attempt); retrying" >&2
  sleep 10
done
echo "error: hdiutil create failed three times" >&2
exit 1

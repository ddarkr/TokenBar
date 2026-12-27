#!/bin/bash
# Assemble TokenBar.app from the SwiftPM release build.
#
#   scripts/bundle.sh [marketing-version] [build-number]
#
# Run from the repo root.
set -euo pipefail

VERSION="${1:-1.0.0}"
BUILD_NUMBER="${2:-100}"
BUNDLE_ID="${BUNDLE_ID:-com.nyanako.tokenbar}"
APP_NAME=TokenBar
# Keep the bundled selftest separate without renaming the app.
OUT_DIR="${OUT_DIR:-dist}"
APP="$OUT_DIR/$APP_NAME.app"

if [[ -n "${SPARKLE_PUBLIC_KEY:-}" || -n "${SPARKLE_FEED_URL:-}" ]]; then
  : "${SPARKLE_PUBLIC_KEY:?required with SPARKLE_FEED_URL}"
  : "${SPARKLE_FEED_URL:?required with SPARKLE_PUBLIC_KEY}"
  python3 - <<'PY'
import base64, binascii, os
from urllib.parse import urlsplit

key = os.environ["SPARKLE_PUBLIC_KEY"]
try:
    raw = base64.b64decode(key, validate=True)
    if len(raw) != 32 or base64.b64encode(raw).decode() != key:
        raise ValueError
except (ValueError, binascii.Error):
    raise SystemExit("SPARKLE_PUBLIC_KEY must be a base64-encoded 32-byte Ed25519 public key")

url = os.environ["SPARKLE_FEED_URL"]
try:
    feed = urlsplit(url)
    if (feed.scheme != "https" or not feed.hostname or feed.username is not None
            or feed.port == 0 or "\\" in url or any(c.isspace() or not c.isprintable() for c in url)):
        raise ValueError
except ValueError:
    raise SystemExit("SPARKLE_FEED_URL must be an HTTPS URL without credentials")
PY
fi

echo "==> building release binaries"
make release

echo "==> assembling $APP ($VERSION, build $BUILD_NUMBER, $BUNDLE_ID)"
rm -rf "$APP"
mkdir -p "$OUT_DIR"
# Keep Spotlight from indexing local builds — otherwise every dist/ app
# shows up beside the installed one in search results.
touch "$OUT_DIR/.metadata_never_index"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

cp .build/release/TokenBar "$APP/Contents/MacOS/TokenBar"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
ditto .build/release/Sparkle.framework "$FRAMEWORK"
# TokenBar is not sandboxed. Remove Sparkle's unused services and their link
# from the embedded copy before signing, leaving SwiftPM's framework intact.
rm -rf "$FRAMEWORK/Versions/B/XPCServices" "$FRAMEWORK/XPCServices"
# SwiftPM resource bundle (animation frames, agent icons).
cp -R .build/release/TokenBar_TokenBar.bundle "$APP/Contents/Resources/"
# Localizations land in the *main* bundle for packaged runs. Bare `swift run`
# stages the same .lproj directories from the SwiftPM resource bundle before
# SwiftUI creates any views.
cp -R Sources/TokenBar/Resources/Localizations/*.lproj "$APP/Contents/Resources/"
cp assets/icon.icns "$APP/Contents/Resources/icon.icns"
cp LICENSE "$APP/Contents/Resources/LICENSE"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>TokenBar</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>CFBundleIconFile</key>
    <string>icon</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
        <string>zh-Hant</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <!-- Provider quota HTTPS can cross a VPN interface macOS treats as a
         local network. Conditional on purpose: not every VPN prompts, and
         the sentence does not claim the traffic stays on this machine. -->
    <key>NSLocalNetworkUsageDescription</key>
    <string>TokenBar connects to your providers to read quota information. When your VPN routes this traffic through a local network, macOS may ask for local network access.</string>
    <key>NSHumanReadableCopyright</key>
    <string>MIT License</string>
</dict>
</plist>
PLIST

if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
  plist="$APP/Contents/Info.plist"
  plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
  plutil -insert SUFeedURL -string "$SPARKLE_FEED_URL" "$plist"
  plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
  plutil -insert SUAutomaticallyUpdate -bool YES "$plist"
  plutil -insert SUEnableSystemProfiling -bool NO "$plist"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
  plutil -insert SURequireSignedFeed -bool YES "$plist"
  plutil -insert SURequireFeedBundleIdentifier -bool YES "$plist"
  plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$plist"
  plutil -insert SUAllowsPackageUpdates -bool NO "$plist"
fi

# SIGN_IDENTITY set (e.g. "Developer ID Application: … (TEAMID)"): sign for
# notarization (see codesign_app.sh). Unset: ad-hoc, which is what local builds
# and the release workflow's `build` job use; the release signs in `sign`.
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "==> codesign: $SIGN_IDENTITY"
  "$(dirname "$0")/codesign_app.sh" "$APP" "$SIGN_IDENTITY"
else
  echo "==> ad-hoc codesign"
  "$(dirname "$0")/codesign_app.sh" "$APP" -
fi

echo "==> done: $APP"

#!/bin/bash
# bash scripts/sparkle_appcast.sh <DMG> <BUILD> <VERSION> <owner/repo> [previous-appcast-path]
set +x
set -euo pipefail
export -n SPARKLE_PRIVATE_KEY
fail() { echo "error: $*" >&2; exit 1; }

[[ $# == 4 || $# == 5 ]] || fail "expected DMG, build, version, owner/repo and optional previous appcast"
DMG=$1
BUILD=$2
VERSION=$3
REPO=$4
[[ $BUILD =~ ^[1-9][0-9]*$ ]] || fail "invalid build number"
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $VERSION =~ ^0\.0\.0-dryrun\.[0-9]+$ ]] || fail "expected stable version or dry run"
[[ $REPO =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && ${REPO#*/} != . && ${REPO#*/} != .. ]] || fail "invalid repository"
[[ -f $DMG && ! -L $DMG && ${DMG##*/} == "TokenBar-$VERSION.dmg" ]] || fail "expected TokenBar-$VERSION.dmg"
[[ $DMG == /* ]] || DMG="$PWD/$DMG"
PREFIX="https://github.com/$REPO/releases/download/v$VERSION/"

# Reject invalid seeds before calling Sparkle: its base64 decode error can echo the input.
: "${SPARKLE_PRIVATE_KEY:?missing Sparkle private key}" "${SPARKLE_PUBLIC_KEY:?missing Sparkle public key}"
printf '%s' "$SPARKLE_PRIVATE_KEY" | swift -e '
import CryptoKit
import Foundation
let input = FileHandle.standardInput.readDataToEndOfFile()
guard let seed = Data(base64Encoded: input), seed.base64EncodedData() == input,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed),
      key.publicKey.rawRepresentation.base64EncodedString() == ProcessInfo.processInfo.environment["SPARKLE_PUBLIC_KEY"]
else { exit(1) }
' || fail "invalid Sparkle seed or mismatched public key"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/feed"
if [[ $# == 5 ]]; then
    [[ -f $5 ]] || fail "missing previous appcast"
    cp -- "$5" "$TMP/previous.xml"
fi
# Sparkle treats '-' as a key file if one exists in its working directory.
cd "$TMP"
curl -fsSL https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip -o sparkle.zip
echo 'a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628  sparkle.zip' | shasum -a 256 -c -
ditto -x -k sparkle.zip tools

verify() {
    printf '%s\n' "$SPARKLE_PRIVATE_KEY" | tools/bin/sign_update --ed-key-file - --verify "$@"
}

check_feed() {
    python3 -I - "$BUILD" "$VERSION" "$PREFIX" "$DMG" "$1" <<'PY'
import os
import re
import sys
import xml.etree.ElementTree as ET

build, version, prefix, dmg, phase = sys.argv[1:]
ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'

def require(condition, message):
    if not condition:
        sys.exit('error: ' + message)

def one(parent, tag):
    nodes = parent.findall(tag)
    require(len(nodes) == 1, 'expected exactly one ' + tag)
    return nodes[0]

def items(path):
    root = ET.parse(path).getroot()
    require(root.tag == 'rss', 'not an RSS feed')
    channel = one(root, 'channel')
    require(one(channel, ns + 'bundleIdentifier').text == 'com.nyanako.tokenbar', 'wrong feed bundle identifier')
    entries = {}
    for item in channel.findall('item'):
        number = one(item, ns + 'version').text or ''
        require(re.fullmatch('[1-9][0-9]*', number) and number not in entries, 'invalid or duplicate build')
        entries[number] = item
    require(entries, 'empty appcast')
    return entries

previous = items('previous.xml') if os.path.exists('previous.xml') else {}
for number, item in previous.items():
    require(int(number) < int(build), 'build must exceed every previous build')
    if '-' not in version:
        require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', one(item, ns + 'shortVersionString').text or ''), 'non-stable history')

if phase == 'generated':
    updates = items('feed/appcast.xml')
    require(build in updates, 'new build missing from appcast')
    current = updates.pop(build)
    require(updates.keys() == previous.keys(), 'appcast history changed')
    for number, item in previous.items():
        def canonical(node):
            return ET.canonicalize(ET.tostring(node), strip_text=True)
        require(canonical(updates[number]) == canonical(item), 'previous update changed')
    require(one(current, ns + 'shortVersionString').text == version, 'wrong release version')
    enclosure = one(current, 'enclosure')
    require(enclosure.get('url') == prefix + os.path.basename(dmg), 'wrong release URL')
    require(enclosure.get('length') == str(os.path.getsize(dmg)), 'wrong DMG size')
    signature = enclosure.get(ns + 'edSignature')
    require(signature, 'missing DMG signature')
    print(signature)
PY
}

if [[ $# == 5 ]]; then
    verify previous.xml
    check_feed previous
    cp previous.xml feed/appcast.xml
fi
cp "$DMG" feed/
printf '%s\n' "$SPARKLE_PRIVATE_KEY" | tools/bin/generate_appcast --ed-key-file - \
    --download-url-prefix "$PREFIX" --maximum-versions 0 --maximum-deltas 0 "$TMP/feed"
verify feed/appcast.xml
SIGNATURE=$(check_feed generated)
verify "$DMG" "$SIGNATURE"
mv feed/appcast.xml "${DMG%/*}/appcast.xml"

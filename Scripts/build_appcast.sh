#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin=.build/artifacts/sparkle/Sparkle/bin
account=local.notchhub.app
plist=dist/NotchHub.app/Contents/Info.plist
key=$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$plist")
[[ "$("$bin/generate_keys" --account "$account" -p)" == "$key" ]] || {
    echo 'Missing or mismatched NotchHub signing key in Keychain.' >&2
    exit 1
}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
release=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")
cp dist/NotchHub-macOS.dmg "$work/"
"$bin/generate_appcast" --account "$account" --download-url-prefix \
    "https://github.com/Lordtop4ik/notchhub/releases/download/v${release}/" "$work"
"$bin/sign_update" --account "$account" --verify "$work/appcast.xml"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist")
[[ "$(xmllint --xpath 'string(//item/*[local-name()="version"])' "$work/appcast.xml")" == "$version" ]]
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$work/appcast.xml")
"$bin/sign_update" --account "$account" --verify "$work/NotchHub-macOS.dmg" "$signature"
mv "$work/appcast.xml" dist/appcast.xml

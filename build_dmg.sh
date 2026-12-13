#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/NotchHub.app"
codesign --verify --deep --strict "$app"
release=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
volume="NotchHub $release Installer"
mount="/Volumes/$volume"
[[ ! -e "$mount" ]] || { echo "Eject $volume before building." >&2; exit 1; }
work=$(mktemp -d)
cleanup() {
    if [[ -n "${attached:-}" ]]; then diskutil eject "$mount" >/dev/null || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
swiftc -parse-as-library Sources/NotchHub/MidnightBackdrop.swift Scripts/DiskImageArtwork.swift -o "$work/artwork"
"$work/artwork" "$work/background.tiff"
hdiutil create -quiet -size 48m -fs HFS+ -volname "$volume" "$work/install.dmg"
hdiutil attach -quiet -noautoopen -nobrowse "$work/install.dmg"
attached=1
ditto "$app" "$mount/NotchHub.app"
ln -s /Applications "$mount/Applications"
mkdir "$mount/.background"
cp "$work/background.tiff" "$mount/.background/setup.tiff"
osascript - "$volume" <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            delay 1
            set w to container window
            set current view of w to icon view
            set toolbar visible of w to false
            delay 1
            set statusbar visible of w to false
            set bounds of w to {120, 100, 760, 532}
            set opts to icon view options of w
            set arrangement of opts to not arranged
            set icon size of opts to 104
            set text size of opts to 13
            set label position of opts to bottom
            set background picture of opts to file ".background:setup.tiff"
            set position of item "NotchHub.app" to {160, 225}
            set position of item "Applications" to {480, 225}
            delay 1
            set bounds of w to {120, 100, 760, 532}
            update without registering applications
            delay 1
            close
            delay 1
            open
            delay 1
            set bounds of container window to {120, 100, 760, 532}
            delay 1
            close
            delay 2
        end tell
    end tell
end run
APPLESCRIPT
test -s "$mount/.DS_Store"
diskutil eject "$mount" >/dev/null
attached=
hdiutil convert "$work/install.dmg" -format UDZO -o "$work/NotchHub.dmg" -quiet
hdiutil verify -quiet "$work/NotchHub.dmg"
mv "$work/NotchHub.dmg" dist/NotchHub-macOS.dmg

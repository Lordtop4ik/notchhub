#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="NotchHub"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_BUNDLE="${OUTPUT_DIR:-$ROOT_DIR/dist}/${APP_NAME}.app"

# Pin the local certificate outside the checkout. Never silently change a configured signer.
identity_file="$HOME/Library/Application Support/NotchHub/Signing/identity"
identity="${NOTCHHUB_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f "$identity_file" ]]; then
    identity=$(cat "$identity_file")
    [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "Invalid signing fingerprint in $identity_file" >&2; exit 1; }
fi

cd "$ROOT_DIR"
swift build -c release

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cp Resources/NowPlaying.js "$APP_BUNDLE/Contents/Resources/"
cp .build/checkouts/Sparkle/LICENSE "$APP_BUNDLE/Contents/Resources/Sparkle-LICENSE.txt"
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
ditto "$BUILD_DIR/Sparkle.framework" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath '@executable_path/../Frameworks' "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>NotchHub</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.notchhub.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NotchHub</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.8</string>
    <key>CFBundleVersion</key>
    <string>10</string>
    <key>SUFeedURL</key>
    <string>https://github.com/Lordtop4ik/notchhub/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>c2MR7peT+mFaTO7dM1CUxa9hmP8ic8Mv8pdai6UC04E=</string>
    <key>SURequireSignedFeed</key>
    <true/>
    <key>SUVerifyUpdateBeforeExtraction</key>
    <true/>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>86400</integer>
    <key>SUAllowsAutomaticUpdates</key>
    <false/>
    <key>SUAutomaticallyUpdate</key>
    <false/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>NotchHub shows download speed and progress in the notch while tracking is enabled.</string>
    <key>NSCameraUsageDescription</key>
    <string>NotchHub uses the camera for the Mirror widget inside the notch.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>NotchHub displays your upcoming events in the Calendar widget inside the notch.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>NotchHub displays your upcoming events in the Calendar widget inside the notch.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>NotchHub communicates with Music and Spotify to display and control media playback.</string>
</dict>
</plist>
EOF

python3 Scripts/telemetry_config.py "$APP_BUNDLE/Contents/Info.plist"
binary="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
uuid=$(dwarfdump --uuid "$binary" | awk '{print $2}')
[[ -n "$uuid" && "$uuid" == "$(dwarfdump --uuid "$BUILD_DIR/$APP_NAME.dSYM" | awk '{print $2}')" ]]
symbols="$ROOT_DIR/dist/symbols/$uuid/$APP_NAME.dSYM"
ditto "$BUILD_DIR/$APP_NAME.dSYM" "$symbols"
if [[ "${UPLOAD_SYMBOLS:-0}" == 1 ]]; then
    sentry-cli debug-files upload --wait "$symbols"
fi

if [[ -z "$identity" || "$identity" == "-" ]]; then
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    # Keep Sparkle's existing nested signatures intact.
    codesign --force --sign "$identity" "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Built: $APP_BUNDLE"

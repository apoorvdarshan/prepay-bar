#!/bin/zsh
# Builds Prepay Bar.app into build/ and signs it.
#   scripts/build-app.sh            build only
#   scripts/build-app.sh --install  also replace /Applications/Prepay Bar.app and open it
set -euo pipefail
cd "${0:A:h}/.."

VERSION="${APP_VERSION:-1.0.0}"
# macOS keeps showing an old icon in notifications until the build number changes.
BUILD="${APP_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP="build/Prepay Bar.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/PrepayBar"

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
# SwiftPM records the oldest supported system as the SDK too, which makes newer
# versions of macOS draw the app in their old style. Record the real SDK.
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace \
    -output build/PrepayBar "$BIN" 2>/dev/null
codesign --force --sign - build/PrepayBar
build/PrepayBar --render build/render
mv build/PrepayBar "$APP/Contents/MacOS/PrepayBar"
for size in 16 32 128 256 512; do
    cp "build/render/icon-$size.png" "build/AppIcon.iconset/icon_${size}x${size}.png"
    cp "build/render/icon-$((size * 2)).png" "build/AppIcon.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Prepay Bar</string>
    <key>CFBundleDisplayName</key><string>Prepay Bar</string>
    <key>CFBundleIdentifier</key><string>com.apoorvdarshan.prepaybar</string>
    <key>CFBundleExecutable</key><string>PrepayBar</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>MIT License. Not affiliated with Google.</string>
</dict></plist>
PLIST

# A stable identity keeps the Full Disk Access and Keychain permissions across
# rebuilds. An ad-hoc signature ("-") loses them every time.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application.*)"/\1/p' | head -1)}"
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -f 'Prepay Bar.app/Contents/MacOS/PrepayBar' || true
    sleep 1
    rm -rf "/Applications/Prepay Bar.app"
    ditto "$APP" "/Applications/Prepay Bar.app"
    open -g "/Applications/Prepay Bar.app"
fi

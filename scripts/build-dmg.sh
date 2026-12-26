#!/bin/zsh
# Builds the release DMG: a universal app signed with Developer ID, notarized and stapled.
#   scripts/build-dmg.sh OUTPUT_FOLDER
# Notarization needs NOTARY_PROFILE, or ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID. NOTARIZE=0 skips it.
set -euo pipefail
cd "${0:A:h}/.."
OUT="${1:?output folder}"
IDENTITY="${DEVELOPER_ID_APPLICATION:-Developer ID Application}"
TEAM='=anchor apple generic and certificate leaf[subject.OU] = "23RV7FYH36" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'

UNIVERSAL=1 SIGN_IDENTITY="$IDENTITY" scripts/build-app.sh
APP="build/Prepay Bar.app"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
DMG="$OUT/Prepay-Bar-$VERSION.dmg"
[[ ! -e "$DMG" ]] || { echo "Refusing to overwrite $DMG" >&2; exit 1; }
for arch in arm64 x86_64; do lipo "$APP/Contents/MacOS/PrepayBar" -verify_arch $arch; done
codesign --verify --strict -R "$TEAM" "$APP"

STAGE="$(mktemp -d "$OUT/stage.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Prepay Bar.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Prepay Bar" -srcfolder "$STAGE" -format UDZO "$DMG" >/dev/null
codesign --force --sign "$IDENTITY" --timestamp "$DMG"

if [[ "${NOTARIZE:-1}" == 1 ]]; then
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        auth=(--keychain-profile "$NOTARY_PROFILE")
    else
        auth=(--key "${ASC_KEY_PATH:?}" --key-id "${ASC_KEY_ID:?}" --issuer "${ASC_ISSUER_ID:?}")
    fi
    xcrun notarytool submit "$DMG" "${auth[@]}" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

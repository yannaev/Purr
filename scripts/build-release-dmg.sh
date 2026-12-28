#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DERIVED_DATA="/tmp/purr-dist-derived-data"
DIST_DIR="${REPO_ROOT}/dist"
STAGING_DIR="/tmp/purr-dmg-staging"
APP_NAME="Purr.app"
DMG_NAME="Purr-v${VERSION}-arm64.dmg"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"

export PATH="/opt/homebrew/bin:${PATH}"

if [[ ! -f "${REPO_ROOT}/third_party/prebuilt/lib/libtinyasr.a" ]]; then
    echo "==> Building libtinyasr.a first..."
    "${SCRIPT_DIR}/build-tinyasr.sh"
fi

# Auto-detect Developer ID Application certificate if SIGN_IDENTITY is not set.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 '"Developer ID Application:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "${DETECTED_ID}" ]]; then
        SIGN_IDENTITY="${DETECTED_ID}"
    else
        SIGN_IDENTITY="-"
    fi
fi

IS_DEVELOPER_ID=false
if [[ "${SIGN_IDENTITY}" == Developer\ ID\ Application:* ]]; then
    IS_DEVELOPER_ID=true
fi

echo "==> Regenerating App/Purr.xcodeproj..."
xcodegen generate --spec "${REPO_ROOT}/App/project.yml"

echo "==> Building Purr v${VERSION} (Release, arm64)..."
xcodebuild \
    -project "${REPO_ROOT}/App/Purr.xcodeproj" \
    -scheme Purr \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "${DERIVED_DATA}" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    DEVELOPMENT_TEAM="" \
    MARKETING_VERSION="${VERSION}" \
    build

APP_SRC="${DERIVED_DATA}/Build/Products/Release/${APP_NAME}"
if [[ ! -d "${APP_SRC}" ]]; then
    echo "error: built app not found at ${APP_SRC}" >&2
    exit 1
fi

echo "==> Preparing DMG staging directory..."
rm -rf "${STAGING_DIR}"
mkdir -p "${STAGING_DIR}" "${DIST_DIR}"
cp -R "${APP_SRC}" "${STAGING_DIR}/${APP_NAME}"

echo "==> Signing ${APP_NAME} with identity '${SIGN_IDENTITY}'..."
if [[ "${IS_DEVELOPER_ID}" == true ]]; then
    codesign --force --deep --options runtime --timestamp \
        --sign "${SIGN_IDENTITY}" \
        --entitlements "${REPO_ROOT}/App/Resources/Purr.entitlements" \
        "${STAGING_DIR}/${APP_NAME}"
else
    codesign --force --deep --sign "${SIGN_IDENTITY}" \
        --entitlements "${REPO_ROOT}/App/Resources/Purr.entitlements" \
        "${STAGING_DIR}/${APP_NAME}"
fi
codesign --verify --deep --strict --verbose=2 "${STAGING_DIR}/${APP_NAME}"

ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Creating ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create \
    -volname "Purr ${VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

if [[ "${IS_DEVELOPER_ID}" == true ]]; then
    echo "==> Signing ${DMG_NAME} with Developer ID..."
    codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"
fi

# Optional Apple Notarization + Stapling when NOTARY_PROFILE is provided (or default 'purr-notary' exists).
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
if [[ "${IS_DEVELOPER_ID}" == true && -n "${NOTARY_PROFILE}" ]]; then
    echo "==> Submitting ${DMG_NAME} to Apple Notary Service (profile: ${NOTARY_PROFILE})..."
    xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait

    echo "==> Stapling notarization ticket to ${DMG_NAME}..."
    xcrun stapler staple "${DMG_PATH}"
    xcrun stapler validate "${DMG_PATH}"
    spctl -a -t open --context context:primary-signature -v "${DMG_PATH}"
fi

echo "==> Computing SHA-256 checksum..."
(
    cd "${DIST_DIR}"
    shasum -a 256 "${DMG_NAME}" > "SHA256SUMS.txt"
)

rm -rf "${STAGING_DIR}"
echo "==> Release artifact ready:"
ls -lh "${DMG_PATH}" "${DIST_DIR}/SHA256SUMS.txt"
cat "${DIST_DIR}/SHA256SUMS.txt"

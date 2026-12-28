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

# Re-sign ad-hoc cleanly for public GitHub distribution (unless Developer ID is provided via SIGN_IDENTITY).
SIGN_ID="${SIGN_IDENTITY:--}"
echo "==> Signing ${APP_NAME} with identity '${SIGN_ID}'..."
codesign --force --deep --sign "${SIGN_ID}" \
    --entitlements "${REPO_ROOT}/App/Resources/Purr.entitlements" \
    "${STAGING_DIR}/${APP_NAME}"
codesign --verify --deep --strict "${STAGING_DIR}/${APP_NAME}"

ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Creating ${DMG_PATH}..."
rm -f "${DMG_PATH}"
hdiutil create \
    -volname "Purr ${VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

echo "==> Computing SHA-256 checksum..."
(
    cd "${DIST_DIR}"
    shasum -a 256 "${DMG_NAME}" > "SHA256SUMS.txt"
)

rm -rf "${STAGING_DIR}"
echo "==> Release artifact ready:"
ls -lh "${DMG_PATH}" "${DIST_DIR}/SHA256SUMS.txt"
cat "${DIST_DIR}/SHA256SUMS.txt"

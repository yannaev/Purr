#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DERIVED_DATA="/tmp/purr-release-derived-data"
APP_SRC="${DERIVED_DATA}/Build/Products/Release/Purr.app"
APP_DST="/Applications/Purr.app"

export PATH="/opt/homebrew/bin:${PATH}"

if [[ ! -f "${REPO_ROOT}/third_party/prebuilt/lib/libtinyasr.a" ]]; then
    echo "==> Building libtinyasr.a first..."
    "${SCRIPT_DIR}/build-tinyasr.sh"
fi

echo "==> Regenerating App/Purr.xcodeproj..."
xcodegen generate --spec "${REPO_ROOT}/App/project.yml"

echo "==> Building Purr (Release, arm64)..."
xcodebuild \
    -project "${REPO_ROOT}/App/Purr.xcodeproj" \
    -scheme Purr \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "${DERIVED_DATA}" \
    build

echo "==> Stopping any running Purr instance..."
pkill -x Purr 2>/dev/null || true

echo "==> Installing to ${APP_DST}..."
rm -rf "${APP_DST}"
cp -R "${APP_SRC}" "${APP_DST}"

echo "==> Installed ${APP_DST}. Launching..."
open "${APP_DST}"

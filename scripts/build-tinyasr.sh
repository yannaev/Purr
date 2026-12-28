#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PIN_FILE="${SCRIPT_DIR}/tinyasr.pin"
TINYASR_COMMIT="$(tr -d '[:space:]' < "${PIN_FILE}")"
TINYASR_DIR="${REPO_ROOT}/third_party/tinyasr"
PREBUILT_DIR="${REPO_ROOT}/third_party/prebuilt"
CTINYASR_INCLUDE_DIR="${REPO_ROOT}/Packages/PurrCore/Sources/CTinyASR/include"

export PATH="/opt/homebrew/bin:${HOME}/.cargo/bin:${PATH}"

if ! command -v cargo >/dev/null 2>&1; then
    echo "error: cargo not found. Install Rust via 'brew install rust' or rustup." >&2
    exit 1
fi

if [[ ! -d "${TINYASR_DIR}/.git" ]]; then
    echo "==> Cloning dkaraush/tinyasr into ${TINYASR_DIR}..."
    mkdir -p "$(dirname "${TINYASR_DIR}")"
    git clone https://github.com/dkaraush/tinyasr.git "${TINYASR_DIR}"
fi

CURRENT_COMMIT="$(git -C "${TINYASR_DIR}" rev-parse HEAD)"
if [[ "${CURRENT_COMMIT}" != "${TINYASR_COMMIT}" ]]; then
    echo "==> Checking out pinned TinyASR commit ${TINYASR_COMMIT}..."
    git -C "${TINYASR_DIR}" fetch origin
    git -C "${TINYASR_DIR}" checkout "${TINYASR_COMMIT}"
fi

echo "==> Building libtinyasr.a (release, features=c-api) for Apple Silicon..."
(
    cd "${TINYASR_DIR}"
    MACOSX_DEPLOYMENT_TARGET=14.0 RUSTFLAGS="-C target-cpu=apple-m1" cargo build --release --features c-api
)

LIB_SRC="${TINYASR_DIR}/target/release/libtinyasr.a"
HEADER_SRC="${TINYASR_DIR}/include/tinyasr.h"
LID_HEADER_SRC="${TINYASR_DIR}/include/tinylid.h"

if [[ ! -f "${LIB_SRC}" ]]; then
    echo "error: expected static library not found at ${LIB_SRC}" >&2
    exit 1
fi

mkdir -p "${PREBUILT_DIR}/lib" "${PREBUILT_DIR}/include" "${CTINYASR_INCLUDE_DIR}"
cp "${LIB_SRC}" "${PREBUILT_DIR}/lib/libtinyasr.a"
cp "${HEADER_SRC}" "${PREBUILT_DIR}/include/tinyasr.h"
cp "${HEADER_SRC}" "${CTINYASR_INCLUDE_DIR}/tinyasr.h"
if [[ -f "${LID_HEADER_SRC}" ]]; then
    cp "${LID_HEADER_SRC}" "${PREBUILT_DIR}/include/tinylid.h"
    cp "${LID_HEADER_SRC}" "${CTINYASR_INCLUDE_DIR}/tinylid.h"
fi

echo "==> Built libtinyasr.a successfully:"
ls -lh "${PREBUILT_DIR}/lib/libtinyasr.a"
lipo -info "${PREBUILT_DIR}/lib/libtinyasr.a"

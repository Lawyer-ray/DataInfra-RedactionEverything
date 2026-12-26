#!/usr/bin/env bash
# Fetch the pinned PDFium macOS arm64 binary release into vendor/ (local-only, ~8 MB).
# Re-run with --force to replace an existing vendor/ tree.
set -euo pipefail

PDFIUM_RELEASE="chromium/8206"
PDFIUM_URL="https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8206/pdfium-mac-arm64.tgz"
PDFIUM_SHA256="ff8b91a67548f723170700a4b6ca68d4facf40c12996b503f33b7a8b440fbc45"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="${SCRIPT_DIR}/ThirdParty/pdfium"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  echo "Usage: $0 [--force]"
  echo "Downloads ${PDFIUM_RELEASE} into ${VENDOR_DIR} (local-only; do not commit)."
  exit 0
fi

if [[ -f "${VENDOR_DIR}/VERSION" && -f "${VENDOR_DIR}/lib/libpdfium.dylib" && "${1:-}" != "--force" ]]; then
  echo "vendor/ already present: $(tr '\n' ' ' < "${VENDOR_DIR}/VERSION")"
  echo "Pass --force to re-download."
  exit 0
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "${TMP_DIR}"; }
trap cleanup EXIT

echo "Downloading PDFium ${PDFIUM_RELEASE} from ${PDFIUM_URL}"
curl -fL --retry 3 --retry-delay 2 -o "${TMP_DIR}/pdfium.tgz" "${PDFIUM_URL}"

ACTUAL_SHA256="$(shasum -a 256 "${TMP_DIR}/pdfium.tgz" | awk '{print $1}')"
if [[ "${ACTUAL_SHA256}" != "${PDFIUM_SHA256}" ]]; then
  echo "ERROR: sha256 mismatch for ${PDFIUM_URL}" >&2
  echo "  expected: ${PDFIUM_SHA256}" >&2
  echo "  actual:   ${ACTUAL_SHA256}" >&2
  exit 1
fi

rm -rf "${VENDOR_DIR}"
mkdir -p "${VENDOR_DIR}"
tar xzf "${TMP_DIR}/pdfium.tgz" -C "${VENDOR_DIR}"

echo "PDFium ${PDFIUM_RELEASE} unpacked into ${VENDOR_DIR}"
echo "sha256: ${ACTUAL_SHA256}"
echo "version: $(tr '\n' ' ' < "${VENDOR_DIR}/VERSION")"
echo "license: ${VENDOR_DIR}/LICENSE (+ ${VENDOR_DIR}/licenses/)"

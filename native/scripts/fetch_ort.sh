#!/usr/bin/env bash
# Fetch ONNX Runtime 1.32.0 macOS arm64 (MIT) into native/ThirdParty/ort/.
set -euo pipefail
ORT_VERSION="1.32.0"
ORT_SHA256="8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043"
ORT_URL="https://github.com/microsoft/onnxruntime/releases/download/v${ORT_VERSION}/onnxruntime-osx-arm64-${ORT_VERSION}.tgz"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${SCRIPT_DIR}/ThirdParty/ort"
if [[ -f "${DEST}/lib/libonnxruntime.dylib" && -f "${DEST}/lib/libonnxruntime.1.dylib" &&
      -f "${DEST}/include/onnxruntime_ep_c_api.h" && -f "${DEST}/include/onnxruntime_error_code.h" && "${1:-}" != "--force" ]]; then
  echo "ThirdParty/ort already present"; exit 0
fi
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
curl -fL --retry 3 -o "$TMP/ort.tgz" "$ORT_URL"
printf '%s  %s\n' "$ORT_SHA256" "$TMP/ort.tgz" | shasum -a 256 -c -
tar xzf "$TMP/ort.tgz" -C "$TMP"
mkdir -p "$DEST/include" "$DEST/lib"
cp "$TMP"/onnxruntime-osx-arm64-*/include/onnxruntime_{c_api,ep_c_api,error_code}.h "$DEST/include/"
cp "$TMP/onnxruntime-osx-arm64-${ORT_VERSION}/lib/libonnxruntime.${ORT_VERSION}.dylib" "$DEST/lib/libonnxruntime.1.dylib"
ln -sf "libonnxruntime.1.dylib" "$DEST/lib/libonnxruntime.dylib"
cp "$TMP"/onnxruntime-osx-arm64-*/LICENSE "$TMP"/onnxruntime-osx-arm64-*/ThirdPartyNotices.txt "$DEST/" 2>/dev/null || true
echo "ONNX Runtime ${ORT_VERSION} -> ${DEST}"

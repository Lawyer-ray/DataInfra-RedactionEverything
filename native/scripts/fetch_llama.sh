#!/usr/bin/env bash
# Fetch + build llama.cpp static libraries (no OpenMP -> zero Homebrew runtime deps)
# into native/ThirdParty/llama/{include,lib}. Pinned to tag v1.2.0.
# Usage: bash native/scripts/fetch_llama.sh [--force]
set -euo pipefail
LLAMA_TAG="v1.2.0"
LLAMA_REPO="https://github.com/ggml-org/llama.cpp"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${SCRIPT_DIR}/ThirdParty/llama"
SRC="${LLAMA_SRC:-${DEST}/src-${LLAMA_TAG}}"
BUILD="${LLAMA_BUILD_DIR:-${DEST}/build-${LLAMA_TAG}}"

copy_licenses() {
  local dir="$DEST/licenses"
  mkdir -p "$dir"
  cp "$SRC/LICENSE" "$DEST/"
  cp "$SRC/vendor/wuffs/LICENSE" "$dir/LICENSE-wuffs"
  cp "$SRC/vendor/hash/xxhash/LICENSE" "$dir/LICENSE-xxhash"
  cp "$SRC/vendor/hash/sha256/LICENSE" "$dir/LICENSE-sha256"
  cp "$SRC/vendor/hash/rotate-bits/LICENSE.md" "$dir/LICENSE-rotate-bits.md"
  cp "$SRC/licenses/LICENSE-jsonhpp" "$dir/"
}

if [[ -f "${DEST}/lib/libllama.a" && "${1:-}" != "--force" ]]; then
  if [[ ! -f "$DEST/LICENSE" || ! -d "$DEST/licenses" ]]; then
    if [[ -f "$SRC/LICENSE" ]]; then
      copy_licenses
    else
      echo "Missing llama.cpp notices. Point LLAMA_SRC to the matching v1.2.0 source tree." >&2
      exit 1
    fi
  fi
  echo "ThirdParty/llama already present (pass --force to rebuild)"; exit 0
fi
if [[ ! -f "${SRC}/include/llama.h" ]]; then
  mkdir -p "${DEST}"
  git clone --depth 1 --branch "${LLAMA_TAG}" "${LLAMA_REPO}" "${SRC}"
fi
cmake -S "${SRC}" -B "${BUILD}" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 -DGGML_METAL=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_APP=OFF
cmake --build "${BUILD}" -j "$(sysctl -n hw.logicalcpu)"
mkdir -p "${DEST}/include" "${DEST}/lib"
copy_licenses
cp "${SRC}/include/llama.h" "${DEST}/include/"
cp "${SRC}"/ggml/include/ggml*.h "${SRC}"/ggml/include/gguf.h "${DEST}/include/"
cp "${BUILD}/src/libllama.a" "${BUILD}/ggml/src/libggml.a" "${BUILD}/ggml/src/libggml-base.a" \
   "${BUILD}/ggml/src/libggml-cpu.a" "${BUILD}/ggml/src/ggml-metal/libggml-metal.a" \
   "${BUILD}/ggml/src/ggml-blas/libggml-blas.a" "${BUILD}/vendor/hash/libvendor-hash.a" \
   "${BUILD}/vendor/wuffs/libvendor-wuffs.a" "${DEST}/lib/"
echo "llama.cpp static libs -> ${DEST}/lib"

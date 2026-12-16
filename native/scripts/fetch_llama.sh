#!/usr/bin/env bash
# Fetch + build llama.cpp static libraries (no OpenMP -> zero Homebrew runtime deps)
# into native/ThirdParty/llama/{include,lib}. Pinned to tag v1.2.0.
# Usage: bash native/scripts/fetch_llama.sh [--force]
set -euo pipefail
LLAMA_TAG="v1.2.0"
LLAMA_REPO="https://github.com/ggml-org/llama.cpp"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${SCRIPT_DIR}/ThirdParty/llama"
SRC="${LLAMA_SRC:-/tmp/llama.cpp}"
BUILD="${LLAMA_BUILD_DIR:-/tmp/llama_build_noomp}"

if [[ -f "${DEST}/lib/libllama.a" && "${1:-}" != "--force" ]]; then
  echo "ThirdParty/llama already present (pass --force to rebuild)"; exit 0
fi
if [[ ! -f "${SRC}/include/llama.h" ]]; then
  rm -rf "${SRC}"
  git clone --depth 1 --branch "${LLAMA_TAG}" "${LLAMA_REPO}" "${SRC}"
fi
cmake -S "${SRC}" -B "${BUILD}" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON -DGGML_NATIVE=ON -DGGML_OPENMP=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_APP=OFF
cmake --build "${BUILD}" -j "$(sysctl -n hw.logicalcpu)"
mkdir -p "${DEST}/include" "${DEST}/lib"
cp "${SRC}/include/llama.h" "${DEST}/include/"
cp "${SRC}"/ggml/include/ggml*.h "${SRC}"/ggml/include/gguf.h "${DEST}/include/"
cp "${BUILD}/src/libllama.a" "${BUILD}/ggml/src/libggml.a" "${BUILD}/ggml/src/libggml-base.a" \
   "${BUILD}/ggml/src/libggml-cpu.a" "${BUILD}/ggml/src/ggml-metal/libggml-metal.a" \
   "${BUILD}/ggml/src/ggml-blas/libggml-blas.a" "${BUILD}/vendor/hash/libvendor-hash.a" \
   "${BUILD}/vendor/wuffs/libvendor-wuffs.a" "${DEST}/lib/"
echo "llama.cpp static libs -> ${DEST}/lib"

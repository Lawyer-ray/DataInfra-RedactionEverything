#!/bin/bash
# SPIKE 3 build: static llama.cpp/ggml libs + in-process NER binary.
# Run from repo root:  bash native/spikes/llm/build.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
LLAMA_SRC="${LLAMA_SRC:-/tmp/llama.cpp}"
SPIKE_DIR="$REPO_ROOT/native/spikes/llm"
BUILD_DIR="$SPIKE_DIR/build"

cmake -S "$LLAMA_SRC" -B "$BUILD_DIR" \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL=ON \
  -DGGML_NATIVE=ON \
  -DLLAMA_BUILD_TESTS=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF \
  -DLLAMA_BUILD_TOOLS=OFF \
  -DLLAMA_BUILD_COMMON=OFF \
  -DLLAMA_BUILD_APP=OFF

cmake --build "$BUILD_DIR" -j 8

# libggml-cpu is compiled with -Xclang -fopenmp; Homebrew libomp provides the runtime.
LIBOMP_PREFIX="$(brew --prefix libomp 2>/dev/null || echo /opt/homebrew/opt/libomp)"

clang++ -O2 -std=c++17 \
  -I"$LLAMA_SRC/include" -I"$LLAMA_SRC/ggml/include" \
  "$SPIKE_DIR/has_ner.cpp" \
  "$BUILD_DIR/src/libllama.a" \
  "$BUILD_DIR/ggml/src/libggml.a" \
  "$BUILD_DIR/ggml/src/libggml-base.a" \
  "$BUILD_DIR/ggml/src/libggml-cpu.a" \
  "$BUILD_DIR/ggml/src/ggml-metal/libggml-metal.a" \
  "$BUILD_DIR/ggml/src/ggml-blas/libggml-blas.a" \
  "$BUILD_DIR/vendor/hash/libvendor-hash.a" \
  "$BUILD_DIR/vendor/wuffs/libvendor-wuffs.a" \
  -L"$LIBOMP_PREFIX/lib" -lomp \
  -framework Accelerate -framework Metal -framework MetalKit \
  -framework Foundation -framework CoreGraphics \
  -o "$BUILD_DIR/has_ner"

echo "built $BUILD_DIR/has_ner"

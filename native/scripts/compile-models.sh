#!/usr/bin/env bash
# Compile Core ML .mlpackage models into .mlmodelc bundles for runtime loading.
# Usage: bash native/scripts/compile-models.sh
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${SCRIPT_DIR}/models/vision"
DST="${SCRIPT_DIR}/models/vision/compiled"
mkdir -p "${DST}"
for pkg in "${SRC}"/*.mlpackage; do
  [[ -d "$pkg" ]] || continue
  name="$(basename "$pkg" .mlpackage)"
  out="${DST}/${name}.mlmodelc"
  if [[ -d "${out}" && "${out}" -nt "${pkg}/Manifest.json" ]]; then
    echo "up to date: ${name}"
    continue
  fi
  rm -rf "${out}"
  xcrun coremlcompiler compile "$pkg" "${DST}" >/dev/null
  echo "compiled: ${name}"
done
ls -d "${DST}"/*.mlmodelc

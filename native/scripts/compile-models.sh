#!/usr/bin/env bash
# Compile Core ML .mlpackage models into .mlmodelc bundles for runtime loading.
# Usage: bash native/scripts/compile-models.sh [source-directory] [output-directory]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-${SCRIPT_DIR}/models/vision}"
DST="${2:-${SRC}/compiled}"
mkdir -p "${DST}"
for pkg in "${SRC}"/*.mlpackage; do
  [[ -d "$pkg" ]] || continue
  name="$(basename "$pkg" .mlpackage)"
  out="${DST}/${name}.mlmodelc"
  if [[ -d "${out}" && "${out}" -nt "${pkg}/Manifest.json" ]]; then
    echo "up to date: ${name}"
    continue
  fi
  if [[ -e "$out" ]]; then
    echo "Keeping existing $out. Choose an unused destination directory." >&2
    exit 1
  fi
  if xcrun --find coremlcompiler >/dev/null 2>&1; then
    xcrun coremlcompiler compile "$pkg" "$DST" >/dev/null
  else
    # The standalone Command Line Tools include CoreML, but not coremlcompiler.
    swift - "$pkg" "$out" <<'SWIFT'
import CoreML
import Foundation
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2])
let compiled = try MLModel.compileModel(at: source)
try FileManager.default.copyItem(at: compiled, to: destination)
SWIFT
  fi
  echo "compiled: ${name}"
done
ls -d "${DST}"/*.mlmodelc

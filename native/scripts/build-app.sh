#!/usr/bin/env bash
# Build RedactionEverything.app (ad-hoc signed, local distribution) from the SwiftPM package.
# Usage: bash native/scripts/build-app.sh [--debug] [--with-models]
# Output: native/build/RedactionEverything.app (release build by default for smooth UI)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="release"
WITH_MODELS=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="debug" ;;
    --release) CONFIG="release" ;;
    --with-models) WITH_MODELS=1 ;;
  esac
done

# 1. Fetch third-party binaries if missing
[[ -f "${SCRIPT_DIR}/ThirdParty/pdfium/lib/libpdfium.dylib" ]] || bash "${SCRIPT_DIR}/scripts/fetch_pdfium.sh"
[[ -f "${SCRIPT_DIR}/ThirdParty/ort/lib/libonnxruntime.dylib" ]] || bash "${SCRIPT_DIR}/scripts/fetch_ort.sh"
[[ -f "${SCRIPT_DIR}/ThirdParty/llama/lib/libllama.a" ]] || bash "${SCRIPT_DIR}/scripts/fetch_llama.sh"

# 2. Build
cd "${SCRIPT_DIR}"
swift build -c "${CONFIG}" --product RedactionApp

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"
APP="${SCRIPT_DIR}/build/RedactionEverything.app"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Frameworks"

cp "${BIN_DIR}/RedactionApp" "${APP}/Contents/MacOS/RedactionApp"
cp "${SCRIPT_DIR}/ThirdParty/pdfium/lib/libpdfium.dylib" "${APP}/Contents/Frameworks/"
cp "${SCRIPT_DIR}/ThirdParty/ort/lib/libonnxruntime.dylib" "${APP}/Contents/Frameworks/"
cp "${SCRIPT_DIR}/AppIcon.icns" "${APP}/Contents/Resources/AppIcon.icns" 2>/dev/null || true
cp "${SCRIPT_DIR}/ThirdParty/pdfium/LICENSE" "${APP}/Contents/Resources/PDFIUM-LICENSE"
cp -R "${SCRIPT_DIR}/ThirdParty/pdfium/licenses" "${APP}/Contents/Resources/pdfium-licenses"
cp "${SCRIPT_DIR}/ThirdParty/ort/LICENSE" "${APP}/Contents/Resources/ONNXRUNTIME-LICENSE" 2>/dev/null || true

# SwiftPM resource bundle (type_registry.json)
for b in "${BIN_DIR}"/*.bundle; do
  [[ -e "$b" ]] && cp -R "$b" "${APP}/Contents/Resources/"
done

# llama.cpp license (MIT) — always bundle notices
if [[ -f "${SCRIPT_DIR}/../third_party_licenses/llama.cpp.LICENSE" ]]; then cp "${SCRIPT_DIR}/../third_party_licenses/llama.cpp.LICENSE" "${APP}/Contents/Resources/" 2>/dev/null || true; fi
[[ -f /tmp/llama.cpp/LICENSE ]] && cp /tmp/llama.cpp/LICENSE "${APP}/Contents/Resources/LLAMA-CPP-LICENSE" 2>/dev/null || true

# Models: only copy when explicitly requested (weights are large, .gitignored)
# Always bundle the compiled Core ML vision models (~33MB) — App resolves them via
# Resources/models/vision/compiled first, then repo-relative fallback.
if [[ -d "${SCRIPT_DIR}/models/vision/compiled" ]]; then
  mkdir -p "${APP}/Contents/Resources/models/vision/compiled"
  cp -R "${SCRIPT_DIR}/models/vision/compiled/"*.mlmodelc "${APP}/Contents/Resources/models/vision/compiled/"
  cp "${SCRIPT_DIR}/models/vision/yoloworld_prompts.json" "${APP}/Contents/Resources/models/vision/" 2>/dev/null || true
fi
if [[ "${WITH_MODELS}" == "1" ]]; then
  mkdir -p "${APP}/Contents/Resources/models/has" "${APP}/Contents/Resources/models/vision/pp_doclayoutv3"
  cp "${SCRIPT_DIR}/../backend/models/has/has_4.0_0.6B.Q8_0.gguf" "${APP}/Contents/Resources/models/has/"
  cp "${SCRIPT_DIR}/../backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx" "${APP}/Contents/Resources/models/vision/pp_doclayoutv3/"
  cp "${SCRIPT_DIR}/../backend/models/vision/pp_doclayoutv3/PP-DocLayoutV3.onnx.data" "${APP}/Contents/Resources/models/vision/pp_doclayoutv3/"
fi

cat > "${APP}/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>RedactionEverything</string>
  <key>CFBundleDisplayName</key><string>RedactionEverything</string>
  <key>CFBundleIdentifier</key><string>com.datainfra.redactioneverything</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleExecutable</key><string>RedactionApp</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
</dict>
</plist>
PLIST

# 3. Fix rpaths for the Frameworks folder, then ad-hoc sign
install_name_tool -add_rpath "@executable_path/../Frameworks" "${APP}/Contents/MacOS/RedactionApp" 2>/dev/null || true
codesign --force --deep --sign - "${APP}" 2>&1 | tail -2

echo "built ${APP}"
ls -la "${APP}/Contents/MacOS/RedactionApp"

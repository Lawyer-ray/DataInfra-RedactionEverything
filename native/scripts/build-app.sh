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
bash "${SCRIPT_DIR}/scripts/fetch_ort.sh"
bash "${SCRIPT_DIR}/scripts/fetch_llama.sh"

# 2. Build
cd "${SCRIPT_DIR}"
swift build -c "${CONFIG}" --product RedactionApp

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"
APP="${APP_OUTPUT:-${SCRIPT_DIR}/build/RedactionEverything.app}"
if [[ -e "${APP}" ]]; then
  echo "Keeping existing app. Set APP_OUTPUT to an unused .app path." >&2
  exit 1
fi
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources" "${APP}/Contents/Frameworks"

cp "${BIN_DIR}/RedactionApp" "${APP}/Contents/MacOS/RedactionApp"
cp "${SCRIPT_DIR}/ThirdParty/pdfium/lib/libpdfium.dylib" "${APP}/Contents/Frameworks/"
cp -L "${SCRIPT_DIR}/ThirdParty/ort/lib/libonnxruntime.1.dylib" "${APP}/Contents/Frameworks/"
cp "${SCRIPT_DIR}/../LICENSE" "${APP}/Contents/Resources/RedactionEverything-LICENSE"
cp "${SCRIPT_DIR}/ThirdParty/ort/ThirdPartyNotices.txt" "${APP}/Contents/Resources/ONNXRUNTIME-NOTICES.txt"
cp "${SCRIPT_DIR}/AppIcon.icns" "${APP}/Contents/Resources/AppIcon.icns" 2>/dev/null || true
cp "${SCRIPT_DIR}/ThirdParty/pdfium/LICENSE" "${APP}/Contents/Resources/PDFIUM-LICENSE"
cp -R "${SCRIPT_DIR}/ThirdParty/pdfium/licenses" "${APP}/Contents/Resources/pdfium-licenses"
cp "${SCRIPT_DIR}/ThirdParty/ort/LICENSE" "${APP}/Contents/Resources/ONNXRUNTIME-LICENSE"

# Resolve the registry from the signed bundle even when the build tree is absent.
cp "${BIN_DIR}/RedactionEverything_RedactionCore.bundle/type_registry.json" "${APP}/Contents/Resources/"
cp "${SCRIPT_DIR}/ThirdParty/llama/LICENSE" "${APP}/Contents/Resources/LLAMA-CPP-LICENSE"
cp -R "${SCRIPT_DIR}/ThirdParty/llama/licenses" "${APP}/Contents/Resources/llama-licenses"
cp "${SCRIPT_DIR}/MODEL-SOURCES.md" "${APP}/Contents/Resources/"

# Models: only copy when explicitly requested (weights are large, .gitignored)
# The standard document workflow uses orientation and signature. YOLOWorld is optional.
shopt -s nullglob
COMPILED=("${SCRIPT_DIR}/models/vision/compiled/"*.mlmodelc)
if (( ${#COMPILED[@]} )); then
  mkdir -p "${APP}/Contents/Resources/models/vision/compiled"
  cp -R "${COMPILED[@]}" "${APP}/Contents/Resources/models/vision/compiled/"
  cp "${SCRIPT_DIR}/models/vision/yoloworld_prompts.json" "${APP}/Contents/Resources/models/vision/" 2>/dev/null || true
fi
if [[ "${WITH_MODELS}" == "1" ]]; then
  mkdir -p "${APP}/Contents/Resources/models/has" "${APP}/Contents/Resources/models/vision/pp_doclayoutv3"
  NER_DIR="${SCRIPT_DIR}/../backend/models/has"
  NER="${NER_DIR}/has_4.0_0.6B.Q8_0.gguf"
  [[ -f "$NER" ]] || NER="${NER_DIR}/has_4.0_0.6B_q4.gguf"
  cp "$NER" "${APP}/Contents/Resources/models/has/"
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
EXE="${APP}/Contents/MacOS/RedactionApp"
# Remove SwiftPM search paths so the app cannot accidentally load development libraries.
while IFS= read -r path; do
  install_name_tool -delete_rpath "$path" "$EXE"
done < <(otool -l "$EXE" | awk '/cmd LC_RPATH/ { getline; getline; sub(/^ *path /, ""); sub(/ \(offset .*/, ""); if (/ThirdParty\/|^\/Library\/Developer\/|^\/Applications\/Xcode/) print }')
install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXE"
codesign --force --deep --sign - "${APP}"
codesign --verify --strict --deep "${APP}"

echo "built ${APP}"
ls -la "${APP}/Contents/MacOS/RedactionApp"

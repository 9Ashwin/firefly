#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Firefly"
APP_BUNDLE="/Applications/${APP_NAME}.app"
BUNDLE_ID="dev.ashwin.firefly"
VERSION="0.2.4"
ICON_SRC="${ROOT_DIR}/assets/app-icon.png"

echo "==> Building ${APP_NAME} (release)..."
cd "${ROOT_DIR}"
swift build -c release --product "${APP_NAME}"
BIN_DIR="$(swift build -c release --product "${APP_NAME}" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Stopping existing ${APP_NAME} (if running)..."
pkill -x "${APP_NAME}" 2>/dev/null || true
sleep 0.3

echo "==> Installing bundle to ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

ICON_PLIST_ENTRY=""
if [[ -f "${ICON_SRC}" ]]; then
  echo "==> Generating AppIcon.icns from assets/app-icon.png..."
  TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "${TMP_ICONSET}"
  sips -z 16 16     "${ICON_SRC}" --out "${TMP_ICONSET}/icon_16x16.png"      >/dev/null
  sips -z 32 32     "${ICON_SRC}" --out "${TMP_ICONSET}/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "${ICON_SRC}" --out "${TMP_ICONSET}/icon_32x32.png"      >/dev/null
  sips -z 64 64     "${ICON_SRC}" --out "${TMP_ICONSET}/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "${ICON_SRC}" --out "${TMP_ICONSET}/icon_128x128.png"    >/dev/null
  sips -z 256 256   "${ICON_SRC}" --out "${TMP_ICONSET}/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "${ICON_SRC}" --out "${TMP_ICONSET}/icon_256x256.png"    >/dev/null
  sips -z 512 512   "${ICON_SRC}" --out "${TMP_ICONSET}/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "${ICON_SRC}" --out "${TMP_ICONSET}/icon_512x512.png"    >/dev/null
  sips -z 1024 1024 "${ICON_SRC}" --out "${TMP_ICONSET}/icon_512x512@2x.png" >/dev/null
  iconutil -c icns "${TMP_ICONSET}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
  rm -rf "$(dirname "${TMP_ICONSET}")"
  ICON_PLIST_ENTRY=$'  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>'
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
${ICON_PLIST_ENTRY}
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "==> Launching ${APP_BUNDLE}..."
open "${APP_BUNDLE}"
echo "Done! ${APP_NAME} is now running in the macOS menu bar."

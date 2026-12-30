#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="WorkDeck"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
INSTALL_PATH="/Applications/$APP_NAME.app"
PTC_RES="$ROOT_DIR/Resources/printtocloud"
APP_VERSION="${WORKDECK_VERSION:-$(cat "$ROOT_DIR/VERSION" 2>/dev/null | tr -d '[:space:]' || echo "1.0.0")}"
BUILD_NUMBER="${WORKDECK_BUILD:-$(date +%Y%m%d%H%M)}"

echo "==> Building $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "ERROR: Binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Generating macOS AppIcon.icns..."
ICON_WORK="$ROOT_DIR/.build/icon_work"
rm -rf "$ICON_WORK"
mkdir -p "$ICON_WORK/AppIcon.iconset"
swift "$ROOT_DIR/scripts/make_icon.swift" "$ICON_WORK/AppIcon-1024.png"

for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$ICON_WORK/AppIcon-1024.png" --out "$ICON_WORK/AppIcon.iconset/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z $sz2 $sz2 "$ICON_WORK/AppIcon-1024.png" --out "$ICON_WORK/AppIcon.iconset/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_WORK/AppIcon.iconset" -o "$ICON_WORK/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ICON_WORK/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Ensure PrintToCloud Go binaries exist (auto-build from vendor/printtocloud/core if missing)
if [[ ! -x "$PTC_RES/printtocloud-cli" || ! -x "$PTC_RES/printtocloud-backend" ]]; then
  if command -v go >/dev/null 2>&1 && [[ -d "$ROOT_DIR/vendor/printtocloud/core" ]]; then
    echo "==> Building PrintToCloud Go CLI & CUPS backend from source..."
    mkdir -p "$PTC_RES"
    (
      cd "$ROOT_DIR/vendor/printtocloud/core"
      CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -o "$PTC_RES/printtocloud-cli" ./cmd/printtocloud-cli
      CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -o "$PTC_RES/printtocloud-backend" ./cmd/cups-backend
    )
  fi
fi

# Bundle PrintToCloud CLI, CUPS backend, and PPD
if [[ -f "$PTC_RES/printtocloud-cli" ]]; then
  cp "$PTC_RES/printtocloud-cli" "$APP_BUNDLE/Contents/Resources/printtocloud-cli"
  chmod +x "$APP_BUNDLE/Contents/Resources/printtocloud-cli"
fi
if [[ -f "$PTC_RES/printtocloud-backend" ]]; then
  cp "$PTC_RES/printtocloud-backend" "$APP_BUNDLE/Contents/Resources/printtocloud-backend"
  chmod +x "$APP_BUNDLE/Contents/Resources/printtocloud-backend"
fi
if [[ -f "$PTC_RES/PrintToCloud.ppd" ]]; then
  cp "$PTC_RES/PrintToCloud.ppd" "$APP_BUNDLE/Contents/Resources/PrintToCloud.ppd"
fi

# Bundle jenkins-build CLI only when explicitly provided via JENKINS_BUILD_BIN or Resources/jenkins-build/
JB_BIN="${JENKINS_BUILD_BIN:-$ROOT_DIR/Resources/jenkins-build/jenkins-build}"
if [[ -x "$JB_BIN" ]]; then
  cp "$JB_BIN" "$APP_BUNDLE/Contents/Resources/jenkins-build"
  chmod +x "$APP_BUNDLE/Contents/Resources/jenkins-build"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>WorkDeck</string>
    <key>CFBundleExecutable</key>
    <string>WorkDeck</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.workdeck.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>WorkDeck</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc code signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to $INSTALL_PATH..."
  rm -rf "$INSTALL_PATH"
  cp -R "$APP_BUNDLE" "$INSTALL_PATH"
  echo "==> Installed: $INSTALL_PATH"
else
  echo "==> Built: $APP_BUNDLE"
fi

#!/usr/bin/env bash
set -euo pipefail
APP_NAME="PhotoSort"
BUNDLE_ID="ua.photosort.app"
VERSION="1.2.0"
BUILD_NUM="1"
OUT="dist"
rm -rf "$OUT"
mkdir -p "$OUT"

make_app() {
  local LABEL="$1"
  local BIN="$2"
  local DIR="$OUT/${APP_NAME}-${LABEL}.app"
  mkdir -p "$DIR/Contents/MacOS" "$DIR/Contents/Resources"
  cp "$BIN" "$DIR/Contents/MacOS/$APP_NAME"
  chmod +x "$DIR/Contents/MacOS/$APP_NAME"
  sed -e "s/__VERSION__/${VERSION}/g" -e "s/__BUILD__/${BUILD_NUM}/g" "Resources/Info.plist" > "$DIR/Contents/Info.plist"
  if [ -f "Resources/AppIcon.png" ]; then
    cp "Resources/AppIcon.png" "$DIR/Contents/Resources/AppIcon.png"
  fi
  xattr -cr "$DIR"
  codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$DIR"
}

make_dmg() {
  local LABEL="$1"
  local APP_DIR="$OUT/${APP_NAME}-${LABEL}.app"
  local DMG="$OUT/${APP_NAME}-${VERSION}-macOS-${LABEL}.dmg"
  local STAGE="$OUT/.dmg-stage-${LABEL}"
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  cp -R "$APP_DIR" "$STAGE/${APP_NAME}.app"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "${APP_NAME}" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
}

echo "▶ Збірка Apple Silicon (arm64)…"
swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macosx13.0 Sources/PhotoSort/*.swift -o "$OUT/${APP_NAME}-arm64-bin"
make_app "AppleSilicon-arm64" "$OUT/${APP_NAME}-arm64-bin"

echo "▶ Збірка Intel (x86_64)…"
swiftc -parse-as-library -swift-version 5 -O -target x86_64-apple-macosx13.0 Sources/PhotoSort/*.swift -o "$OUT/${APP_NAME}-x86_64-bin"
make_app "Intel-x86_64" "$OUT/${APP_NAME}-x86_64-bin"

echo "▶ Об’єднання в Universal Binary…"
lipo -create "$OUT/${APP_NAME}-arm64-bin" "$OUT/${APP_NAME}-x86_64-bin" -output "$OUT/${APP_NAME}-u"
make_app "Universal" "$OUT/${APP_NAME}-u"
rm -f "$OUT/${APP_NAME}-arm64-bin" "$OUT/${APP_NAME}-x86_64-bin" "$OUT/${APP_NAME}-u"

echo "▶ Створення 3 DMG-інсталяторів (arm64, x86_64, Universal)…"
make_dmg "AppleSilicon-arm64"
make_dmg "Intel-x86_64"
make_dmg "Universal"

echo "✅ Готово! Збірки та DMG в папці dist/:"
ls -lh "$OUT"/*.dmg
file "$OUT/${APP_NAME}-Universal.app/Contents/MacOS/$APP_NAME"

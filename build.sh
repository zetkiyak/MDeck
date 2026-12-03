#!/bin/bash
# MDeck'i ve masaüstü widget'ını derler; ~/Applications'a kurar, masaüstüne kısayol koyar ve açar.
# Yalnız derlemek için: ./build.sh --yalniz-derle
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MDeck"
EXECUTABLE="MDeck"
WIDGET="UyanikWidget"
# ".noindex": Spotlight bu kopyayı bulup ikinci bir widget olarak kaydetmesin.
BUILD="build.noindex"
APP="$BUILD/$APP_NAME.app"
APPEX="$APP/Contents/PlugIns/$WIDGET.appex"
DEST="$HOME/Applications/$APP_NAME.app"
LINK="$HOME/Desktop/$APP_NAME"
TARGET="arm64-apple-macos14.0"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Eski sürümün derleme klasörü LaunchServices'te kayıtlı kalmasın.
if [[ -d "build/$APP_NAME.app" ]]; then
  "$LSREGISTER" -u "$PWD/build/$APP_NAME.app" >/dev/null 2>&1 || true
fi
rm -rf "$BUILD" build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS"

echo "Simge çiziliyor…"
swiftc -swift-version 5 -O Scripts/make_icon.swift -o "$BUILD/make_icon"
"$BUILD/make_icon" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

python3 Scripts/make_strings.py "$BUILD/Translations.swift"

echo "Uygulama derleniyor…"
swiftc -swift-version 5 -O -parse-as-library -target "$TARGET" -module-name Uyanik \
  Sources/*.swift Shared/*.swift Core/*.swift "$BUILD/Translations.swift" -o "$APP/Contents/MacOS/$EXECUTABLE"

echo "Yardımcı derleniyor…"
swiftc -swift-version 5 -O -target "$TARGET" -module-name MDeckHelper \
  Helper/main.swift Core/*.swift -o "$APP/Contents/MacOS/MDeckHelper"

echo "Widget derleniyor…"
# Giriş noktası NSExtensionMain olmalı; yoksa widget açılır açılmaz kapanır ve galeride hiç görünmez.
swiftc -swift-version 5 -O -parse-as-library -application-extension -target "$TARGET" \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -module-name UyanikWidget \
  Widget/*.swift Shared/*.swift "$BUILD/Translations.swift" -o "$APPEX/Contents/MacOS/$WIDGET"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Widget/Info.plist "$APPEX/Contents/Info.plist"
# Önce içtekiler, sonra uygulama imzalanır.
codesign --force --sign - --identifier games.redzet.uyanik.yardimci "$APP/Contents/MacOS/MDeckHelper"
codesign --force --sign - --entitlements Widget/UyanikWidget.entitlements "$APPEX"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Derlendi: $APP"

if [[ "${1:-}" == "--yalniz-derle" ]]; then
  exit 0
fi

echo "Kuruluyor…"
# MDeck'in önceki adı Uyanık'tı. Aynı kimliği taşıdığı için iki kopya yan yana kalmasın.
OLD="$HOME/Applications/Uyanık.app"
pkill -x "Uyanik" 2>/dev/null && sleep 1 || true
if [[ -d "$OLD" ]]; then
  pluginkit -r "$OLD/Contents/PlugIns/$WIDGET.appex" 2>/dev/null || true
  "$LSREGISTER" -u "$OLD" >/dev/null 2>&1 || true
  mv "$OLD" "$HOME/.Trash/Uyanık $(date +%Y%m%d-%H%M%S).app"
  if [[ -L "$HOME/Desktop/Uyanık" ]]; then rm "$HOME/Desktop/Uyanık"; fi
fi
if pkill -x "$EXECUTABLE" 2>/dev/null; then
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -qx "$EXECUTABLE" || break
    sleep 0.3
  done
fi
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
ditto "$APP" "$DEST"
"$LSREGISTER" -f "$DEST"
pluginkit -a "$DEST/Contents/PlugIns/$WIDGET.appex" 2>/dev/null || true
ln -sfn "$DEST" "$LINK"
open "$DEST"
echo "Kuruldu: $DEST"
echo "Masaüstü kısayolu: $LINK"

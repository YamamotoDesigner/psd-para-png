#!/bin/bash
# Compila o app "PSD para PNG" e gera um DMG instalável. Dê dois cliques neste arquivo.
set -e
cd "$(dirname "$0")"

APP_NAME="PSD para PNG"
VERSION="1.2"
BUILD="build-dmg"
APP="$BUILD/$APP_NAME.app"
DMG="PSD-para-PNG.dmg"

echo "→ Verificando ferramentas da Apple..."
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo ""
  echo "As Ferramentas de Linha de Comando da Apple não estão instaladas."
  echo "Clique em Instalar na janela que vai abrir e depois rode este arquivo de novo."
  xcode-select --install || true
  read -n 1 -s -r -p "Pressione qualquer tecla para fechar."
  exit 1
fi

echo "→ Montando o app..."
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"

# Universal: roda em Macs Apple Silicon e Intel.
echo "→ Compilando para Apple Silicon..."
xcrun swiftc -O -parse-as-library -target arm64-apple-macos13.0 \
  PSDtoPNG.swift -o "$BUILD/PSDtoPNG-arm64"
echo "→ Compilando para Intel..."
xcrun swiftc -O -parse-as-library -target x86_64-apple-macos13.0 \
  PSDtoPNG.swift -o "$BUILD/PSDtoPNG-x86_64"
lipo -create "$BUILD/PSDtoPNG-arm64" "$BUILD/PSDtoPNG-x86_64" \
  -output "$APP/Contents/MacOS/PSDtoPNG"

if [ -f AppIcon.png ]; then
  echo "→ Criando ícone..."
  ICONSET="$BUILD/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z $s $s AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2))
    sips -z $d $d AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

cp MenuIcon.png MenuIcon@2x.png "$APP/Contents/Resources/" 2>/dev/null || true
codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true

echo "→ Gerando DMG..."
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Aplicativos"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

rm -rf "$BUILD"
echo ""
echo "✓ Pronto! DMG criado: $(pwd)/$DMG"
[ -z "$CI" ] && open -R "$DMG" || true

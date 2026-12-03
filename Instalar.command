#!/bin/bash
# Compila e instala o app "PSD para PNG". Dê dois cliques neste arquivo.
set -e
cd "$(dirname "$0")"

APP_NAME="PSD para PNG"
APP="build/$APP_NAME.app"

echo "→ Verificando ferramentas da Apple..."
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo ""
  echo "As Ferramentas de Linha de Comando da Apple não estão instaladas."
  echo "Uma janela vai abrir pedindo para instalar. Clique em Instalar,"
  echo "espere terminar e depois dê dois cliques neste arquivo de novo."
  xcode-select --install || true
  read -n 1 -s -r -p "Pressione qualquer tecla para fechar."
  exit 1
fi

echo "→ Montando o app..."
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"

echo "→ Compilando (leva uns segundos)..."
xcrun swiftc -O -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  PSDtoPNG.swift -o "$APP/Contents/MacOS/PSDtoPNG"

if [ -f AppIcon.png ]; then
  echo "→ Criando ícone..."
  ICONSET="build/AppIcon.iconset"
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

DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
rm -rf "$DEST/$APP_NAME.app"
cp -R "$APP" "$DEST/"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/$APP_NAME.app" >/dev/null 2>&1 || true

echo ""
echo "✓ Pronto! Instalado em: $DEST/$APP_NAME.app"
open "$DEST/$APP_NAME.app"

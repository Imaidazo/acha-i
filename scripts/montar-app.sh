#!/bin/zsh
# Compila em modo release e monta build/Acha.i.app.
#
# ACHAI_UNIVERSAL=1: app for Apple silicon and Intel (to copy to other Macs).
#
# Assinatura: com ACHAI_ASSINATURA="Apple Development: Nome (EQUIPE)" usa esse certificado, e o
# macOS reconhece o app como o mesmo a cada nova compilação (o Acesso Total ao Disco continua
# valendo). Sem ela, assina "ad hoc": funciona, mas a cada compilação o macOS trata o app como
# novo e volta a pedir permissão para ler pastas protegidas e discos externos.
set -euo pipefail
cd "${0:A:h}/.."

# ACHAI_UNIVERSAL=1 builds for both Apple silicon and Intel Macs (for copying to other Macs).
# Its work folder stays on the internal disk: the build creates cache files of 8 and 17 GB
# that APFS keeps sparse (almost nothing on disk), but HFS+ — the external disk — fills with
# zeros (25 GB on Sys B), and building there stalled.
if [[ "${ACHAI_UNIVERSAL:-}" == 1 ]]; then
  SCRATCH="$HOME/Library/Caches/acha-i-universal"
  swift build -c release --product AchaI --arch arm64 --arch x86_64 --scratch-path "$SCRATCH"
  BIN="$SCRATCH/apple/Products/Release/AchaI"
else
  swift build -c release --product AchaI
  BIN=.build/release/AchaI
fi
APP="build/Acha.i.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AchaI"
# Interface languages: Portuguese (the texts in the code) and English.
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"

# Icon: drawn by code (scripts/icone), then cut into every size macOS asks for.
ICONES=$(mktemp -d)
swift scripts/icone/desenhar-icone.swift "$ICONES/1024.png"
mkdir "$ICONES/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONES/1024.png" --out "$ICONES/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$ICONES/1024.png" --out "$ICONES/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONES/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONES"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Acha.i</string>
  <key>CFBundleDisplayName</key><string>Acha.i</string>
  <key>CFBundleIdentifier</key><string>dev.isavit.achai</string>
  <key>CFBundleExecutable</key><string>AchaI</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- Ir › Rede lists computers that share folders (asked once by macOS). -->
  <key>NSLocalNetworkUsageDescription</key><string>Para mostrar os computadores da rede que compartilham pastas (Ir › Rede).</string>
  <key>NSBonjourServices</key><array><string>_smb._tcp</string><string>_afpovertcp._tcp</string></array>
  <!-- English is the fallback for Macs in any other language. -->
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>pt-BR</string></array>
</dict>
</plist>
PLIST
codesign --force --sign "${ACHAI_ASSINATURA:--}" "$APP"
echo "pronto: $APP"

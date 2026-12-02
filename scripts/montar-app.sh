#!/bin/zsh
# Compila em modo release e monta build/Acha.i.app.
#
# Assinatura: com ACHAI_ASSINATURA="Apple Development: Nome (EQUIPE)" usa esse certificado, e o
# macOS reconhece o app como o mesmo a cada nova compilação (o Acesso Total ao Disco continua
# valendo). Sem ela, assina "ad hoc": funciona, mas a cada compilação o macOS trata o app como
# novo e volta a pedir permissão para ler pastas protegidas e discos externos.
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release --product AchaI
APP="build/Acha.i.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/AchaI "$APP/Contents/MacOS/AchaI"
# Interface languages: Portuguese (the texts in the code) and English.
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Acha.i</string>
  <key>CFBundleDisplayName</key><string>Acha.i</string>
  <key>CFBundleIdentifier</key><string>dev.isavit.achai</string>
  <key>CFBundleExecutable</key><string>AchaI</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.4</string>
  <key>NSHighResolutionCapable</key><true/>
  <!-- English is the fallback for Macs in any other language. -->
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>pt-BR</string></array>
</dict>
</plist>
PLIST
codesign --force --sign "${ACHAI_ASSINATURA:--}" "$APP"
echo "pronto: $APP"

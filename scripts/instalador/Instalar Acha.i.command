#!/bin/zsh
# Instala o Acha.i neste Mac: copia para Aplicativos, tira a trava de app de fora da App Store
# (o app é assinado pelo autor, mas não passou pela notarização da Apple) e abre a tela do
# Acesso Total ao Disco.
set -e
cd "${0:A:h}"
echo "Instalando o Acha.i…"
if [[ $(sw_vers -productVersion | awk -F. '{ printf "%d%02d", $1, $2 }') -lt 1404 ]]; then
  echo "Este Mac tem o macOS $(sw_vers -productVersion). O Acha.i precisa do macOS 14.4 ou mais novo."
  exit 1
fi
pkill -x AchaI 2>/dev/null || true
rm -rf "/Applications/Acha.i.app"
ditto "Acha.i.app" "/Applications/Acha.i.app"
xattr -dr com.apple.quarantine "/Applications/Acha.i.app"
echo
echo "Pronto. Falta só um passo, feito uma vez:"
echo "  na janela que vai abrir (Acesso Total ao Disco), clique em +,"
echo "  escolha Aplicativos › Acha.i e deixe a chave dele ligada."
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
sleep 1
open "/Applications/Acha.i.app"

# Fecha esta janela do Terminal ao final. O número da janela é pego agora, com o script ainda
# rodando (depois o Terminal já não diz de quem era); fecha-se depois que o shell sai, para o
# Terminal não perguntar se pode encerrar um processo em andamento.
janela=$(osascript -e "tell application \"Terminal\" to get id of first window whose tty of selected tab is \"$(tty)\"" 2>/dev/null)
[[ -n $janela ]] && ( sleep 1; osascript -e "tell application \"Terminal\" to close window id $janela" ) >/dev/null 2>&1 &!
exit 0

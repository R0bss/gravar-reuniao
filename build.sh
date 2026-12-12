#!/bin/bash
# Compila e instala o Gravar Reunião. Uso: ./build.sh [pasta de destino, padrão ~/Reunioes]
set -euo pipefail
cd "$(dirname "$0")"
DEST="${1:-$HOME/Reunioes}"
CERT="Gravar Reuniao Local"

[ "$(uname)" = Darwin ] || { echo "Só funciona no macOS."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "Precisa do macOS 15 ou mais novo (captura do microfone e do áudio do sistema)."; exit 1; }
xcode-select -p >/dev/null 2>&1 && command -v swiftc >/dev/null || { echo "Faltam as ferramentas do Xcode. Rode: xcode-select --install"; exit 1; }
pgrep -f "$DEST/Gravar Reunião.app" >/dev/null && { echo "Feche o Gravar Reunião (ícone do mic > Sair) e rode de novo."; exit 1; }

# Certificado de assinatura local (só neste Mac). Com assinatura fixa, o macOS não pede as permissões de novo a cada compilação.
if ! security find-identity -p codesigning | grep -q "$CERT"; then
  echo "Criando o certificado local \"$CERT\" no seu Chaveiro (só para assinar este app)."
  tmp=$(mktemp -d)
  printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=%s\n[ext]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nbasicConstraints=critical,CA:false\n' "$CERT" > "$tmp/c.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/k.pem" -out "$tmp/c.pem" -days 3650 -config "$tmp/c.cnf" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$tmp/k.pem" -in "$tmp/c.pem" -out "$tmp/c.p12" -passout pass:tmp
  security import "$tmp/c.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P tmp -T /usr/bin/codesign >/dev/null \
    || echo "Não consegui criar o certificado: vou assinar sem ele (o macOS pode pedir as permissões de novo a cada compilação)."
  rm -rf "$tmp"
fi
assinar() { codesign --force -s "$CERT" "$1" 2>/dev/null || codesign --force -s - "$1" 2>/dev/null; }

# nome do app, fonte, plist, executável, pasta onde o .app fica
montar() {
  local app="$5/$1.app"
  mkdir -p "$app/Contents/MacOS"
  swiftc -O "app/$2" -o "$app/Contents/MacOS/$4.novo" 2>&1 | grep "error:" && exit 1
  mv "$app/Contents/MacOS/$4.novo" "$app/Contents/MacOS/$4"
  cp "app/$3" "$app/Contents/Info.plist"
  assinar "$app"
  echo "ok: $app"
}

mkdir -p "$DEST/app"
cp app/processar.py "$DEST/app/processar.py"
montar "Gravar Reunião" gravador.swift Info.plist gravador "$DEST"
montar "Apagar Reunião" apagar.swift ApagarInfo.plist apagar "$DEST/app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST/app/Apagar Reunião.app"
touch "$DEST/app/automatico"

echo
echo "Pronto. Falta instalar o que o app usa (se ainda não fez): ./instalar.sh"
echo "Depois abra: open \"$DEST/Gravar Reunião.app\""

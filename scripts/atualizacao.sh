#!/bin/bash
# Põe uma versão do app em /Applications e pede para ela se atualizar com o zip
# novo, pelo mesmo caminho do botão "Instalar e Reabrir". Confere se o app foi
# trocado, se abriu de novo e se continua aberto (usado pelo CI).
# Com [fotos], o app instalado encontra um evento desse tamanho no formato da
# 0.10.2 (dados inventados), é trocado logo que abre, e tudo precisa chegar
# inteiro na versão nova.
# Uso: scripts/atualizacao.sh <app ou zip que está instalado> <zip novo> [captura.screen.png] [fotos]
set -uo pipefail
FROM="$1"
ZIP="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
SHOT="${3:-}"
COUNT="${4:-0}"
OLD_DATA="$(cd "$(dirname "$0")" && pwd)/dados_antigos.py"
WORK=$(mktemp -d)

unpack() {
  ditto -x -k "$1" "$2" && find "$2" -maxdepth 1 -name "*.app" | head -1
}
number() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" -c "Print :CFBundleVersion" "$1/Contents/Info.plist" 2>/dev/null | paste -sd " " -
}
# O registro diz que o app já terminou de abrir pela segunda vez? (A primeira é
# a da versão instalada.)
is_ready() {
  awk '/  abriu / { opened++; ready = 0 } /  pronto em / { ready = 1 } END { exit !(opened > 1 && ready) }' "$DATA/Logs/registro.log" 2>/dev/null
}

[[ "$FROM" == *.zip ]] && FROM=$(unpack "$FROM" "$WORK/instalado")
NEW=$(unpack "$ZIP" "$WORK/novo")
NAME=$(basename "$FROM")
if [[ "$NAME" != PhotoEditor*.app || ! -d "$NEW" ]]; then
  echo "::error::Atualização pelo app: faltam os arquivos para testar"
  exit 1
fi
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$FROM/Contents/Info.plist")
TARGET="/Applications/$NAME"
PROCESS="$TARGET/Contents/MacOS/$EXE"
rm -rf "/Applications/$NAME"
ditto "$FROM" "$TARGET"
BEFORE=$(stat -f %i "$TARGET")
echo "Instalado: $(number "$TARGET"). Novo: $(number "$NEW")."
DATA="$HOME/Library/Application Support/$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$FROM/Contents/Info.plist")"
PHOTOS="$HOME/Pictures/Teste da atualizacao/2026-12-13 Festa"
if [[ "$COUNT" -gt 0 ]]; then
  # No CI, os dados do teste anterior saem da frente. Fora dele, nada que já
  # existe é tocado: "criar" recusa.
  if [[ "${CI:-}" == true ]]; then
    for before in "$DATA" "$PHOTOS"; do
      [[ -e "$before" ]] && mv "$before" "$(mktemp -d)/"
    done
  fi
  if ! python3 "$OLD_DATA" criar "$DATA" "$PHOTOS" "$COUNT"; then
    echo "::error::Atualização pelo app: não deu para criar os dados da versão antiga"
    exit 1
  fi
fi

open -n "$TARGET" --args -AppleLanguages "(pt-BR)" --install-update "$ZIP"
old=""
for _ in $(seq 1 40); do
  old=$(pgrep -f "$PROCESS" | head -1 || true)
  [[ -n "$old" ]] && break
  sleep 0.5
done
new=""
for _ in $(seq 1 120); do
  if [[ -n "$old" ]] && ! kill -0 "$old" 2>/dev/null; then
    new=$(pgrep -f "$PROCESS" | head -1 || true)
    [[ -n "$new" ]] && break
  fi
  sleep 0.5
done
AFTER=$(stat -f %i "$TARGET" 2>/dev/null || echo nenhum)

result=ok
if [[ -z "$new" ]]; then
  echo "::error::Atualização pelo app: o app não fechou e abriu de novo (pid ${old:-nenhum})"
  result=falhou
elif [[ "$AFTER" == "$BEFORE" || "$(number "$TARGET")" != "$(number "$NEW")" ]]; then
  echo "::error::Atualização pelo app: o app não foi trocado (ficou $(number "$TARGET"))"
  result=falhou
else
  # Abre com os dados que a versão anterior deixou, e continua aberto.
  if [[ "$COUNT" -gt 0 ]]; then
    for _ in $(seq 1 240); do
      is_ready && break
      kill -0 "$new" 2>/dev/null || break
      sleep 0.5
    done
    cat "$DATA/Logs/registro.log"
    if ! is_ready; then
      echo "::error::Atualização pelo app: a versão nova não terminou de abrir"
      result=falhou
    fi
    if ! python3 "$OLD_DATA" conferir "$DATA" "$PHOTOS"; then
      echo "::error::Atualização pelo app: os dados da versão antiga não chegaram inteiros"
      result=falhou
    fi
  fi
  sleep 6
  if ! kill -0 "$new" 2>/dev/null; then
    echo "::error::Atualização pelo app: a versão nova abriu e fechou sozinha"
    result=falhou
  fi
  if ls -a /Applications | grep -q "^\.$NAME\.antigo"; then
    echo "::warning::Atualização pelo app: a cópia da versão anterior ficou para trás"
  fi
fi
[[ -n "$SHOT" ]] && screencapture -x -o "$SHOT"
[[ "$result" == ok ]] && echo "Atualização pelo app funcionou: $(number "$TARGET"), pid $old → $new"
pkill -f "$PROCESS" || true
sleep 1
rm -rf "/Applications/$NAME"
[[ "$result" == ok ]]

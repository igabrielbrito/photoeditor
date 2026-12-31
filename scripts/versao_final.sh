#!/bin/bash
# A primeira vez da versão final, como em quem já usa o Dev: o Dev publicado
# deixa um evento pronto, e o app final abre, traz tudo e continua aberto. Depois
# abre de novo, sem trazer outra vez. Os dados do Dev não podem mudar.
# Uso (só no CI): scripts/versao_final.sh <app final> <zip do Dev> <captura.screen.png> <fotos>
set -uo pipefail
if [[ "${CI:-}" != true ]]; then
  echo "Este teste mexe nas pastas do app: só roda no CI" >&2
  exit 1
fi
FINAL="$1"
DEV_ZIP="$2"
SHOT="$3"
COUNT="$4"
OLD_DATA="$(cd "$(dirname "$0")" && pwd)/dados_antigos.py"
WORK=$(mktemp -d)
PHOTOS="$HOME/Pictures/Teste da versao final/2026-12-13 Festa"
result=ok

problem() { echo "::error::Versão final: $1"; result=falhou; }
info() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }
data() { echo "$HOME/Library/Application Support/$(info "$1" CFBundleIdentifier)"; }
# O registro diz que o app abriu tantas vezes, e que terminou de abrir na última?
is_ready() {
  awk -v times="$2" '/  abriu / { opened++; ready = 0 } /  pronto em / { ready = 1 } END { exit !(opened == times && ready) }' "$1/Logs/registro.log" 2>/dev/null
}
# Abre o app instalado e espera ele terminar. Deixa em `pid` o processo.
launch() {
  local app="$1" times="$2" folder process
  folder=$(data "$app")
  process="$app/Contents/MacOS/$(info "$app" CFBundleExecutable)"
  open -n "$app" --args -AppleLanguages "(pt-BR)"
  for _ in $(seq 1 240); do
    is_ready "$folder" "$times" && break
    sleep 0.5
  done
  is_ready "$folder" "$times" || problem "$(basename "$app") não terminou de abrir (vez $times)"
  sleep 5
  pid=$(pgrep -f "$process" | head -1 || true)
  [[ -n "$pid" ]] || problem "$(basename "$app") abriu e fechou sozinho (vez $times)"
}
quit() {
  [[ -n "$pid" ]] || return 0
  kill "$pid" 2>/dev/null
  for _ in $(seq 1 40); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.25
  done
  kill -9 "$pid" 2>/dev/null
}
# O conteúdo de uma pasta, para saber se algo mudou.
sums() { (cd "$1" && find . -type f ! -name ".*" -exec shasum -a 256 {} + | sort -k 2); }

ditto -x -k "$DEV_ZIP" "$WORK/dev"
DEV=$(find "$WORK/dev" -maxdepth 1 -name "*.app" | head -1)
if [[ ! -d "$DEV" || ! -d "$FINAL" ]]; then
  problem "faltam os arquivos para testar"
  exit 1
fi
DEV_DATA=$(data "$DEV")
FINAL_DATA=$(data "$FINAL")
if [[ "$DEV_DATA" == "$FINAL_DATA" ]]; then
  problem "o Dev e a versão final usam a mesma pasta"
  exit 1
fi
for app in "$DEV" "$FINAL"; do ditto "$app" "/Applications/$(basename "$app")"; done
DEV="/Applications/$(basename "$DEV")"
FINAL="/Applications/$(basename "$FINAL")"
echo "Dev $(info "$DEV" CFBundleShortVersionString) ($(info "$DEV" CFBundleVersion)) → $(info "$FINAL" CFBundleName) $(info "$FINAL" CFBundleShortVersionString) ($(info "$FINAL" CFBundleVersion))"

python3 "$OLD_DATA" criar "$DEV_DATA" "$PHOTOS" "$COUNT" || { problem "não deu para criar os dados"; exit 1; }
launch "$DEV" 1
quit
sums "$DEV_DATA" > "$WORK/antes.txt"

launch "$FINAL" 1
screencapture -x -o "$SHOT"
python3 "$OLD_DATA" conferir "$FINAL_DATA" "$PHOTOS" || problem "os dados do Dev não chegaram inteiros"
grep -q "de outro canal (0 não vieram)" "$FINAL_DATA/Logs/registro.log" || problem "o registro não diz que tudo veio do Dev"
quit

launch "$FINAL" 2
[[ $(grep -c "de outro canal" "$FINAL_DATA/Logs/registro.log") == 1 ]] || problem "na segunda vez, o app foi buscar os dados do Dev de novo"
quit

sums "$DEV_DATA" > "$WORK/depois.txt"
diff "$WORK/antes.txt" "$WORK/depois.txt" || problem "os dados do Dev mudaram"
cat "$FINAL_DATA/Logs/registro.log"
[[ "$result" == ok ]] && echo "A versão final abriu com tudo o que estava no Dev."
[[ "$result" == ok ]]

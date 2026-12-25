#!/bin/bash
# Usa o app de verdade, do cartão ao XMP, com um cartão de mentira: uma imagem
# de disco com fotos RAW desenhadas na hora. O app faz a parte dele e confere o
# resultado (App/Sources/Support/ImportTest.swift); aqui ficam as mãos: ligar o
# cartão, abrir o app de novo e ver se nada mudou no cartão.
# Uso: scripts/importacao.sh <app> <pasta do resultado>
set -uo pipefail
APP="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
VOLUME=/Volumes/EOS_DIGITAL
WORK=$(mktemp -d)
HANDS=""
mkdir -p "$OUT" "$WORK/teste" "$WORK/DCIM" "$WORK/depois" "$WORK/maos"
OUT="$(cd "$OUT" && pwd)"
NOTES="$WORK/teste/resultado.txt"
defaults write com.apple.CrashReporter DialogType none

problem() {
  echo "::error::Teste de importação: $1"
  screencapture -x -o "$OUT/importacao.screen.png" || true
  explain
  pkill -9 -f "$PROCESS" || true
  hdiutil detach -force -quiet "$VOLUME" 2>/dev/null || true
  save
  exit 1
}

# O que o app registrou e onde a janela dele está parada.
explain() {
  local id
  echo "--- registro do app"
  tail -n 25 "$WORK/teste/Library/Application Support"/*/Logs/registro*.log 2>/dev/null | cut -c1-300
  id=$(pgrep -f "$PROCESS" | head -1)
  [[ -n "$id" ]] || { echo "--- o app não está aberto"; return 0; }
  sample "$id" 1 -file "$OUT/parado.txt" >/dev/null 2>&1 || return 0
  echo "--- a janela, em 1 segundo"
  # Sem os recuos: o que importa costuma estar no fundo da pilha.
  awk '/^Call graph:/ { on = 1; next } on && !NF { exit } on && n++ < 130 { sub(/^[ +!:|]*/, ""); print substr($0, 1, 150) }' "$OUT/parado.txt"
}

save() {
  [[ -z "$HANDS" ]] || kill "$HANDS" 2>/dev/null || true
  cp "$NOTES" "$WORK"/*.err "$OUT/" 2>/dev/null || true
  cat "$NOTES" 2>/dev/null
}

# Todo aviso do app leva o ícone dele, e quem entrega o ícone é um serviço do
# macOS. Nos Macs com Intel do GitHub ele pode não responder (nem o Dock mostra o
# ícone), e o app esperaria por ele sem fim: confere antes, e reinicia o serviço.
icons_answer() {
  osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.iconForFile("/System/Library/CoreServices/Finder.app").size.width' \
    > "$WORK/icones.txt" 2>&1 &
  for _ in $(seq 1 $(($1 * 2))); do
    [[ -s "$WORK/icones.txt" ]] && return 0
    sleep 0.5
  done
  pkill -f iconForFile || true
  return 1
}
if ! icons_answer 30; then
  echo "O serviço de ícones desta máquina não respondeu em 30 segundos: reiniciando"
  sudo killall -9 iconservicesagent iconservicesd || true
  icons_answer 60 || problem "o serviço de ícones desta máquina não responde"
fi

# As fotos e os dois cartões: o do começo do culto e o mesmo, com mais fotos.
python3 -m venv "$WORK/python" >/dev/null && "$WORK/python/bin/pip" install -q --disable-pip-version-check numpy pillow \
  && "$WORK/python/bin/python" "$HERE/cartao_de_teste.py" "$WORK/DCIM" "$WORK/depois" || problem "as fotos não foram desenhadas"

# As datas dos arquivos são as mesmas nos dois: é por elas (com o nome e o
# tamanho) que o app sabe o que já importou.
make_card() {
  hdiutil create -quiet -size 220m -fs ExFAT -volname EOS_DIGITAL "$1" \
    && hdiutil attach -quiet -nobrowse "$1" \
    && cp -Rp "$WORK/DCIM" "$VOLUME/" \
    && { [[ -z "${2:-}" ]] || cp -p "$WORK/depois"/* "$VOLUME/DCIM/100EOS5D/"; } \
    && hdiutil detach -quiet "$VOLUME"
}
make_card "$WORK/cartao1.dmg" && make_card "$WORK/cartao2.dmg" com-mais-fotos || problem "o cartão de mentira não foi criado"

# Quem mexe no ponteiro e no trackpad quando o app pede.
xcrun swiftc -O "$HERE/maos.swift" -o "$WORK/maos/programa" || problem "o programa que mexe no ponteiro não compilou"
"$WORK/maos/programa" "$WORK/maos" &
HANDS=$!

# Espera um texto novo nas anotações do app (ou a falha, ou o app fechar).
await() {
  local text="$1" seconds="$2" seen="$3"
  for _ in $(seq 1 $((seconds * 2))); do
    tail -n "+$((seen + 1))" "$NOTES" 2>/dev/null | grep -q "FALHOU" && return 1
    tail -n "+$((seen + 1))" "$NOTES" 2>/dev/null | grep -q "$text" && return 0
    sleep 0.5
  done
  return 1
}

# Fotografa a tela quando o app chega a um passo.
photograph() {
  await "$1" 300 "${seen:-0}" || return 0
  sleep "$3"
  screencapture -x -o "$OUT/$2.screen.png"
}

closed() {
  for _ in $(seq 1 60); do
    pgrep -f "$PROCESS" >/dev/null || return 0
    sleep 0.5
  done
  return 1
}

# Uma vez que o app abre: liga o cartão quando ele pedir e espera até o texto.
part() {
  local name="$1" card="$2" end="$3" seen
  seen=$([[ -f "$NOTES" ]] && wc -l < "$NOTES" | tr -d ' ')
  open -n -F --stderr "$WORK/$name.err" "$APP" --args -AppleLanguages "(pt-BR)" --import-test "$WORK/teste" --hands "$WORK/maos"
  if [[ -n "$card" ]]; then
    await "pode ligar o cartão" 60 "${seen:-0}" || problem "$name: o app não chegou a pedir o cartão"
    hdiutil attach -quiet "$card" || problem "$name: o cartão não montou"
    if [[ "$name" == evento-novo ]]; then
      photograph "novas," importar 1
      photograph "sugestão do app" analise 3
      photograph "pronto:" pronto 0
      photograph "revisão aberta" revisao 0
      photograph "revisão com a edição" revisao-edicao 0
      photograph "revisão de perto" revisao-perto 0
      photograph "revisão arrastando" revisao-arrastando 1.5
    fi
  fi
  await "$end" 420 "${seen:-0}" || problem "$name: $(grep FALHOU "$NOTES" | tail -1 | sed -E 's/.*FALHOU: //')"
  closed || problem "$name: o app não fechou"
}

part evento-novo "$WORK/cartao1.dmg" "fim"
part mais-fotos "$WORK/cartao2.dmg" "o app cai no meio da análise"
hdiutil detach -force -quiet "$VOLUME" 2>/dev/null || true
part continuar "" "fim"

# O cartão continua igual, sem nada a mais.
hdiutil attach -quiet -readonly -nobrowse "$WORK/cartao1.dmg" || problem "o cartão não abriu depois do teste"
changes=$(diff -r "$WORK/DCIM" "$VOLUME/DCIM" 2>&1)
hdiutil detach -quiet "$VOLUME" || true
[[ -z "$changes" ]] || problem "o cartão mudou: $changes"

# O diagnóstico não leva nomes.
if unzip -p "$WORK/teste/diagnostico.zip" | grep -aqi "Culto de Teste\|IMG_0"; then problem "o diagnóstico leva nomes de eventos ou de fotos"; fi

save
# Quando a janela demorou a atender, pelo registro do próprio app.
LOGS=("$WORK/teste/Library/Application Support"/*/Logs)
grep -h "a janela parou" "${LOGS[@]}"/registro*.log 2>/dev/null | cut -c12- || true
ls "${LOGS[@]}" 2>/dev/null | grep "^Trava" || true
grep -q "gestos da revisão: certos" "$NOTES" || echo "::warning::Teste de importação: os gestos da revisão não foram testados"
echo "Teste de importação: tudo certo"

#!/bin/bash
# Passa a janela do app por muitos tamanhos, em cada tela, e confere que ele não
# fecha sozinho (usado pelo CI; ver App/Sources/Support/WindowTest.swift).
# Uso: scripts/janelas.sh <app> <pasta do resultado> [prova]
# Com `prova`, só arrasta o canto das janelas com o mouse, muitas vezes
# (execução manual com `only: janela`).
set -uo pipefail
APP="$1"
OUT="$2"
shift 2
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
HERE="$(cd "$(dirname "$0")" && pwd)"
HANDS=$(mktemp -d)
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
# Sem a janela "fechou inesperadamente" do macOS por cima das próximas telas.
defaults write com.apple.CrashReporter DialogType none
screens=(home session lightroom several selection edit progress done profiles exports review)
rounds=1 drags=10
[[ "${1:-}" == prova ]] && screens=() && rounds=4 && drags=24
failed=0
last=""

# Quem arrasta a janela pelo canto quando o app pede.
xcrun swiftc -O "$HERE/maos.swift" -o "$HANDS/programa" && { "$HANDS/programa" "$HANDS" & }

# O relatório de falha traz só os endereços das funções do sistema. O mesmo Mac
# sabe os nomes, com o app aberto de novo.
name_frames() {
  local addresses id
  addresses=$(python3 -I "$HERE/pilha.py" "$1") || return 0
  open -n "$APP" --args --demo --screen home
  sleep 5
  id=$(pgrep -nf "$PROCESS") || return 0
  # shellcheck disable=SC2086
  sudo atos -p "$id" $addresses 2>/dev/null | cut -c1-230 | uniq -c
  pkill -f "$PROCESS" || true
  sleep 1
}

# check <tela> <nome do resultado> [opções do app…]
check() {
  local screen="$1" name="$2" notes="$OUT/$2.txt" start crash
  shift 2
  start=$(date "+%Y-%m-%d %H:%M:%S")
  # Sem -NSViewLayoutFeedbackLoopDebuggingThreshold: no macOS 27, esse diagnóstico
  # às vezes dispara no meio de um arrasto ("Degenerate layout!"), a janela para
  # de se arrumar e o macOS fecha o app. Sem ele, 288 arrastos sem nenhum erro.
  open -n --stderr "$OUT/$name.err" "$APP" --args -AppleLanguages "(pt-BR)" --demo --screen "$screen" --window-test "$notes" --hands "$HANDS" ${1+"$@"}
  sleep 2
  for _ in $(seq 1 180); do
    pgrep -f "$PROCESS" >/dev/null || break
    sleep 0.5
  done
  pkill -f "$PROCESS" || true
  if [[ "$(tail -1 "$notes" 2>/dev/null)" == fim ]]; then
    echo "$name: passou por $(wc -l < "$notes" | tr -d ' ') passos"
    # As colunas com tudo aberto (na menor janela, no meio e na maior) e o que
    # mudou de tamanho sem ninguém pedir.
    grep -E "^(960|1240|1920):|vezes|de volta|pelo canto|ajuda" "$notes" | cut -c1-300 | head -16
  else
    failed=1
    echo "::error::O app fechou sozinho (ou travou) no teste da janela: $name"
    tail -6 "$notes" 2>/dev/null
    grep -v "^$" "$OUT/$name.err" 2>/dev/null | cut -c1-600 | head -20
    log show --start "$start" --style compact --predicate "process == \"$EXE\" AND (category CONTAINS \"Layout\" OR subsystem CONTAINS \"Layout\")" 2>/dev/null | cut -c1-1500 | head -60
    sleep 3
    crash=$(ls -t "$HOME"/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1 || true)
    if [[ -n "$crash" && "$crash" != "$last" ]]; then
      last="$crash"
      cp "$crash" "$OUT/$name.crash.ips"
      name_frames "$crash"
    fi
  fi
}

# (No bash do macOS, uma lista vazia dá erro.)
[[ ${#screens[@]} == 0 ]] || for screen in "${screens[@]}"; do check "$screen" "$screen"; done

# Numa tela grande, como a de um MacBook Pro ou de um monitor: na do CI, pequena,
# a janela de revisão já abre espremida.
before=$(swift "$HERE/tela.swift" | sed -nE 's/^Agora: ([0-9]+)×([0-9]+).*/\1 \2/p')
if swift "$HERE/tela.swift" 1920 1080; then
  if [[ ${#screens[@]} != 0 ]]; then
    check review review-grande
    check session session-grande
  fi
  for round in $(seq 1 "$rounds"); do
    check review-edit "revisao-mouse-$round" --drags "$drags"
    check session "evento-mouse-$round" --drags "$drags"
  done
  # shellcheck disable=SC2086
  [[ -z "$before" ]] || swift "$HERE/tela.swift" $before
fi

pkill -f "$HANDS/programa" || true
exit $failed

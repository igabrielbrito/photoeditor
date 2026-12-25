#!/bin/bash
# Passa a janela do app por muitos tamanhos, em cada tela, e confere que ele não
# fecha sozinho (usado pelo CI; ver App/Sources/Support/WindowTest.swift).
# Uso: scripts/janelas.sh <app> <pasta do resultado> [prova]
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
screens=(home session lightroom several selection edit progress done profiles review)
[[ "${1:-}" == prova ]] && screens=() && PROVA=1
failed=0
last=""
DEBUG="-NSViewLayoutFeedbackLoopDebuggingThreshold 100"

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
  # shellcheck disable=SC2086
  open -n --stderr "$OUT/$name.err" "$APP" --args -AppleLanguages "(pt-BR)" --demo --screen "$screen" --window-test "$notes" --hands "$HANDS" \
    $DEBUG ${1+"$@"}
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
    grep -E "^(960|1240|1920):|vezes|de volta|pelo canto|ajuda|no menor|no maior|ESPERANDO|erros do macOS" "$notes" | cut -c1-300 | (if [[ -n "${PROVA:-}" ]]; then grep -E "ESPERANDO|erros do macOS" | tail -8; else head -16; fi)
  else
    failed=1
    echo "::error::O app fechou sozinho (ou travou) no teste da janela: $name"
    grep -v "^ \|^laço\|^caixa" "$notes" 2>/dev/null | tail -6
    grep "^caixa" "$notes" 2>/dev/null | cut -c1-1500 | head -150
    log show --start "$start" --style compact --predicate "process == \"$EXE\" AND (messageType == error OR messageType == fault)" 2>/dev/null | cut -c1-600 | tail -25
    grep "^ \|^laço" "$notes" 2>/dev/null | head -120
    grep -v "^$" "$OUT/$name.err" 2>/dev/null | cut -c1-600 | head -20
    [[ -n "${PROVA:-}" ]] && return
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

[[ -n "${PROVA:-}" ]] || for screen in "${screens[@]}"; do check "$screen" "$screen"; done

# Numa tela grande, como a de um MacBook Pro ou de um monitor: na do CI, pequena,
# a janela de revisão já abre espremida.
before=$(swift "$HERE/tela.swift" | sed -nE 's/^Agora: ([0-9]+)×([0-9]+).*/\1 \2/p')
if [[ -n "${PROVA:-}" ]] && swift "$HERE/tela.swift" 1920 1080; then
  # EXPERIÊNCIA: o defeito é do app ou do macOS? Uma janela sem nada do app.
  mkdir -p "$HANDS/Minima.app/Contents/MacOS"
  /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string minima" -c "Add :CFBundleIdentifier string teste.janela-minima" \
    -c "Add :CFBundlePackageType string APPL" -c "Add :NSPrincipalClass string NSApplication" -c "Add :CFBundleName string Minima" \
    "$HANDS/Minima.app/Contents/Info.plist" >/dev/null
  xcrun swiftc -O -parse-as-library "$HERE/janela-minima.swift" -o "$HANDS/Minima.app/Contents/MacOS/minima" || true
  minima() {
    local name="$1"
    : > "$OUT/$name.txt"
    # shellcheck disable=SC2086
    open -n --stderr "$OUT/$name.err" "$HANDS/Minima.app" --args swiftui "$OUT/$name.txt" "$HANDS" 24 $DEBUG
    sleep 2
    for _ in $(seq 1 150); do pgrep -f MacOS/minima >/dev/null || break; sleep 0.5; done
    pkill -f MacOS/minima || true
    if [[ "$(tail -1 "$OUT/$name.txt")" == fim ]]; then echo "$name: passou"; else
      echo "$name: FECHOU depois de $(grep -c "×" "$OUT/$name.txt") arrastos"
      grep -v "^$" "$OUT/$name.err" | cut -c1-300 | head -12
    fi
  }
  # O defeito aparece por causa do diagnóstico que o próprio teste liga?
  limit="$DEBUG"
  for round in 1 2; do
    DEBUG="$limit"
    check review-edit "com-diagnostico-$round" --drags 24
    check review-edit "sem-trava-$round" --drags 24 -NSWindowAssertWhenDisplayCycleLimitReached NO
    minima "minima-com-diagnostico-$round"
    DEBUG=""
    check review-edit "sem-diagnostico-$round" --drags 24
    check review-edit "sem-diagnostico-$round-b" --drags 24
    check review-edit "sem-nada-$round" --drags 24 --without-caixa
    minima "minima-sem-diagnostico-$round"
  done
elif swift "$HERE/tela.swift" 1920 1080; then
  for round in 1 2 3 4 5; do check review "review-grande-$round"; done
  check session session-grande
  # shellcheck disable=SC2086
  [[ -z "$before" ]] || swift "$HERE/tela.swift" $before
fi

pkill -f "$HANDS/programa" || true
exit $failed

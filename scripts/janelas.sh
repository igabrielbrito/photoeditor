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
  open -n --stderr "$OUT/$name.err" "$APP" --args -AppleLanguages "(pt-BR)" --demo --screen "$screen" --window-test "$notes" --hands "$HANDS" \
    -NSViewLayoutFeedbackLoopDebuggingThreshold 100 ${1+"$@"}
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
    grep -E "^(960|1240|1920):|vezes|de volta|pelo canto|ajuda|no menor|no maior" "$notes" | cut -c1-300 | head -16
  else
    failed=1
    echo "::error::O app fechou sozinho (ou travou) no teste da janela: $name"
    grep -v "^ \|^laço\|^caixa" "$notes" 2>/dev/null | tail -6
    grep "^caixa" "$notes" 2>/dev/null | cut -c1-1500 | head -60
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
  # EXPERIÊNCIA: o defeito é do app ou do macOS? E o que ele confere antes de
  # deixar a janela esperando?
  echo 'import AppKit; print(NSWindow.self)' > "$HANDS/vazio.swift"
  xcrun swiftc "$HANDS/vazio.swift" -o "$HANDS/vazio"
  sudo lldb -b -o "breakpoint set -n main" -o run \
    -o 'disassemble -n "-[NSWindow(NSConstraintBasedLayoutInternal) _layoutViewTree]"' \
    -o 'disassemble -n "-[NSWindow(NSConstraintBasedLayoutInternal) layoutIfNeeded]"' \
    -o 'disassemble -n "-[NSWindow(NSDisplayCycle) _postWindowNeedsLayout]"' \
    -o 'disassemble -n "__NSWindowGetDisplayCycleObserverForLayout_block_invoke"' \
    -o quit "$HANDS/vazio" > "$OUT/macos.txt" 2>&1 &
  lldb=$!
  for _ in $(seq 1 90); do kill -0 "$lldb" 2>/dev/null || break; sleep 1; done
  kill "$lldb" 2>/dev/null || true
  grep -A130 "_layoutViewTree" "$OUT/macos.txt" | cut -c1-200 | head -130
  xcrun swiftc -O -parse-as-library "$HERE/janela-minima.swift" -o "$HANDS/minima" || true
  for round in 1 2 3; do
    for kind in swiftui appkit swiftui-sem-barra; do
      name="minima-$kind-$round"
      : > "$OUT/$name.txt"
      "$HANDS/minima" "$kind" "$OUT/$name.txt" "$HANDS" 24 2> "$OUT/$name.err" &
      window=$!
      for _ in $(seq 1 160); do kill -0 "$window" 2>/dev/null || break; sleep 0.5; done
      kill "$window" 2>/dev/null || true
      if [[ "$(tail -1 "$OUT/$name.txt")" == fim ]]; then echo "$name: passou"; else
        echo "$name: FECHOU depois de $(grep -c "×" "$OUT/$name.txt") arrastos"
        grep -v "^$" "$OUT/$name.err" | cut -c1-300 | head -12
      fi
    done
    check session "evento-$round" --drags 20
    for part in nada lateral pilha; do check review-edit "com-$part-$round" --drags 16 "--without-$part"; done
  done
elif swift "$HERE/tela.swift" 1920 1080; then
  for round in 1 2 3 4 5; do check review "review-grande-$round"; done
  check session session-grande
  # shellcheck disable=SC2086
  [[ -z "$before" ]] || swift "$HERE/tela.swift" $before
fi

pkill -f "$HANDS/programa" || true
exit $failed

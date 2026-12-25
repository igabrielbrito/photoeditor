#!/bin/bash
# Passa a janela do app por muitos tamanhos, em cada tela, e confere que ele não
# fecha sozinho (usado pelo CI; ver App/Sources/Support/WindowTest.swift).
# Uso: scripts/janelas.sh <app> <pasta do resultado> [telas…]
set -uo pipefail
APP="$1"
OUT="$2"
shift 2
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
# Sem a janela "fechou inesperadamente" do macOS por cima das próximas telas.
defaults write com.apple.CrashReporter DialogType none
[[ $# -gt 0 ]] && screens=("$@") || screens=(home session lightroom several selection edit progress done profiles review)
failed=0

for name in "${screens[@]}"; do
  notes="$OUT/$name.txt"
  start=$(date "+%Y-%m-%d %H:%M:%S")
  open -n --stderr "$OUT/$name.err" "$APP" --args -AppleLanguages "(pt-BR)" --demo --screen "$name" --window-test "$notes" \
    -NSViewLayoutFeedbackLoopDebuggingThreshold 100
  sleep 2
  for _ in $(seq 1 180); do
    pgrep -f "$PROCESS" >/dev/null || break
    sleep 0.5
  done
  pkill -f "$PROCESS" || true
  if [[ "$(tail -1 "$notes" 2>/dev/null)" == fim ]]; then
    echo "$name: passou por $(wc -l < "$notes" | tr -d ' ') passos"
    # As colunas com tudo aberto: na menor janela, no meio e na maior.
    grep -E "^(960|1240|1920):" "$notes" | head -3
  else
    failed=1
    echo "::error::O app fechou sozinho (ou travou) no teste da janela, na tela $name"
    tail -8 "$notes" 2>/dev/null
    grep -v "^$" "$OUT/$name.err" 2>/dev/null | cut -c1-600 | head -20
    log show --start "$start" --style compact --predicate "process == \"$EXE\" AND (category CONTAINS \"Layout\" OR subsystem CONTAINS \"Layout\")" 2>/dev/null | cut -c1-1500 | head -60
    sleep 3
    crash=$(ls -t "$HOME"/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1 || true)
    [[ -n "$crash" ]] && cp "$crash" "$OUT/$name.crash.ips"
  fi
done
exit $failed

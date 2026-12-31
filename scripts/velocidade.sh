#!/bin/bash
# Usa um evento de 3.000 fotos e mostra por quanto tempo o app fica sem
# responder em cada coisa (usado pelo CI; ver App/Sources/Support/SpeedTest.swift).
# As máquinas do CI são virtuais e mais lentas que um Mac de verdade: os números
# valem para comparar uma versão com a outra.
# Com "amostras", mostra também onde o tempo foi gasto (os tempos saem piores).
# Uso: scripts/velocidade.sh <app> <pasta do resultado> [fotos] [amostras]
set -uo pipefail
APP="$1"
OUT="$2"
PHOTOS="${3:-3000}"
SAMPLES="${4:-}"
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
HERE="$(cd "$(dirname "$0")" && pwd)"
HANDS=$(mktemp -d)
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
defaults write com.apple.CrashReporter DialogType none
EXTRA=()
if [[ -n "$SAMPLES" ]]; then
  mkdir -p "$OUT/amostras"
  EXTRA=(--samples "$OUT/amostras")
fi

xcrun swiftc -O "$HERE/maos.swift" -o "$HANDS/programa" && { "$HANDS/programa" "$HANDS" & }
open -n --stderr "$OUT/velocidade.err" "$APP" --args -AppleLanguages "(pt-BR)" --demo --photos "$PHOTOS" --screen home --speed-test "$OUT/velocidade.txt" --hands "$HANDS" ${EXTRA[@]+"${EXTRA[@]}"}
sleep 3
for _ in $(seq 1 $([[ -n "$SAMPLES" ]] && echo 720 || echo 240)); do
  pgrep -f "$PROCESS" >/dev/null || break
  sleep 0.5
done
pkill -f "$PROCESS" || true
pkill -f "$HANDS/programa" || true
cat "$OUT/velocidade.txt" 2>/dev/null
[[ -n "$SAMPLES" ]] && ls -tr "$OUT"/amostras/*.txt | tr '\n' '\0' | xargs -0 python3 "$HERE/amostra.py"
if [[ "$(tail -1 "$OUT/velocidade.txt" 2>/dev/null)" != fim ]]; then
  echo "::error::O teste de velocidade não chegou ao fim"
  grep -v "^$" "$OUT/velocidade.err" 2>/dev/null | cut -c1-600 | head -20
  exit 1
fi

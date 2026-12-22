#!/bin/bash
# Tira as capturas de tela do app em modo demonstração (usado pelo CI).
# Uso: scripts/capturas.sh <app> <pasta de saída> [poucas]
#
# Cada captura gera a janela desenhada pelo próprio app (<tela>.png) e a foto da
# tela de verdade, com o vidro (<tela>.screen.png). Com "poucas", só as telas
# principais, para a segunda versão do macOS.
set -uo pipefail
APP="$1"
OUT="$2"
FEW="${3:-}"
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

shoot() {
  local name=$1; shift
  local png="$OUT/$name.png" ready="" pid=""
  # Abre pelo LaunchServices (como um clique no Finder).
  open -n "$APP" --args --demo "$@" --snapshot "$png"
  for _ in $(seq 1 60); do
    if [[ -f "$png.ready" ]]; then ready=1; break; fi
    sleep 0.5
  done
  pid=$(pgrep -nf "$PROCESS" || true)
  if [[ -n "$ready" ]]; then
    screencapture -x -o "$OUT/$name.screen.png" || echo "::warning::screencapture falhou em $name"
    touch "$png.done"
  else
    echo "::warning::A captura $name não ficou pronta"
    [[ -n "$pid" ]] && sample "$pid" 3 -file "$OUT/$name.sample.txt" >/dev/null 2>&1
    # Se o app fechou sozinho, guarda o relatório de falha do macOS.
    sleep 3
    local crash
    crash=$(ls -t "$HOME"/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1 || true)
    [[ -n "$crash" ]] && cp "$crash" "$OUT/$name.crash.ips"
  fi
  for _ in $(seq 1 30); do
    pgrep -f "$PROCESS" >/dev/null || break
    sleep 0.3
  done
  pkill -f "$PROCESS" || true
  sleep 0.5
}

# Muda o tamanho da tela da máquina do CI. Sem esse tamanho, a janela é
# desenhada nele do mesmo jeito (só a foto da tela fica cortada).
screen() { swift "$HERE/tela.swift" "$1" "$2" || true; }

main=(home session review import)
if [[ -n "$FEW" ]]; then
  for name in "${main[@]}" progress profiles settings; do shoot "$name" --screen "$name"; done
  exit 0
fi

# Janela pequena: o menor tamanho em que o app precisa funcionar bem.
for name in home session several selection edit lightroom progress done import import-options \
            profiles precision scenes preview review update training training-hud \
            settings settings-analysis settings-data shortcuts; do
  shoot "$name" --screen "$name"
done
shoot home-dark --screen home --appearance dark
shoot session-dark --screen session --appearance dark

# O tamanho do MacBook Pro 14" e uma tela grande.
screen 1512 982
for name in "${main[@]}" selection; do shoot "$name-medium" --screen "$name" --window 1512x945; done
screen 1920 1080
for name in "${main[@]}"; do shoot "$name-large" --screen "$name" --window 1920x1050; done

# Ícone como o Finder mostra.
swift -e 'import AppKit; let i = NSWorkspace.shared.icon(forFile: CommandLine.arguments[1]); i.size = NSSize(width: 512, height: 512); let r = NSBitmapImageRep(data: i.tiffRepresentation!)!; try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))' "$APP" "$OUT/icon.png" || true
ls -la "$OUT"

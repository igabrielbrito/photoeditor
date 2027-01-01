#!/bin/bash
# Tira as capturas de tela do app em modo demonstração (usado pelo CI).
# Uso: scripts/capturas.sh <app> <pasta de saída> [poucas]
#
# Cada captura gera a janela desenhada pelo próprio app (<tela>.png) e a foto da
# tela de verdade, com o vidro (<tela>.screen.png). Com "poucas", só as telas
# principais, para a segunda versão do macOS. Com ICONES=1, também os ícones em
# cada aparência do sistema (demora; só faz falta quando eles mudam).
set -uo pipefail
APP="$1"
OUT="$2"
FEW="${3:-}"
EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist")
PROCESS="$APP/Contents/MacOS/$EXE"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
# Sem a janela "fechou inesperadamente" do macOS por cima das próximas telas.
defaults write com.apple.CrashReporter DialogType none

# Em português, mesmo com o Mac do GitHub em inglês.
LANGUAGE="(pt-BR)"

shoot() {
  local name=$1; shift
  local png="$OUT/$name.png" ready="" pid=""
  # Abre pelo LaunchServices (como um clique no Finder).
  open -n "$APP" --args -AppleLanguages "$LANGUAGE" --demo "$@" --snapshot "$png"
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

# As telas que não param de mexer esperam um tempo fixo.
slow() { case "$1" in progress|training|training-hud) echo "--snapshot-delay 6" ;; esac; }

# Muda o tamanho da tela da máquina do CI (a janela ocupa a tela toda).
screen() { swift "$HERE/tela.swift" "$1" "$2" || echo "::warning::A tela não mudou para $1×$2"; }

main=(home session review import)
if [[ -n "$FEW" ]]; then
  for name in "${main[@]}" board part coverage event-profile timeline lanes clocks picks report report-all conclude concluded edit progress profiles exports settings settings-review; do shoot "$name" --screen "$name" $(slow "$name"); done
  LANGUAGE="(en)"
  for name in session board settings; do shoot "$name-en" --screen "$name"; done
  exit 0
fi

# Janela pequena: o menor tamanho em que o app precisa funcionar bem.
for name in home lesson first session board part coverage event-profile timeline lanes several selection edit lightroom progress done \
            clocks picks report report-all conclude concluded import import-options \
            profiles precision scenes exports preview review review-edit update training training-hud \
            settings settings-review settings-analysis settings-data shortcuts; do
  shoot "$name" --screen "$name" $(slow "$name")
done
shoot home-dark --screen home --appearance dark
shoot timeline-dark --screen timeline --appearance dark
shoot exports-dark --screen exports --appearance dark

# Em inglês.
LANGUAGE="(en)"
for name in "${main[@]}" board timeline selection edit clocks report conclude exports settings; do shoot "$name-en" --screen "$name"; done
LANGUAGE="(pt-BR)"

# Perto do tamanho do MacBook Pro 14" e uma tela grande.
screen 1600 900
for name in "${main[@]}" board timeline lanes selection; do shoot "$name-medium" --screen "$name"; done
screen 1920 1080
for name in "${main[@]}"; do shoot "$name-large" --screen "$name"; done

[[ -n "${ICONES:-}" ]] || { ls -la "$OUT"; exit 0; }

# Ícone como o Finder mostra.
swift -e 'import AppKit; let i = NSWorkspace.shared.icon(forFile: CommandLine.arguments[1]); i.size = NSSize(width: 512, height: 512); let r = NSBitmapImageRep(data: i.tiffRepresentation!)!; try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))' "$APP" "$OUT/icon.png" || true

# Os dois ícones nas aparências do sistema (normal, escura, clara e tingida).
TOOL=$(find "$(xcode-select -p)/../Applications/Icon Composer.app" -type f \( -name ictool -o -name icontool \) 2>/dev/null | head -1)
for icon in AppIcon AppIconDev; do
  [[ -n "$TOOL" ]] || { echo "::warning::Não achei a ferramenta do Icon Composer"; break; }
  for look in Default Dark ClearLight ClearDark TintedLight TintedDark; do
    layers="$HERE/../App/Resources/$icon.icon" png="$OUT/icon-$icon-$look.png"
    "$TOOL" "$layers" --export-image --output-file "$png" --platform macOS --rendition "$look" \
      --width 512 --height 512 --scale 1 > "$OUT/icon-tool.log" 2>&1
    code=$?
    # Nas versões antigas da ferramenta, o comando é outro.
    [[ -f "$png" ]] || "$TOOL" "$layers" --export-preview macOS "$look" 512 512 1 "$png" >> "$OUT/icon-tool.log" 2>&1
    [[ -f "$png" ]] || { echo "::warning::O ícone $icon não saiu em $look (saída $code e $?)"; tail -3 "$OUT/icon-tool.log"; }
  done
done

# E no Dock de verdade, em cada aparência.
defaults write com.apple.dock persistent-apps -array
defaults write com.apple.dock tilesize -int 128
open -n "$APP" --args -AppleLanguages "(pt-BR)" --demo --screen home
sleep 3
for look in RegularLight RegularDark ClearLight ClearDark TintedLight TintedDark; do
  defaults write -g AppleIconAppearanceTheme "$look"
  killall Dock
  sleep 2.5
  screencapture -x -o -R 360,860,1200,220 "$OUT/dock-$look.screen.png" || true
done
defaults delete -g AppleIconAppearanceTheme
killall Dock
pkill -f "$PROCESS" || true
ls -la "$OUT"

#!/bin/bash
# Confere no Linux se as telas do app compilam, sem esperar um Mac do GitHub.
#
# As declarações de scripts/tipos fazem o papel do SwiftUI e do AppKit: pegam
# nome errado, parâmetro que falta, tipo trocado, `switch` incompleto e tudo o
# que depende do nosso código. Não garantem que a Apple tem aquela API com
# aquele jeito: isso quem diz é a compilação no Mac.
#
#   bash scripts/confere_tipos.sh [pasta-de-trabalho]
set -euo pipefail
cd "$(dirname "$0")/.."
raiz=$PWD
obra=${1:-$raiz/.build-tipos}
pacote=${PACOTE:-$obra/pacote}
mkdir -p "$obra/modulos" "$obra/fontes"

# 1. O núcleo e o modelo do app, compilados de verdade.
swift build --package-path Packages/PhotoEditorCore --scratch-path "$pacote" --target PhotoEditorModel >"$obra/pacote.txt" 2>&1 || { cat "$obra/pacote.txt"; exit 1; }
modulos=$(find "$pacote" -type d -path '*debug/Modules' | head -1)

# 2. As declarações, uma para cada framework.
declara() { # nome, arquivos...
  local nome=$1; shift
  local novo=0 f
  for f in "$@"; do [ "$f" -nt "$obra/modulos/$nome.swiftmodule" ] && novo=1; done
  [ $novo = 0 ] && return 0
  swiftc -emit-module -module-name "$nome" -parse-as-library -swift-version 5 -suppress-warnings \
    -I "$obra/modulos" -emit-module-path "$obra/modulos/$nome.swiftmodule" "$@"
}
declara AppKit scripts/tipos/AppKit.swift
declara QuartzCore scripts/tipos/QuartzCore.swift
declara UniformTypeIdentifiers scripts/tipos/UniformTypeIdentifiers.swift
declara SwiftUI scripts/tipos/SwiftUI.swift scripts/tipos/SwiftUIModifiers.swift
declara TipKit scripts/tipos/TipKit.swift

# 3. O app, menos o que fala direto com o macOS (declarado em Fora.swift).
fora='Services/(App|Edit|ICloud|Mac|Photo|System|Updater|Window)|Glow/|Support/SampleImages.swift'
fontes=()
while IFS= read -r arquivo; do
  copia="$obra/fontes/${arquivo//\//__}"
  # O Linux não tem Objective-C nem a macro @Entry: troca por algo equivalente.
  sed -E -e 's/#selector\([^()]*\(_:\)\)/Selector("acao")/g' -e 's/#selector\([^()]*\)/Selector("acao")/g' \
         -e 's/@objc //' -e 's/^( *)@Entry var ([A-Za-z]+): (.*)$/\1var \2: \3 { get { nil } set {} }/' "App/Sources/$arquivo" >"$copia.novo"
  cmp -s "$copia.novo" "$copia" || cp "$copia.novo" "$copia"
  fontes+=("$copia")
done < <(cd App/Sources && find . -name '*.swift' | sed 's|^\./||' | grep -Ev "$fora" | sort)
fontes+=("$raiz/scripts/tipos/Fora.swift")

# Os dois canais: o Dev (com os comandos de teste) e o de produção.
confere() { # nome, opções...
  local nome=$1; shift
  swiftc -typecheck -module-name PhotoEditor -swift-version 5 "$@" -I "$obra/modulos" -I "$modulos" "${fontes[@]}" >"$obra/saida-$nome.txt" 2>&1
}
confere dev -D DEMO & dev=$!
confere producao & producao=$!
certo=1
wait $dev || certo=0
wait $producao || certo=0
if [ $certo = 1 ]; then
  echo "Tipos conferidos: $((${#fontes[@]} - 1)) arquivos do app, nenhum erro."
else
  # Mostra o caminho do arquivo de verdade.
  sed -E "s|$obra/fontes/||; s|__|/|g" "$obra"/saida-{dev,producao}.txt | grep -E "error:" | sort -u
  echo "Tudo em $obra/saida-dev.txt e $obra/saida-producao.txt"
  exit 1
fi

#!/bin/bash
# Confere se todos os textos do app estão em português e em inglês
# (ver scripts/textos/Textos.swift). Rode depois de scripts/confere_tipos.sh,
# com a mesma pasta de trabalho.
#
#   bash scripts/textos.sh [pasta-de-trabalho] [lista.json]
set -euo pipefail
cd "$(dirname "$0")/.."
obra=${1:-$PWD/.build-tipos}
programa=$obra/textos
fonte=scripts/textos/Textos.swift
if [ ! -x "$programa" ] || [ "$fonte" -nt "$programa" ]; then
  # O SwiftSyntax que já vem com o compilador.
  host=$(dirname "$(dirname "$(readlink -f "$(command -v swiftc)")")")/lib/swift/host
  swiftc -O "$fonte" -o "$programa" -I "$host" -L "$host" -lSwiftSyntax -lSwiftParser -Xlinker -rpath="$host"
fi
"$programa" "$obra" ${2:+"$2"}

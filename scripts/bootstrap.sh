#!/bin/bash
# Prepara o projeto para abrir no Xcode.
#   ./scripts/bootstrap.sh          → gera PhotoEditor.xcodeproj e abre no Xcode
#   ./scripts/bootstrap.sh --test   → também roda os testes do núcleo
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null; then
  echo "Instalando XcodeGen (precisa do Homebrew)…"
  brew install xcodegen
fi

xcodegen generate

if [[ "${1:-}" == "--test" ]]; then
  swift test --package-path Packages/PhotoEditorCore
fi

open PhotoEditor.xcodeproj

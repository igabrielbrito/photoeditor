#!/bin/bash
# Publica o app compilado: um push em `develop` troca o arquivo da pré-release
# "dev"; uma tag vX.Y.Z vira uma release (usado por publica.yml).
# Uso: scripts/publica.sh <arquivo.zip> <sdk26|sdk27>
set -euo pipefail
ZIP="$1"
SUFFIX="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
# PhotoEditor-Dev-0.12.0-build90-sdk27.zip
NAME=$(basename "$ZIP" .zip)
BUILD=$(sed -E 's/.*-build([0-9]+)-.*/\1/' <<<"$NAME")
VERSION=$(sed -E 's/.*-([0-9]+\.[0-9]+\.[0-9]+)-build.*/\1/' <<<"$NAME")
NOTES=$(mktemp)
"$HERE/novidades.sh" "$VERSION" > "$NOTES"

if [[ "$GITHUB_REF" == refs/tags/v* ]]; then
  TAG="${GITHUB_REF#refs/tags/}"
  gh release view "$TAG" >/dev/null 2>&1 || gh release create "$TAG" --title "PhotoEditor $VERSION" --notes-file "$NOTES" || true
  gh release upload "$TAG" "$ZIP" --clobber
  exit 0
fi

gh release view dev >/dev/null 2>&1 || gh release create dev --prerelease --target "$GITHUB_SHA" \
  --title "PhotoEditor Dev" --notes "Última versão de desenvolvimento." || true
gh release upload dev "$ZIP" --clobber
# Só com o novo publicado sai o anterior deste SDK (e os de formato antigo, sem
# sufixo): se o envio falhar, a página não fica vazia.
gh release view dev --json assets -q '.assets[].name' | while read -r asset; do
  [[ "$asset" == "$(basename "$ZIP")" ]] && continue
  if [[ "$asset" == *"-$SUFFIX.zip" || "$asset" != *"-sdk"* ]]; then
    gh release delete-asset dev "$asset" -y || true
  fi
done
cat >> "$NOTES" <<NOTAS

---

Última versão de desenvolvimento (branch develop, commit ${GITHUB_SHA::7}). Use o arquivo **-sdk27** (compilado com o SDK do macOS 27); o **-sdk26** é a alternativa caso o build do macOS 27 ainda não tenha saído. Instala ao lado da versão de produção, com dados separados.
NOTAS
gh release edit dev --title "PhotoEditor Dev $VERSION (build $BUILD)" --notes-file "$NOTES"

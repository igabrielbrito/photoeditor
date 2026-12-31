#!/bin/bash
# O texto de uma versão publicada, tirado do CHANGELOG.md.
# Uso: scripts/novidades.sh <versão>
#
# Vale a seção "## [versão]" ou, antes de ela existir, cada bloco "### Título
# (versão)" de "Não lançado". O app mostra o que vem depois de "## O que mudou"
# (ver `ReleaseNote.read`), então o título precisa ser exatamente esse.
set -euo pipefail
version="$1"
changelog="$(dirname "$0")/../CHANGELOG.md"

notes=$(awk -v version="$version" '
  /^## / {
    section = index($0, "## [" version "]") == 1
    inside = 0
    next
  }
  section { print; next }
  /^### / {
    mark = " (" version ")"
    at = length($0) - length(mark) + 1
    inside = at > 0 && substr($0, at) == mark
    if (inside) print substr($0, 1, at - 1)
    next
  }
  inside { print }
' "$changelog" | cat -s)

if ! grep -q "[^[:space:]]" <<<"$notes"; then
  echo "O CHANGELOG.md não tem novidades da versão $version" >&2
  exit 1
fi
printf '## O que mudou\n\n%s\n' "$notes"

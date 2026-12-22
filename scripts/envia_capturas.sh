#!/bin/bash
# Guarda as capturas de tela num branch próprio, sempre com um commit só.
# São para conferir o visual: se o GitHub não aceitar, avisa e segue, para não
# segurar uma versão que passou nos testes.
# Uso: GH_TOKEN=… scripts/envia_capturas.sh <pasta> <branch> <mensagem>
set -uo pipefail
cd "$1" || exit 0
[[ -n "$(ls -A .)" ]] || exit 0
rm -rf .git ./*.log
git init -q
git checkout -q -b "$2"
git add .
git -c user.name="github-actions" -c user.email="github-actions@users.noreply.github.com" commit -qm "$3"
for pause in 5 20 0; do
  git push -qf "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" "$2" && exit 0
  sleep "$pause"
done
echo "::warning::As capturas não foram enviadas para o branch $2"
exit 0

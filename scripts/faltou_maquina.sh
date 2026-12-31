#!/bin/bash
# O trabalho deste nome não rodou porque o GitHub não tinha um Mac livre? Escreve
# "again=true" só nesse caso: um erro de verdade ou um cancelamento não se repete.
# Uso: scripts/faltou_maquina.sh "macOS 27" (com GH_TOKEN; usado por build.yml)
set -euo pipefail
run="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
job=$(gh api "$run/attempts/${GITHUB_RUN_ATTEMPT:-1}/jobs?per_page=100" --jq ".jobs[] | select(.name == \"$1 / Build\") | .id" | head -1)
[[ -n "$job" ]] || { echo "again=false"; echo "Não achei o trabalho $1" >&2; exit 0; }
notes=$(gh api "repos/$GITHUB_REPOSITORY/check-runs/$job/annotations" --jq '.[].message')
echo "$notes" >&2
if grep -q "not acquired by Runner" <<<"$notes"; then echo "again=true"; else echo "again=false"; fi

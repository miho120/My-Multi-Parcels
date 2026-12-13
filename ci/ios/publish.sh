#!/bin/bash
# Publikuje wyniki builda (build/ci/) w gałęzi ci-results, w katalogu latest/.
# Gałąź jest za każdym razem tworzona od zera — nie rośnie z historią zrzutów ekranu.
set -euo pipefail
cd "$(dirname "$0")/../.."
SOURCE="$PWD/build/ci"
[ -d "$SOURCE" ] || { echo "Brak wyników do publikacji"; exit 0; }
WORK="$(mktemp -d)"
mkdir -p "$WORK/latest"
cp -R "$SOURCE/." "$WORK/latest/"
echo "${GITHUB_SHA:-unknown}" > "$WORK/latest/SHA"
echo "${GITHUB_RUN_ID:-0}" > "$WORK/latest/RUN_ID"
cd "$WORK"
git init -q
git checkout -q --orphan ci-results
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add -A
git commit -q -m "Wyniki CI dla ${GITHUB_SHA:-unknown}"
git push -q --force "https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" ci-results
echo "Opublikowano wyniki w gałęzi ci-results"

#!/usr/bin/env bash
# Generate a reviewable release entry offline on a clean GitHub-hosted Linux runner.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d "$RUNNER_TEMP/release-notes.XXXXXXXX")"
dest="$RUNNER_TEMP/notes"
mkdir -p "$dest"

if [[ "$PREVIEW" == true ]]; then
    printf '1.2.3 ios,android\n' > "$work/plan"
    printf '%s\n' 'Skanowanie kodu kreskowego z etykiety przy dodawaniu paczki' \
        'Cofanie ręcznego oznaczenia odbioru paczki' > "$work/highlights"
else
    python3 tools/release_history.py plan --version "$VERSION" --platforms "$PLATFORMS" > "$work/plan"
    if [[ ! -s "$work/plan" ]]; then
        echo "Wersje mają już wpisy. Numer kompilacji nie zmienia historii."
        exit 0
    fi
fi

# Prepare input before downloading weights. Only short feature titles are passed to the model.
while read -r version platforms; do
    if [[ "$PREVIEW" == true ]]; then
        cp "$work/highlights" "$work/$version.txt"
    elif [[ -n "$HIGHLIGHTS" ]]; then
        printf '%s\n' "$HIGHLIGHTS" > "$work/$version.txt"
    else
        python3 tools/release_history.py changes --platforms "$platforms" > "$work/$version.txt"
    fi
done < "$work/plan"

curl --fail --location --retry 3 --silent --show-error \
    'https://github.com/ollama/ollama/releases/download/v0.40.22/ollama-linux-amd64.tar.zst' -o "$work/ollama.tar.zst"
echo "6145ff43ff5238ad5ff4ddec271f45ab87e6f068dd6be8c288b95417e78c4bc2  $work/ollama.tar.zst" | sha256sum -c -
tar --zstd -xf "$work/ollama.tar.zst" -C "$work" --exclude='*cuda_v*' --exclude='*vulkan*' --exclude='*rocm*'
test -x "$work/bin/ollama" && test -x "$work/lib/ollama/llama-server"
export OLLAMA_NO_CLOUD=1 OLLAMA_HOST=127.0.0.1:11434 OLLAMA_MODELS="$work/models" OLLAMA_NUM_PARALLEL=1
"$work/bin/ollama" serve > "$work/runtime.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
curl -fsS --retry 12 --retry-connrefused --retry-delay 2 http://127.0.0.1:11434/api/tags >/dev/null
"$work/bin/ollama" pull qwen3:4b > "$work/pull.log" 2>&1 || { echo "Nie udało się pobrać modelu."; exit 1; }
curl -fsS http://127.0.0.1:11434/api/tags | jq -e \
    '.models | any(.name == "qwen3:4b" and .digest == "359d7dd4bcdab3d86b87d73ac27966f4dbb9f5efdfcc75d34a8764a09474fae7")' >/dev/null

while read -r version platforms; do
    echo "Przygotowuję teksty wydania $version ($platforms)."
    python3 tools/write_release_notes.py --version "$version" --platforms "$platforms" \
        --changes "$work/$version.txt" --output "$dest/$version.json"
done < "$work/plan"
echo "generated=true" >> "$GITHUB_OUTPUT"

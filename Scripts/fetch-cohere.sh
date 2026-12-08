#!/bin/sh
# Optional: puts Cohere Transcribe 2 Nano into Models/CohereNano for the "Higher accuracy" speech setting
# (docs/cohere-prototype.md). Downloads it at a pinned revision, makes the 4-bit build with a pinned
# mlx-audio (the conversion is byte-for-byte reproducible) and checks the result against
# Models/cohere-checksums.sha256. Builds without it still work; the setting then stays on Standard.
# Needs Python 3 and about 2 GB of temporary space; the model is git-ignored.
set -eu

cd "$(dirname "$0")/.."
repo="CohereLabs/cohere-transcribe-2.0-nano"
revision="5c711e69110b7a9759876fe2e1ad4d831ab7bdc8"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

python3 -m venv "$work/venv"
"$work/venv/bin/python" -m pip install --quiet "mlx-audio==0.6.10"
for file in config.json generation_config.json processor_config.json special_tokens_map.json \
    tokenizer.json tokenizer_config.json model.safetensors; do
    curl --fail --location --silent --show-error --retry 3 --max-time 900 \
        -o "$work/bf16/$file" --create-dirs "https://huggingface.co/$repo/resolve/$revision/$file"
done
"$work/venv/bin/python" -m mlx_audio.convert --hf-path "$work/bf16" --mlx-path "$work/4bit" -q --q-bits 4 >/dev/null

mkdir -p Models/CohereNano
cp "$work/4bit/config.json" "$work/4bit/tokenizer.json" "$work/4bit/model.safetensors" Models/CohereNano/

if [ "${1:-}" = "--write-checksums" ]; then
    (cd Models && shasum -a 256 CohereNano/* > cohere-checksums.sha256)
    echo "Wrote Models/cohere-checksums.sha256"
else
    (cd Models && shasum -a 256 --check --quiet cohere-checksums.sha256)
    echo "Cohere model ready in Models/CohereNano"
fi

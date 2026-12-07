#!/bin/sh
# Downloads the language-detection model that ships inside the app, at pinned revisions, and checks every
# file against Models/checksums.sha256. Run once after cloning; the files are git-ignored.
# Bundling it means users' phones never contact Hugging Face; only this machine does.
set -eu

cd "$(dirname "$0")/.."
model_repo="argmaxinc/whisperkit-coreml"
model_revision="0f63a7800b00dd0226abd051b906c246e1907482"
tokenizer_repo="openai/whisper-tiny"
tokenizer_revision="169d4a4341b33bc18d8881c4b69c2e104e1cc0af"
variant="openai_whisper-tiny"
target="Models/WhisperTiny"

model_files="
AudioEncoder.mlmodelc/analytics/coremldata.bin
AudioEncoder.mlmodelc/coremldata.bin
AudioEncoder.mlmodelc/metadata.json
AudioEncoder.mlmodelc/model.mil
AudioEncoder.mlmodelc/model.mlmodel
AudioEncoder.mlmodelc/weights/weight.bin
MelSpectrogram.mlmodelc/analytics/coremldata.bin
MelSpectrogram.mlmodelc/coremldata.bin
MelSpectrogram.mlmodelc/metadata.json
MelSpectrogram.mlmodelc/model.mil
MelSpectrogram.mlmodelc/weights/weight.bin
TextDecoder.mlmodelc/analytics/coremldata.bin
TextDecoder.mlmodelc/coremldata.bin
TextDecoder.mlmodelc/metadata.json
TextDecoder.mlmodelc/model.mil
TextDecoder.mlmodelc/model.mlmodel
TextDecoder.mlmodelc/weights/weight.bin
config.json
generation_config.json
"
tokenizer_files="
tokenizer.json
tokenizer_config.json
special_tokens_map.json
added_tokens.json
"

fetch() {
    mkdir -p "$(dirname "$target/$2")"
    if [ ! -f "$target/$2" ]; then
        curl --fail --location --silent --show-error --retry 3 --max-time 300 -o "$target/$2" "$1"
    fi
}

for file in $model_files; do
    fetch "https://huggingface.co/$model_repo/resolve/$model_revision/$variant/$file" "$file"
done
for file in $tokenizer_files; do
    fetch "https://huggingface.co/$tokenizer_repo/resolve/$tokenizer_revision/$file" "$file"
done

if [ "${1:-}" = "--write-checksums" ]; then
    (cd "$target" && find . -type f ! -name .DS_Store | sort | xargs shasum -a 256) > Models/checksums.sha256
    echo "Wrote Models/checksums.sha256"
else
    (cd "$target" && shasum -a 256 --check --quiet ../checksums.sha256)
    echo "Language-detection model ready in $target"
fi

#!/bin/sh
# For the Cohere prototype only (docs/cohere-prototype.md): downloads Cohere Transcribe 2 Nano at a pinned
# revision, makes the 4-bit build with a pinned mlx-audio, and makes the probe's two test clips. Checks
# the results against Packages/CohereTranscribe/Probe/checksums.sha256. Needs Python 3 and about 2 GB of
# temporary space; the outputs are git-ignored.
set -eu

cd "$(dirname "$0")/.."
repo="CohereLabs/cohere-transcribe-2.0-nano"
revision="5c711e69110b7a9759876fe2e1ad4d831ab7bdc8"
probe="Packages/CohereTranscribe/Probe"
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

mkdir -p "$probe/Model" "$probe/Clips"
cp "$work/4bit/config.json" "$work/4bit/tokenizer.json" "$work/4bit/model.safetensors" "$probe/Model/"
say -v Samantha -o "$work/en.aiff" "Please ask Thibault whether the train to Busan leaves at seven fifteen tomorrow morning."
say -v Yuna -o "$work/ko.aiff" "내일 아침 일곱 시 십오 분에 부산으로 가는 기차가 출발하는지 물어봐 주세요."
for language in en ko; do
    afconvert -f WAVE -d LEI16@16000 -c 1 "$work/$language.aiff" "$probe/Clips/$language.wav"
done

if [ "${1:-}" = "--write-checksums" ]; then
    (cd "$probe" && shasum -a 256 Model/* > checksums.sha256)
    echo "Wrote $probe/checksums.sha256"
else
    (cd "$probe" && shasum -a 256 --check --quiet checksums.sha256)
    echo "Cohere model ready in $probe/Model"
fi

"""Usage: python cohere.py MODEL LANGUAGE PATHS OUTPUT
LANGUAGE is "ko", "en" or "auto". Loads the model once, warms it up on the first clip, then writes one
transcript per line to OUTPUT and per-clip "transcribe_ms<TAB>audio_seconds" to OUTPUT.ms."""
import sys, time
import mlx.core as mx
import soundfile
from mlx_audio.stt import load

model_id, language, paths_file, output = sys.argv[1:5]
paths = [p for p in open(paths_file).read().split('\n') if p]
start = time.monotonic()
model = load(model_id)
load_ms = (time.monotonic() - start) * 1000
model.generate(paths[0], language=language, transcript_mode='clean')
texts, rows = [], []
for path in paths:
    seconds = soundfile.info(path).duration
    start = time.monotonic()
    result = model.generate(path, language=language, transcript_mode='clean')
    rows.append('%.1f\t%.2f' % ((time.monotonic() - start) * 1000, seconds))
    texts.append(result.text.strip().replace('\n', ' '))
open(output, 'w').write('\n'.join(texts))
open(output + '.ms', 'w').write('\n'.join(rows))
print(f'{output}: load {load_ms:.0f} ms, peak memory {mx.get_peak_memory() / 1e9:.2f} GB')

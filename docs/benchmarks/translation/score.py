import sacrebleu

refs = {'ko-en': 'en200.txt', 'en-ko': 'ko200.txt'}
for direction, path in refs.items():
    reference = [line for line in open(path).read().split('\n') if line]
    for system in ['apple', 'gemma']:
        hypotheses = open(f'{system}.{direction}.txt').read().split('\n')
        assert len(hypotheses) == len(reference), (system, direction)
        chrf = sacrebleu.corpus_chrf(hypotheses, [reference], word_order=2).score
        bleu = sacrebleu.corpus_bleu(hypotheses, [reference], tokenize='flores200').score
        print(f'{direction} {system:6} chrF++ {chrf:5.1f}  spBLEU {bleu:5.1f}')

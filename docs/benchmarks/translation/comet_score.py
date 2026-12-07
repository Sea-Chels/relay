def main():
    from comet import download_model, load_from_checkpoint

    model = load_from_checkpoint(download_model('Unbabel/wmt22-comet-da'))
    sources = {'ko-en': ('ko200.txt', 'en200.txt'), 'en-ko': ('en200.txt', 'ko200.txt')}
    for direction, (src_path, ref_path) in sources.items():
        src = [line for line in open(src_path).read().split('\n') if line]
        ref = [line for line in open(ref_path).read().split('\n') if line]
        scores = {}
        for system in ['apple', 'gemma']:
            hyp = open(f'{system}.{direction}.txt').read().split('\n')
            data = [{'src': s, 'mt': h, 'ref': r} for s, h, r in zip(src, hyp, ref)]
            out = model.predict(data, batch_size=16, gpus=0, num_workers=1, progress_bar=False)
            scores[system] = out.scores
            print(f'{direction} {system:6} COMET {out.system_score * 100:5.1f}')
        wins = sum(g > a for a, g in zip(scores['apple'], scores['gemma']))
        print(f'{direction} Gemma scored higher on {wins} of {len(src)} sentences')


if __name__ == '__main__':
    main()

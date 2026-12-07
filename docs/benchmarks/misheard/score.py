import re, sys, itertools
def norm_en(t): return re.sub(r"[^a-z0-9' ]", " ", t.lower().replace("-", " ")).split()
def norm_ko(t): return [c for c in re.sub(r"[^\w]", "", t)]
def ed(a, b):
    d = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        p, d[0] = d[0], i
        for j, y in enumerate(b, 1):
            p, d[j] = d[j], min(d[j] + 1, d[j-1] + 1, p + (x != y))
    return d[len(b)]
rows = []
for lang, norm in (("en", norm_en), ("ko", norm_ko)):
    refs = [l.strip() for l in open(f"sentences.{lang}.txt") if l.strip()]
    for noise in ("clean", "10", "5", "0"):
        for ref, line in zip(refs, open(f"results/{lang}.{noise}.out")):
            mean, low, text = line.rstrip("\n").split("\t", 2)
            r, h = norm(ref), norm(text)
            rows.append((lang, noise, float(mean), float(low), ed(r, h) / max(len(r), 1), text))
# "misheard": error rate above 15% (WER for English, CER for Korean)
BAD = 0.15
for lang in ("en", "ko", "all"):
    sel = [r for r in rows if lang == "all" or r[0] == lang]
    bad = sum(r[4] > BAD for r in sel)
    print(f"\n{lang}: {len(sel)} clips, {bad} misheard (> {BAD:.0%} errors)")
    for name, idx in (("mean", 2), ("min", 3)):
        best = []
        for cut in [x / 100 for x in range(40, 100, 2)]:
            flagged = [r for r in sel if r[idx] < cut]
            tp = sum(r[4] > BAD for r in flagged)
            prec = tp / len(flagged) if flagged else 1
            rec = tp / bad if bad else 1
            best.append((cut, len(flagged), tp, prec, rec))
        for cut, n, tp, prec, rec in best:
            if cut in (0.5, 0.6, 0.7, 0.75, 0.8, 0.84, 0.86, 0.88, 0.9, 0.92):
                print(f"  {name} < {cut:.2f}: flags {n:3d}, of them misheard {tp:3d}  precision {prec:.2f} recall {rec:.2f}")
if len(sys.argv) > 1:
    for r in sorted(rows, key=lambda r: r[2]):
        print(f"{r[0]} {r[1]:>5} mean {r[2]:.2f} min {r[3]:.2f} err {r[4]:.2f}  {r[5][:70]}")

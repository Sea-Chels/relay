import json, sys, time, urllib.request, jinja2
src, tgt, inp, out = sys.argv[1:5]
env = jinja2.Environment()
env.globals['raise_exception'] = lambda m: (_ for _ in ()).throw(Exception(m))
tpl = env.from_string(open('template.jinja').read())
res, ms, tps = [], [], []
for line in open(inp).read().split('\n'):
    if not line: continue
    prompt = tpl.render(messages=[{'role': 'user', 'content': [{'type': 'text', 'source_lang_code': src, 'target_lang_code': tgt, 'text': line}]}],
                        bos_token='', add_generation_prompt=True)
    body = json.dumps({'prompt': prompt, 'n_predict': 400, 'temperature': 0, 'cache_prompt': False}).encode()
    start = time.monotonic()
    r = json.load(urllib.request.urlopen(urllib.request.Request('http://localhost:8642/completion', body, {'Content-Type': 'application/json'}), timeout=120))
    ms.append((time.monotonic() - start) * 1000)
    tps.append(r['timings']['predicted_per_second'])
    res.append(r['content'].strip().replace('\n', ' '))
open(out, 'w').write('\n'.join(res))
open(out + '.ms', 'w').write('\n'.join('%.1f' % m for m in ms))
s = sorted(ms); t = sorted(tps)
print(out, 'median %.0f ms, p90 %.0f ms, %.0f tokens/s' % (s[len(s)//2], s[int(len(s)*.9)], t[len(t)//2]))

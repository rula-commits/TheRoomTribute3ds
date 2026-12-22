import sys, re, csv, json
from collections import Counter, defaultdict
src = open(sys.argv[1], encoding='utf-8', errors='replace').read().splitlines()
I = json.load(open(sys.argv[2]))['functions']; R = list(csv.DictReader(open(sys.argv[3])))
fam = lambda n: re.sub(r'\d+[a-z]?$', '', n)
famroom = defaultdict(Counter)
for r in R:
    if r['group'].startswith('story:') and '+' not in r['group']: famroom[fam(r['function'])][r['group'][6:]] += 1
for r in R:
    r['how'] = 'trigger'
    if r['group'] in ('ui', 'unreached'):
        f = I[r['function']]; body = '\n'.join(src[f['start']-1:f['end']])
        scr = Counter(re.findall(r'screen\s*==\s*"([a-z0-9]+)"', body))
        if len(scr) == 1: r['group'] = 'story:' + next(iter(scr)); r['how'] = 'screen check'
        elif famroom[fam(r['function'])]:
            r['group'] = 'story:' + famroom[fam(r['function'])].most_common(1)[0][0]; r['how'] = 'name family'
        elif r['group'] == 'ui' and not re.search(r'\d$', r['function']): r['group'] = 'engine'; r['how'] = 'shared, UI-triggered'
        elif r['group'] == 'ui': r['group'] = 'story:unknown'; r['how'] = 'UI-triggered chain'
with open(sys.argv[4], 'w', newline='') as fh:
    w = csv.DictWriter(fh, fieldnames=list(R[0].keys())); w.writeheader(); w.writerows(R)
agg = defaultdict(lambda: [0, 0]); how = Counter()
for r in R:
    g = r['group']; g = g if not g.startswith('story:') else ('story (2 rooms)' if '+' in g else ('story (room unknown)' if g == 'story:unknown' else 'story (1 room)'))
    agg[g][0] += 1; agg[g][1] += int(r['code_lines']); how[r['how']] += 1
for g, (n, l) in sorted(agg.items(), key=lambda x: -x[1][1]): print(f'{g:22} {n:4} funcs {l:5} lines')
print(dict(how))
per = Counter(); perl = Counter()
for r in R:
    g = r['group']
    if g.startswith('story:') and '+' not in g: per[g[6:]] += 1; perl[g[6:]] += int(r['code_lines'])
print(len(per), 'rooms:', ', '.join(f'{k} {per[k]}/{perl[k]}' for k, _ in perl.most_common()))

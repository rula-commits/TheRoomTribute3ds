import sys, re, json, os, xml.etree.ElementTree as ET
from collections import defaultdict, Counter
dump, scripts, inv, out = sys.argv[1:5]
r = ET.parse(dump).getroot(); tags = r.find('tags')
parents = defaultdict(set)
for t in tags:
    ty = t.get('type')
    if ty == 'DefineSpriteTag':
        st = t.find('subTags')
        for s in (st if st is not None else []):
            c = s.get('characterId')
            if c and c != '0': parents[c].add(t.get('spriteId'))
    elif ty == 'DefineButton2Tag':
        for br in t.iter():
            if br.get('type') == 'BUTTONRECORD': parents[br.get('characterId')].add(t.get('buttonId'))
rp = json.load(open(sys.argv[5]))
labels = {int(k): v for k, v in rp['labels'].items()}
room_of_cid = {}
for o in rp['instances']:
    if o['nframes'] == 1 and o['depth'] <= 3 and o['first'] >= 5:
        room_of_cid[o['cid']] = labels.get(o['first'], 'frame%d' % o['first'])
ui_cids = {o['cid']: o['name'] for o in rp['instances'] if o['nframes'] > 20}
def rooms(cid, seen=None):
    seen = seen or set()
    if cid in room_of_cid: return {room_of_cid[cid]}
    if cid in ui_cids: return {'UI:' + ui_cids[cid]}
    res = set()
    for p in parents.get(cid, []):
        if p not in seen: seen.add(p); res |= rooms(p, seen)
    return res
I = json.load(open(inv)); F = I['functions']
names = {v['name'] for v in F.values()}
call_re = re.compile(r'\b(f_[A-Za-z0-9_]+|chat)\b')
trig = defaultdict(set)
for dp, _, fs in os.walk(scripts):
    for f in fs:
        p = os.path.join(dp, f); rel = os.path.relpath(p, scripts).replace(os.sep, '/')
        if '__Packages' in rel or rel.startswith('frame_3/'): continue
        top = rel.split('/')[0]
        m = re.match(r'frame_(\d+)$', top)
        if m: owner = {labels.get(int(m.group(1)), 'frame' + m.group(1))}
        else:
            mm = re.match(r'Define\w+?_(\d+)', top)
            if not mm: continue
            owner = rooms(mm.group(1)) or {'?'}
        src = open(p, encoding='utf-8', errors='replace').read()
        for n in set(call_re.findall(src)):
            if n in names:
                for o in owner: trig[n].add(o)
key_of = defaultdict(list)
for k, v in F.items(): key_of[v['name']].append(k)
reach = defaultdict(set)
for n, os_ in trig.items():
    stack = [(k, o) for k in key_of[n] for o in os_]
    while stack:
        k, o = stack.pop()
        if o in reach[k]: continue
        reach[k].add(o)
        for c in F[k]['calls']:
            for ck in key_of[c]: stack.append((ck, o))
rows = []
for k, v in F.items():
    rs = reach.get(k, set()); real = {x for x in rs if not x.startswith(('UI:', '?'))}
    if len(real) >= 3 or (len(real) <= 1 and len(v['callers']) >= 8): cls = 'engine'
    elif len(real) == 1: cls = 'story:' + next(iter(real))
    elif len(real) == 2: cls = 'story:' + '+'.join(sorted(real))
    elif rs: cls = 'ui'
    else: cls = 'unreached'
    rows.append((k, cls, v['lines'], len(v['callers']), ' '.join(sorted(rs))))
import csv
with open(out, 'w', newline='') as fh:
    w = csv.writer(fh); w.writerow(['function', 'group', 'code_lines', 'n_callers', 'reached_from']); w.writerows(sorted(rows, key=lambda r: (r[1], r[0])))
agg = defaultdict(lambda: [0, 0])
for _, c, l, _, _ in rows:
    g = c if not c.startswith('story:') else ('story (2 rooms)' if '+' in c else 'story (1 room)')
    agg[g][0] += 1; agg[g][1] += l
for g, (n, l) in sorted(agg.items(), key=lambda x: -x[1][1]): print(f'{g:18} {n:4} funcs {l:5} lines')
per = Counter(); perl = Counter()
for _, c, l, _, _ in rows:
    if c.startswith('story:') and '+' not in c: per[c[6:]] += 1; perl[c[6:]] += l
print('rooms:', len(per)); print(', '.join(f'{k} {per[k]}/{perl[k]}' for k, _ in perl.most_common()))

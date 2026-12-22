import sys, json, xml.etree.ElementTree as ET
from collections import defaultdict
root = ET.parse(sys.argv[1]).getroot()
tags = root.find('tags')
chars = {}
for t in tags:
    cid = t.get('characterId') or t.get('spriteId') or t.get('shapeId') or t.get('buttonId') or t.get('characterID')
    if cid: chars[cid] = t.get('type')
frame = 1; disp = {}; inst = defaultdict(lambda: {'frames': set()})
labels = {}
for t in tags:
    ty = t.get('type')
    if ty == 'FrameLabelTag': labels[frame] = t.get('name')
    if ty in ('PlaceObject2Tag','PlaceObject3Tag'):
        d = t.get('depth'); cid = t.get('characterId')
        if t.get('placeFlagHasCharacter') == 'true' or (cid and cid != '0'):
            disp[d] = {'cid': cid, 'name': t.get('name')}
        elif d in disp and t.get('name'): disp[d]['name'] = t.get('name')
        m = t.find('matrix')
        if m is not None and d in disp:
            disp[d]['tx'] = int(m.get('translateX', 0))/20; disp[d]['ty'] = int(m.get('translateY', 0))/20
            disp[d]['sx'] = float(m.get('scaleX', 1)) if m.get('hasScale')=='true' else 1.0
    if ty == 'RemoveObject2Tag': disp.pop(t.get('depth'), None)
    if ty == 'ShowFrameTag':
        for d, o in disp.items():
            k = (o.get('name') or '?', o['cid'], d)
            inst[k]['frames'].add(frame); inst[k]['tx'] = o.get('tx'); inst[k]['ty'] = o.get('ty'); inst[k]['sx']=o.get('sx')
        frame += 1
out = []
for (n, cid, d), v in inst.items():
    f = sorted(v['frames'])
    out.append(dict(name=n, cid=cid, kind=chars.get(cid), depth=int(d), first=f[0], last=f[-1], nframes=len(f), x=v['tx'], y=v['ty'], sx=v['sx']))
json.dump({'labels': labels, 'instances': out}, open(sys.argv[2], 'w'), indent=0)
print(len(out), 'root instances;', len(labels), 'labels; frames', frame-1)

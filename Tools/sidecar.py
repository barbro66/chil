#!/usr/bin/env python3
"""Write the transcript file the Mac app reads (video.txt) from what gen.py laid out.
Usage: sidecar.py WORK OUT.txt"""
import json, re, sys, os
W, OUT = sys.argv[1], sys.argv[2]
J = lambda n: json.load(open(os.path.join(W, n), encoding='utf8'))
d, figs, meta, conf = J('data.json'), J('figs.json'), J('meta.json'), J('conf.json')
t0 = {l['n']: l['t0'] for l in d['lines'] if l.get('kind') == 'line'}
fm = lambda t: '%d:%05.2f' % (int(t // 60), t - 60 * int(t // 60))
head = open(os.path.join(W, 'head.txt'), encoding='utf8').read().strip('\n')
out = []          # the transcript comes first; the notes (title, setting, participants, conventions, limits) follow it
for ln in open(os.path.join(W, 'transcript_body.txt'), encoding='utf8').read().split('\n'):
    m = re.match(r'^(\d{2,3})\s', ln)
    if m and int(m.group(1)) in t0: out.append(fm(t0[int(m.group(1))]) + '  ' + ln)
    elif ln.startswith('Extract ') or not ln.strip(): out.append(ln)
    else: out.append(' ' * 9 + ln)
while out and not out[-1].strip(): out.pop()
out += ['', '', head, '']
out.append('#video %s %dx%d' % (meta['name'], meta['w'], meta['h']))
for f in figs:
    out.append('#fig.%d  %s  %s  %s' % (f['n'], fm(f['t']), ','.join(str(int(x)) for x in f['box']) if f.get('box') else 'full', f['cap']))
lab = {}
for t in conf.get('tracks', []):
    name = t[1] if t[1].strip() else '? talk'
    lab[t[0]] = name; out.append('#track  %s  %s' % (name, t[2]))
for e in d.get('events', []):
    name = lab.get(e['track'], e['track'] if e['track'].strip() != 'talk' else '? talk')
    out.append('#ev  %s  %s  %s  %s' % (fm(e['t0']), fm(e['t1']), name, re.sub(r'\s{2,}', ' ', e['text'])))
open(OUT, 'w', encoding='utf8').write('\n'.join(out) + '\n')
print('wrote', OUT, len(out), 'lines')

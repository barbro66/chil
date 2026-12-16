#!/usr/bin/env python3
"""A quick transcript of the words alone, straight from the recognition pass, in the form the Mac app reads.
It is shown while the full transcript (speakers, conduct, stills) is being made.   quick.py WORK OUT.txt"""
import json, os, sys, glob
W, OUT = sys.argv[1], sys.argv[2]
meta = json.load(open(os.path.join(W, 'meta.json')))
src = os.path.join(W, 'asr_large-v3-turbo.json')
if not os.path.exists(src): src = sorted(glob.glob(os.path.join(W, 'asr_*.json')))[0]
ws = [w for w in json.load(open(src, encoding='utf8')) if w['w'].strip()]
fm = lambda t: '%d:%05.2f' % (int(t // 60), t - 60 * int(t // 60))
lines = []; cur = []
def flush():
    global cur
    if cur: lines.append((cur[0]['t0'], cur[-1]['t1'], ' '.join(w['w'] for w in cur)))
    cur = []
for w in ws:
    if cur:
        gap = w['t0'] - cur[-1]['t1']; n = sum(len(x['w']) + 1 for x in cur)
        if gap >= 0.35 or (cur[-1]['w'][-1:] in '.?!' and n > 12) or n > 72 or (cur[-1]['w'][-1:] == ',' and n > 40): flush()
    cur.append(w)
flush()
notes = ['Quick transcript of %s (%s)' % (meta['name'], fm(meta['dur'])[:-1]),
         'The words alone, from automatic recognition. No human has listened and nothing has been checked.',
         ('Speakers, embodied conduct and stills are not in this transcript.' if '--final' in sys.argv else 'Speakers, pauses in Jefferson notation, embodied conduct and stills are being added: this file is replaced when they are done.'),
         '', '(S)   speaker not yet identified']
out = ['Extract 1  Whole clip, words only  (%s-%s)' % (fm(0)[:-1], fm(meta['dur'])[:-1]), '']
n = 0; last = 0.0
for t0, t1, text in lines:
    if t0 - last >= 0.5:
        n += 1; out.append('%s  %02d        (%.1f)' % (fm(last), n, t0 - last))
    n += 1; out.append('%s  %02d  (S)   %s' % (fm(t0), n, text)); last = t1
out += ['', ''] + notes + ['']
out.append('#video %s %dx%d' % (meta['name'], meta['w'], meta['h']))
open(OUT, 'w', encoding='utf8').write('\n'.join(out) + '\n'); print('quick transcript:', n, 'lines')

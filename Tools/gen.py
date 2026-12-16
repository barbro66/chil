#!/usr/bin/env python3
"""Lay out a Mondada-style multimodal transcript from WORK/spec.py.

Usage: gen.py WORK
Reads  WORK/spec.py, WORK/meta.json, and WORK/aligned.json if present.
Writes WORK/data.json, WORK/figs.json, WORK/conf.json, WORK/transcript.txt (also printed).
See references/spec-format.md for the spec language.
"""
import json, re, sys, os
WORK = sys.argv[1]
PRE = 10                      # margin: line number + speaker
MAXW = 92                     # widest transcript line the viewer shows without sideways scrolling
META = json.load(open(os.path.join(WORK, 'meta.json')))
CLIPD = dict(title=META.get('name', 'clip'), setting='')
PARTS = []; LIMITS = []; SPEC = []; EXTRACTS = []

def CLIP(title=None, setting=''):
    if title: CLIPD['title'] = title
    CLIPD['setting'] = setting
def P(pid, desc, syms=None):
    PARTS.append(dict(id=pid, desc=desc, syms=dict(syms or {})))
def LIMIT(text): LIMITS.append(text)
def T(who, sym, a, b, text, t0, t1):
    return dict(who=who.lower(), sym=sym, a=a, b=b, text=text, t0=t0, t1=t1)
def F(a, t, cap, box=None):
    return dict(fig=0, a=a, t=t, cap=cap, box=box)
def X(title, t0, t1):
    EXTRACTS.append(dict(title=title, t0=t0, t1=t1)); SPEC.append(dict(extract=len(EXTRACTS)))
def L(t0, t1, spk, talk, *tiers):
    SPEC.append(dict(t0=t0, t1=t1, spk=spk, talk=talk, tiers=[x for x in tiers if 'fig' not in x],
                     figs=[x for x in tiers if 'fig' in x]))

def layout(line):
    toks = re.split(r'(\{\d+\})', line['talk']); pads = {}
    tiers = line['tiers']; figs = line['figs']
    for _ in range(400):
        out = ''; col = {}
        for tk in toks:
            m = re.fullmatch(r'\{(\d+)\}', tk)
            if not m: out += tk; continue
            a = int(m.group(1)); out += ' ' * pads.get(a, 0); syms = []
            for t in tiers:
                if t['a'] == a or t['b'] == a:
                    if t['sym'] not in syms: syms.append(t['sym'])
            for f in figs:
                if f['a'] == a and '#' not in syms: syms.append('#')
            for s in syms: col[(a, s)] = len(out); out += s
        bad = False
        for t in tiers:
            if isinstance(t['a'], int) and isinstance(t['b'], int):
                ca = col[(t['a'], t['sym'])]; cb = col[(t['b'], t['sym'])]; need = ca + 1 + len(t['text'])
                if need > cb: pads[t['b']] = pads.get(t['b'], 0) + (need - cb); bad = True; break
        if not bad: break
    rows = {}
    def place(key, c0, s):
        lst = rows.setdefault(key, [[]])
        for r in lst:
            if all(c0 > e[1] + 1 or c0 + len(s) - 1 < e[0] - 1 for e in r):
                r.append((c0, c0 + len(s) - 1, s)); return
        lst.append([(c0, c0 + len(s) - 1, s)])
    for t in tiers:
        key = (t['who'], t['sym']); s = t['sym']; a, b = t['a'], t['b']
        if isinstance(a, int) and isinstance(b, int):
            ca = col[(a, s)]; cb = col[(b, s)]
            place(key, ca, s + t['text'] + '-' * (cb - ca - 1 - len(t['text'])) + s)
        elif isinstance(a, int):
            place(key, col[(a, s)], s + t['text'] + ('--->>' if b == '>>' else '--->'))
        elif a == '>>':
            if isinstance(b, int):
                cb = col[(b, s)]; txt = '>>' + t['text']; txt = txt + '-' * max(0, cb - len(txt) - 1) + '>'
                place(key, 0, txt[:cb] + s if len(txt) <= cb else txt + s)
            else:
                place(key, 0, '>>' + t['text'] + '--->')
        else:
            cb = col[(b, s)]
            if cb == 0: continue
            if t['text'].startswith(','):
                r = t['text'][:cb]; place(key, 0, '-' * (cb - len(r)) + r + s)
            else:
                place(key, 0, '-' * (cb - 1) + '>' + s)
    out_rows = []; order = []
    for t in tiers:
        k = (t['who'], t['sym'])
        if k not in order: order.append(k)
    for k in order:
        for r in rows.get(k, []):
            if not r: continue
            buf = [' '] * (max(e[1] for e in r) + 1)
            for c0, c1, s in r: buf[c0:c0 + len(s)] = list(s)
            out_rows.append((k[0], ''.join(buf).rstrip()))
    if figs:
        frows = []
        for f in sorted(figs, key=lambda f: col[(f['a'], '#')]):
            c = col[(f['a'], '#')]; s = '#fig.%d' % f['fig']
            for r in frows:
                if all(c > e[0] + e[1] for e in r): r.append((c, len(s), s)); break
            else: frows.append([(c, len(s), s)])
        for r in frows:
            buf = [' '] * (max(e[0] + e[1] for e in r))
            for c, l, s in r: buf[c:c + l] = list(s)
            out_rows.append(('fig', ''.join(buf).rstrip()))
    return out, out_rows

exec(open(os.path.join(WORK, 'spec.py'), encoding='utf8').read())
_ls = [x for x in SPEC if 'extract' not in x]
assert _ls, 'spec.py has no lines'

# ---- line times from forced alignment (align.py), where the alignment is confident
_ap = os.path.join(WORK, 'aligned.json')
if os.path.exists(_ap):
    _AL = {int(k): v for k, v in json.load(open(_ap)).items()}; _prev = 0
    for i, x in enumerate(_ls):
        if i not in _AL: continue
        w0 = _AL[i][0]; w1 = _AL[i][-1]; d0 = w0['t0'] - x['t0']; d1 = w1['t1'] - x['t1']; o0 = x['t0']
        if (w0['p'] >= 0.9 and abs(d0) <= 2) or (w0['p'] >= 0.3 and abs(d0) <= 1.0) or (w0['p'] >= 0.1 and abs(d0) <= 0.6): x['t0'] = max(w0['t0'], _prev)
        if (w1['p'] >= 0.3 and abs(d1) <= 1.0) or (w1['p'] >= 0.1 and abs(d1) <= 0.45): x['t1'] = w1['t1']
        elif x['t1'] < x['t0'] + 0.2: x['t1'] = x['t1'] + (x['t0'] - o0)
        x['t1'] = max(x['t1'], x['t0'] + 0.1); _prev = x['t0']
    # pause lines take the gap that is left between the talk lines around them
    i = 0
    while i < len(_ls):
        if _ls[i]['spk']: i += 1; continue
        j = i
        while j < len(_ls) and not _ls[j]['spk']: j += 1
        a = _ls[i - 1]['t1'] if i > 0 else 0.0; b = _ls[j]['t0'] if j < len(_ls) else _ls[j - 1]['t1']
        grp = _ls[i:j]; old = grp[-1]['t1'] - grp[0]['t0']; new = max(0.0, b - a)
        grp[0]['t0'] = a; grp[-1]['t1'] = max(b, a)
        if len(grp) == 1:
            x = grp[0]; ps = re.findall(r'\((\d+\.\d)\)', x['talk'])
            if ps and abs(new - old) >= 0.15:
                if len(ps) == 1 and not x['tiers'] and not x['figs']:
                    x['talk'] = '(.)' if new < 0.15 else '(%.1f)' % new
                else:
                    k = max(range(len(ps)), key=lambda q: float(ps[q])); v = float(ps[k]) + (new - old)
                    if v >= 0.2:
                        cnt = [0]
                        def _r(m):
                            cnt[0] += 1; return '(%.1f)' % v if cnt[0] - 1 == k else m.group(0)
                        x['talk'] = re.sub(r'\((\d+\.\d)\)', _r, x['talk'])
        i = j

# ---- tidy anchors, merge adjacent pauses, number the stills in time order
for x in _ls:
    used = set()
    for t in x['tiers']:
        for q in (t['a'], t['b']):
            if isinstance(q, int): used.add(q)
    for f in x['figs']:
        if f['a'] is None:
            if '{900}' not in x['talk']: x['talk'] = '{900}' + x['talk']
            f['a'] = 900
        used.add(f['a'])
    for q in used: assert '{%d}' % q in x['talk'], 'line at %.1f: anchor {%d} is used by a tier or still but is not in the talk' % (x['t0'], q)
    x['talk'] = re.sub(r'\{(\d+)\}', lambda m: m.group(0) if int(m.group(1)) in used else '', x['talk'])
    while True:
        m = re.search(r'\((\d+\.\d)\)\((\d+\.\d)\)', x['talk'])
        if not m: break
        x['talk'] = x['talk'][:m.start()] + '(%.1f)' % (float(m.group(1)) + float(m.group(2))) + x['talk'][m.end():]
    x['talk'] = re.sub(r'  +$', '', x['talk'])
_n = 0; FIGS = []
for x in _ls:
    x['figs'].sort(key=lambda f: f['t'])
    for f in x['figs']:
        _n += 1; f['fig'] = _n; FIGS.append(dict(n=_n, t=f['t'], box=f['box'], cap=f['cap']))
json.dump(FIGS, open(os.path.join(WORK, 'figs.json'), 'w'), ensure_ascii=False)

def mmss(t): return '%d:%04.1f' % (int(t // 60), t % 60)
n = 0; txt = []; data = []; EVENTS = []; wide = 0
for item in SPEC:
    if 'extract' in item:
        e = EXTRACTS[item['extract'] - 1]
        txt += ['', '', 'Extract %d  %s  (%s-%s)' % (item['extract'], e['title'], mmss(e['t0']), mmss(e['t1'])), '']
        data.append(dict(kind='extract', n=item['extract'], title=e['title'], t0=e['t0'], t1=e['t1'])); continue
    n += 1; talk, rows = layout(item)
    txt.append(('%02d' % n).ljust(4) + item['spk'].ljust(PRE - 4) + talk)
    for who, r in rows: txt.append(' ' * 4 + who.ljust(PRE - 4) + r)
    data.append(dict(kind='line', n=n, t0=round(item['t0'], 2), t1=round(item['t1'], 2), spk=item['spk'], talk=talk,
                     rows=[[w, r] for w, r in rows], figs=[[f['fig'], f['t'], f['cap']] for f in item['figs']]))
    spk = item['spk'].strip('() ')
    if spk: EVENTS.append(dict(track=spk + ' talk', t0=item['t0'], t1=item['t1'], text=re.sub(r'\{\d+\}', '', item['talk'])))
    for t in item['tiers']:
        EVENTS.append(dict(track=t['who'] + ' ' + t['sym'], t0=t['t0'], t1=t['t1'], text=t['text'] or '(end)'))
    for l in txt[-(1 + len(rows)):]:
        if len(l) > MAXW: wide += 1; print('WIDE (%d chars, split this line): %s' % (len(l), l), file=sys.stderr)
body = '\n'.join(txt).strip('\n')

# ---- header: participants, conventions, limits
speakers = [p['id'] for p in PARTS if any(e['track'] == p['id'] + ' talk' for e in EVENTS)]
for e in EVENTS:
    if e['track'].endswith(' talk') and e['track'][:-5] not in speakers: speakers.append(e['track'][:-5])
tracks = [[s + ' talk', s + ' talk', 't'] for s in speakers]; ci = 0
for p in PARTS:
    for sym, lab in p['syms'].items():
        key = p['id'].lower() + ' ' + sym
        if any(e['track'] == key for e in EVENTS): tracks.append([key, (p['id'] + ' ' + lab)[:11], 'gp'[ci % 2]])
    if p['syms']: ci += 1
known = {t[0] for t in tracks}
for e in EVENTS:
    if e['track'] not in known: print('NOTE: tier "%s" has no participant symbol declared with P(); it is not on the timeline' % e['track'], file=sys.stderr); known.add(e['track'])
H = ['Multimodal transcript of %s (%s)' % (CLIPD['title'], mmss(META['dur'])),
     'First-pass draft, made from the recording without a human listener. Check it against the video before use.', '']
if CLIPD['setting']: H += ['Setting'] + CLIPD['setting'].strip().split('\n') + ['']
H += ['Participants'] + ['%-5s %s' % (p['id'], p['desc']) for p in PARTS] + ['']
H += ['Talk (Jefferson)',
      '(0.5)     pause in seconds                 (.)      micro-pause',
      '=         latching                         wor-     cut-off',
      '°word°    quiet                            ( )      inaudible',
      '(word)    uncertain hearing                (%s)    uncertain speaker' % (speakers[0] if speakers else 'AAA'), '',
      'Embodied conduct (Mondada, Conventions for multimodal transcription)']
for p in PARTS:
    for sym, lab in p['syms'].items(): H.append("%s %s       %s's %s" % (sym, sym, p['id'], lab))
H += ['*--->     the action continues on later lines (with the participant\'s own symbol)',
      '--->*     the action ends at this symbol',
      '>>        the action began before the extract',
      '--->>     the action continues after the extract',
      '....      preparation                      ,,,,     retraction',
      'gui       tier of a participant\'s embodied conduct (the participant\'s label in lower case)',
      'fig #     the moment of a numbered still',
      'RH, LH    right hand, left hand            twd      towards', '']
if LIMITS:
    H.append('Limits of this draft')
    for i, l in enumerate(LIMITS, 1):
        ls = l.strip().split('\n'); H.append('%d. %s' % (i, ls[0])); H += ['   ' + q.strip() for q in ls[1:]]
head = '\n'.join(H).rstrip()
open(os.path.join(WORK, 'head.txt'), 'w', encoding='utf8').write(head)
open(os.path.join(WORK, 'transcript_body.txt'), 'w', encoding='utf8').write(body)
open(os.path.join(WORK, 'transcript.txt'), 'w', encoding='utf8').write(head + '\n\n\n' + body + '\n')
json.dump(dict(lines=data, events=[e for e in EVENTS if e['t1'] > e['t0']]), open(os.path.join(WORK, 'data.json'), 'w', encoding='utf8'), ensure_ascii=False)
json.dump(dict(title=CLIPD['title'], dur=META['dur'], fps=min(30, round(META['fps'])) or 30, w=META['w'], h=META['h'], speakers=speakers, tracks=tracks, extracts=len(EXTRACTS)),
          open(os.path.join(WORK, 'conf.json'), 'w'), ensure_ascii=False)
print(body)
print('\n%d lines, %d stills, %d extracts%s' % (n, len(FIGS), len(EXTRACTS), ', %d lines too wide' % wide if wide else ''), file=sys.stderr)

# The spec file (`WORK/spec.py`)

A Python file of calls. `gen.py` runs it, so plain Python is allowed (variables for symbols, comments).

```python
CLIP(title='lab-visit.mov', setting='''Two or three lines on where this is and what happens.''')

# participants, in the order their colours and timeline rows should appear
P('GUI', 'guide, orange striped top', {'*': 'body', '•': 'gaze'})   # id, description, {symbol: short label}
P('PAR', 'man in black T-shirt', {'+': 'body'})
P('CAM', 'camera operator; talk only')                              # no symbols: conduct not transcribed
P('psb', 'passer-by', {'§': 'conduct'})

LIMIT('The words come from two automatic recognition passes ...')   # one call for each limit; they are numbered

X('Glasses and counter', 0.0, 19.0)                                 # extract heading: title, start, end (seconds)

L(8.0, 10.3, 'GUI', 'you can {1}just (0.5) put it on the {2}counter over {3}there.=',
  T('GUI', '*', 1, 3, 'points LH, arm extended twd reception counter', 8.2, 9.8),
  T('GUI', '•', 2, None, 'looks twd counter', 9.0, 10.0),
  T('PAR', '+', 2, None, 'turns, walks to counter', 9.0, 12.5),
  F(2, 9.0, 'GUI points to the reception counter with her whole left arm', box=(600, 110, 1020, 380)))
```

## `L(t0, t1, speaker, talk, *tiers_and_stills)`

- One line of talk, or one silence. `t0`, `t1` are seconds in the clip.
- `speaker`: an id from `P(...)`, at most 3 letters; `'(GUI)'` when the speaker is a guess; `''` for a silence line.
- `talk`: Jefferson notation. A silence line holds timed pauses, for example `'{1}(0.7){2}(1.2)'`. Keep every line of the laid-out transcript under 92 characters: split long turns into several `L` calls at clause boundaries.
- `{n}` is an **anchor**: a point in the talk where a conduct symbol or a still marker goes. Number them left to right within the line. Put an anchor before the word (or pause) during which the conduct starts or stops. Split a pause to place an anchor inside it: `(0.7){1}(1.0)`. Anchors nobody uses are removed.

## `T(who, symbol, a, b, text, t0, t1)`: one stretch of conduct

`who` is a participant id, `symbol` one of that participant's symbols. `t0`, `t1` are the real start and end in seconds (they drive the timeline, so give them even when the conduct runs over several lines). `a` and `b` say how the stretch sits on this line:

| a | b | meaning | printed |
|---|---|---|---|
| anchor | anchor | starts and ends on this line | `*text----*` |
| anchor | `None` | starts here, continues on later lines | `*text--->` |
| anchor | `'>>'` | starts here, continues after the extract | `*text--->>` |
| `None` | anchor | continues from an earlier line, ends here; `text` is `''` | `----->*` |
| `'>>'` | anchor or `None` | began before the extract | `>>text--->` |

Every stretch opened with `b=None` needs a later `T(who, symbol, None, n, '', t, t)` on the line where it ends. Use `....` and `,,,,` inside `text` for preparation and retraction when you can see them.

## `F(anchor, t, caption, box=None)`: a still

`t` is the exact frame time. `caption` says what the still shows (it is the image's alt text and tooltip). `box=(x0, y0, x1, y1)` in source pixels crops the still to the detail; without it the whole frame is used. `anchor=None` puts the marker at the start of the line. Stills are numbered in time order automatically. Aim for a still at each conduct that the analysis would point to: roughly one every 3 to 5 seconds, each cropped to the relevant bodies or hands.

## Output

`gen.py` writes `transcript.txt` (header with participants, conventions and limits, then the body), and the data for the viewer. The header is generated from `CLIP`, `P` and `LIMIT`; do not hand-edit it.

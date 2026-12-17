#!/usr/bin/env python3
"""Write the changes from a shared data session back into the transcript file.

apply_session.py PAGE LINES COMMENTS META TXT OUT

PAGE      the index.html that Chil exported for the session (it holds the file as it was, and where each line sits)
LINES     the session's 'lines' collection, one JSON object per line ({"id": "L5", "data": {"raw": ...}})
COMMENTS  the 'comments' collection, the same way
META      the 'meta' collection (speaker names)
TXT       the transcript file as it is now
OUT       where to write the result

A line is changed only where the file still holds it as it was when the session started; any other is reported and left.
Comments go at the bottom, with the notes, as "Comments from the shared session".
"""
import json, re, sys


def records(path):
    out = []
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line:
            continue
        try:
            r = json.loads(line)
        except ValueError:
            continue
        if isinstance(r, dict) and isinstance(r.get("data"), dict):
            out.append((str(r.get("id", "")), r["data"]))
    return out


def rename(lines, old, new):
    o, ol = re.escape(old), re.escape(old.lower())
    talk = re.compile(r"^(\s{0,6}\d+:\d{1,2}(?:\.\d+)?\s+\d+\s+)(\(?)" + o + r"(\)?)( +)")
    tier = re.compile(r"^(\s+)" + ol + r"( +)")
    timed = re.compile(r"^\s{0,6}\d+:\d{1,2}")
    word = re.compile(r"(?<![A-Za-z0-9])" + o + r"(?![A-Za-z0-9])")
    out = []
    for l in lines:
        m = talk.match(l)
        if m:
            w = len(m[2]) + len(old) + len(m[3]) + len(m[4]); tok = m[2] + new + m[3]
            out.append(m[1] + tok + " " * max(1, w - len(tok)) + l[m.end():]); continue
        m = None if timed.match(l) else tier.match(l)
        if m:
            w = len(old) + len(m[2])
            out.append(m[1] + new.lower() + " " * max(1, w - len(new)) + l[m.end():]); continue
        if not l.startswith((" ", "\t")) and not timed.match(l):
            out.append(word.sub(new, l)); continue
        out.append(l)
    return out


def main(page, lines_p, comments_p, meta_p, txt, outp):
    html = open(page, encoding="utf-8").read()
    m = re.search(r"const D = (\{.*?\});\nconst \$ =", html, re.S)
    if not m:
        sys.exit("The page holds no session data.")
    D = json.loads(m.group(1))
    orig = D["file"].split("\n")
    now = open(txt, encoding="utf-8").read().replace("\r\n", "\n").split("\n")
    edits = {i: d for i, d in records(lines_p) if isinstance(d.get("raw"), str)}
    done, skipped = [], []
    # from the bottom up, so that earlier places stay right
    order = sorted((int(k[1:]) for k in edits if re.fullmatch(r"L\d+", k) and int(k[1:]) < len(D["lines"])),
                   key=lambda i: -D["lines"][i].get("src", -1))
    for i in order:
        l = D["lines"][i]
        src, raw = l.get("src", -1), l.get("raw", "")
        if src < 0:
            continue
        block = raw.split("\n")
        if now[src:src + len(block)] != block:
            skipped.append(l["num"]); continue
        now[src:src + len(block)] = edits["L%d" % i]["raw"].replace("\r\n", "\n").rstrip().split("\n")
        done.append(l["num"])
    names = {}
    for i, d in records(meta_p):
        if i == "speakers" and isinstance(d.get("names"), dict):
            names = {k: v for k, v in d["names"].items() if isinstance(v, str) and re.fullmatch(r"[A-Z0-9ÆØÅÄÖÜ]{1,8}", v)}
    for old, new in names.items():
        if new != old:
            now = rename(now, old, new)
    comments = [d for _, d in records(comments_p) if isinstance(d.get("line"), int) and 0 <= d["line"] < len(D["lines"]) and isinstance(d.get("text"), str)]
    if comments:
        people = {}
        while now and not now[-1].strip():
            now.pop()
        now += ["", "Comments from the shared session"]
        for c in sorted(comments, key=lambda c: (D["lines"][c["line"]]["t0"], c.get("at", 0))):
            who = people.setdefault(c.get("by"), "participant %d" % (len(people) + 1))
            l = D["lines"][c["line"]]; t = l["t0"]
            now.append("Line %s (%d:%04.1f), %s: %s" % (l["num"], int(t // 60), t % 60, who, " ".join(c["text"].split())))
    open(outp, "w", encoding="utf-8").write("\n".join(now).rstrip("\n") + "\n")
    print(json.dumps({"edited": sorted(done), "notApplied": sorted(skipped), "renamed": names, "comments": len(comments)}))


if __name__ == "__main__":
    if len(sys.argv) != 7:
        sys.exit(__doc__)
    main(*sys.argv[1:])

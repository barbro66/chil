#!/usr/bin/env python3
"""Has a model write spec.py through the Anthropic or OpenAI API, with an API key and without the claude tool.

    agent.py WORK PROMPT.md anthropic|openai MODEL

The key is read from the environment (TV_API_KEY) and is never printed or written to a file.
The model may only: read files in WORK, write spec.py, and run gen, closeup and frames.
Uses the Python standard library only.
"""
import base64, json, os, subprocess, sys, time, urllib.request, urllib.error

WORK = os.path.realpath(sys.argv[1])
PROMPT = open(sys.argv[2], encoding="utf-8").read()
PROVIDER, MODEL = sys.argv[3], sys.argv[4]
KEY = os.environ.get("TV_API_KEY", "").strip()
BASE = os.environ.get("TV_API_BASE", "").rstrip("/") or {"anthropic": "https://api.anthropic.com", "openai": "https://api.openai.com"}[PROVIDER]
MAX_TURNS = 120
NAME = "Claude" if PROVIDER == "anthropic" else "The model"

NOTE = """

How you work here: you have no shell. Use the tools read_file, list_files, write_spec, gen, closeup and frames.
`./gen`, `./closeup` and `./frames` above are the tools gen, closeup and frames. "The Read tool" is read_file; it shows a .jpg or .png as an image.
Write the whole of spec.py with write_spec each time. You may ask for several files in one turn."""

TOOLS = [
    ("read_file", "Read a file in the work folder. Text comes back as text, a .jpg or .png as an image.",
     {"path": {"type": "string", "description": "Path relative to the work folder, for example sheets/s001.jpg"}}, ["path"]),
    ("list_files", "List the files in a folder of the work folder.",
     {"dir": {"type": "string", "description": "Folder relative to the work folder; . for the work folder itself"}}, ["dir"]),
    ("write_spec", "Write spec.py, replacing what is there.",
     {"content": {"type": "string", "description": "The whole text of spec.py"}}, ["content"]),
    ("gen", "Lay out spec.py; prints the transcript and reports lines that are too wide and anchors that are missing.", {}, []),
    ("closeup", "Cut the frame at t seconds, cropped to the box x y w h in source pixels, to cu/NAME.png. Returns the image.",
     {"t": {"type": "number"}, "x": {"type": "integer"}, "y": {"type": "integer"}, "w": {"type": "integer"}, "h": {"type": "integer"},
      "name": {"type": "string", "description": "Letters, digits, - and _ only"}}, ["t", "x", "y", "w", "h", "name"]),
    ("frames", "A sheet of count frames from start seconds at fps frames a second, to cu/NAME.jpg. box is the optional crop [x, y, w, h] in source pixels. Returns the image.",
     {"start": {"type": "number"}, "fps": {"type": "number"}, "count": {"type": "integer"},
      "name": {"type": "string", "description": "Letters, digits, - and _ only"},
      "box": {"type": "array", "items": {"type": "integer"}, "description": "Optional [x, y, w, h]"}}, ["start", "fps", "count", "name"]),
]


def say(text):
    print(text, flush=True)


def inside(rel):
    p = os.path.realpath(os.path.join(WORK, rel))
    if p != WORK and not p.startswith(WORK + os.sep):
        raise ValueError("That path is outside the work folder.")
    return p


def clean(name):
    n = "".join(c for c in str(name) if c.isalnum() or c in "-_")[:60]
    if not n:
        raise ValueError("The name needs letters or digits.")
    return n


def run(args):
    r = subprocess.run(args, cwd=WORK, capture_output=True, text=True, timeout=600)
    return ((r.stdout or "") + (r.stderr or "")).strip()[-20000:] or "(no output)"


def image(rel):
    p = inside(rel)
    with open(p, "rb") as f:
        data = f.read()
    if len(data) > 4_500_000:
        raise ValueError("That image is too large to show. Ask for fewer frames or a smaller box.")
    return ("image/png" if p.lower().endswith(".png") else "image/jpeg", base64.b64encode(data).decode())


def do(name, a):
    """Runs one tool. Returns (text, image or None); image is (media type, base64)."""
    try:
        if name == "read_file":
            rel = str(a["path"])
            p = inside(rel)
            if p.lower().endswith((".jpg", ".jpeg", ".png")):
                say(f"{NAME} is looking at {rel}")
                return (rel, image(rel))
            if not p.lower().endswith((".txt", ".json", ".md", ".py", ".log")):
                return ("That kind of file cannot be read here. Only text files and .jpg or .png images.", None)
            with open(p, encoding="utf-8", errors="replace") as f:
                t = f.read()
            return (t if len(t) <= 120000 else t[:120000] + "\n[cut: the file is longer]", None)
        if name == "list_files":
            return ("\n".join(sorted(os.listdir(inside(str(a.get("dir", "."))))))[:20000] or "(empty)", None)
        if name == "write_spec":
            with open(os.path.join(WORK, "spec.py"), "w", encoding="utf-8") as f:
                f.write(str(a["content"]))
            say(f"{NAME} wrote the transcript draft")
            return ("spec.py written. Run gen to check it.", None)
        if name == "gen":
            say(f"{NAME} is checking the layout")
            return (run(["./gen"]), None)
        if name == "closeup":
            n = clean(a["name"])
            say(f"{NAME} is looking closely at {float(a['t']):.1f} s")
            out = run(["./closeup", str(float(a["t"])), str(int(a["x"])), str(int(a["y"])), str(int(a["w"])), str(int(a["h"])), n])
            rel = f"cu/{n}.png"
            return (out, image(rel)) if os.path.exists(os.path.join(WORK, rel)) else ("No frame was cut: " + out, None)
        if name == "frames":
            n = clean(a["name"])
            say(f"{NAME} is looking at frames from {float(a['start']):.1f} s")
            args = ["./frames", str(float(a["start"])), str(float(a["fps"])), str(int(a["count"])), n]
            box = a.get("box") or []
            if len(box) == 4:
                args += [str(int(v)) for v in box]
            out = run(args)
            rel = f"cu/{n}.jpg"
            return (out, image(rel)) if os.path.exists(os.path.join(WORK, rel)) else ("No frames were cut: " + out, None)
        return (f"There is no tool named {name}.", None)
    except Exception as e:  # the model sees the fault and can try again
        return (f"Error: {e}", None)


def post(path, headers, body, soft=False):
    """POST JSON, with waits and new tries when the service is busy. Stops with a plain message on a fault that will not go away."""
    data = json.dumps(body).encode()
    wait = 5
    for attempt in range(7):
        req = urllib.request.Request(BASE + path, data=data, headers={"content-type": "application/json", **headers})
        try:
            with urllib.request.urlopen(req, timeout=900) as r:
                return json.loads(r.read().decode())
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors="replace")
            try:
                msg = json.loads(text).get("error", {}).get("message", text)
            except Exception:
                msg = text
            msg = str(msg)[:300]
            if soft and e.code == 400:
                return None
            if e.code in (401, 403):
                sys.exit(f"The API key was not accepted ({e.code}). {msg}")
            if e.code == 404:
                sys.exit(f"The model {MODEL} was not found for this key. Change the model name in Settings. {msg}")
            if e.code in (408, 409, 429, 500, 502, 503, 504, 529) and attempt < 6:
                ra = e.headers.get("retry-after")
                pause = min(120, float(ra)) if ra and ra.replace(".", "", 1).isdigit() else wait
                say(f"The service is busy ({e.code}); waiting {int(pause)} s")
                time.sleep(pause); wait = min(90, wait * 2)
                continue
            sys.exit(f"The service refused the request ({e.code}). {msg}")
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            if attempt < 6:
                say(f"No answer from the service; trying again in {wait} s")
                time.sleep(wait); wait = min(90, wait * 2)
                continue
            sys.exit(f"The service could not be reached: {e}")
    sys.exit("The service did not answer.")


def anthropic():
    headers = {"x-api-key": KEY, "anthropic-version": "2023-06-01"}
    tools = [{"name": n, "description": d, "input_schema": {"type": "object", "properties": p, "required": r}} for n, d, p, r in TOOLS]
    messages = [{"role": "user", "content": [{"type": "text", "text": PROMPT + NOTE}]}]
    for turn in range(MAX_TURNS):
        # one cache mark, on the newest block, so that the frames already sent are not paid for in full each turn
        for m in messages:
            for b in m["content"]:
                if isinstance(b, dict):
                    b.pop("cache_control", None)
        messages[-1]["content"][-1]["cache_control"] = {"type": "ephemeral"}
        r = post("/v1/messages", headers, {"model": MODEL, "max_tokens": 32000, "tools": tools, "messages": messages})
        content = r.get("content", [])
        messages.append({"role": "assistant", "content": content})
        calls = [b for b in content if b.get("type") == "tool_use"]
        if not calls:
            if r.get("stop_reason") == "max_tokens":
                messages.append({"role": "user", "content": [{"type": "text", "text": "Your answer was cut off. Go on, in smaller steps."}]})
                continue
            return
        results = []
        for c in calls:
            text, img = do(c["name"], c.get("input") or {})
            blocks = [{"type": "text", "text": text}]
            if img:
                blocks.append({"type": "image", "source": {"type": "base64", "media_type": img[0], "data": img[1]}})
            results.append({"type": "tool_result", "tool_use_id": c["id"], "content": blocks})
        messages.append({"role": "user", "content": results})
    say("The work was stopped after too many steps.")


def upload_sound(headers):
    """Sends the sound track as a file, when the user ticked that. Returns its file id, or None when it could not be sent."""
    path = os.environ.get("TV_SOUND", "")
    if not path or not os.path.exists(path):
        return None
    try:
        with open(path, "rb") as f:
            data = f.read()
        b = "----chil" + base64.b16encode(os.urandom(12)).decode()
        body = (f'--{b}\r\nContent-Disposition: form-data; name="purpose"\r\n\r\nuser_data\r\n'
                f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="sound.m4a"\r\nContent-Type: audio/mp4\r\n\r\n').encode() + data + f"\r\n--{b}--\r\n".encode()
        req = urllib.request.Request(BASE + "/v1/files", data=body, headers={"content-type": "multipart/form-data; boundary=" + b, **headers})
        with urllib.request.urlopen(req, timeout=600) as r:
            fid = json.loads(r.read().decode()).get("id")
        say("The sound was sent with the frames")
        return fid
    except Exception as e:
        say(f"The sound could not be sent ({str(e)[:120]}); going on with words and frames only")
        return None


def openai():
    headers = {"authorization": "Bearer " + KEY}
    sound = upload_sound(headers)
    tools = [{"type": "function", "name": n, "description": d, "parameters": {"type": "object", "properties": p, "required": r}} for n, d, p, r in TOOLS]
    first = [{"type": "input_text", "text": PROMPT + NOTE}]
    if sound:
        first[0]["text"] += "\n\nThe sound of the whole clip is attached. Listen to it: use it to check the recognised words, to hear who speaks, and for overlap, laughter and pauses. Say in a LIMIT that you worked from the sound as well as the recognised words."
        first.append({"type": "input_audio", "file_id": sound})
    items = [{"role": "user", "content": first}]
    previous = None
    for turn in range(MAX_TURNS):
        body = {"model": MODEL, "tools": tools, "input": items}
        if previous:
            body["previous_response_id"] = previous
        r = post("/v1/responses", headers, body, soft=bool(sound) and turn == 0)
        if r is None:      # the service did not take the sound: go on without it
            say("The model did not take the sound; going on with words and frames only")
            sound = None; items = [{"role": "user", "content": first[:1]}]
            r = post("/v1/responses", headers, {"model": MODEL, "tools": tools, "input": items})
        previous = r.get("id")
        calls = [o for o in r.get("output", []) if o.get("type") == "function_call"]
        if not calls:
            return
        items = []
        shown = []
        for c in calls:
            try:
                a = json.loads(c.get("arguments") or "{}")
            except Exception:
                a = {}
            text, img = do(c["name"], a)
            items.append({"type": "function_call_output", "call_id": c["call_id"], "output": text})
            if img:
                shown.append((text.splitlines()[-1] if text else "image", img))
        if shown:  # images go in a message after the results
            content = []
            for label, img in shown:
                content.append({"type": "input_text", "text": f"Image for {label}:"})
                content.append({"type": "input_image", "image_url": f"data:{img[0]};base64,{img[1]}"})
            items.append({"role": "user", "content": content})
    say("The work was stopped after too many steps.")


if not KEY:
    sys.exit("No API key is set. Enter one in Settings.")
{"anthropic": anthropic, "openai": openai}[PROVIDER]()

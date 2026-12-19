#!/bin/bash
# Makes the Mondada transcript file for one video.   generate.sh VIDEO OUT.txt [mondada|talk]
# The app's own program reads the clip (words, silences, frames). A language model then writes speakers, conduct and stills.
# Needs only Python 3 from the system (standard library), for the layout step. No ffmpeg, no Python packages.
# Prints "STEP n/4 text" as it goes, then "DONE path" or "FAILED reason".
set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
TOOLS="$(cd "$(dirname "$0")" && pwd)"
VIDEO="$1"; OUT="$2"; MODE="${3:-mondada}"
APPBIN="${TV_APPBIN:-$TOOLS/../../MacOS/TranscriptViewer}"
LANGUAGE="${TV_LANGUAGE:-en-GB}"
TOTAL=4; [ "$MODE" = talk ] && TOTAL=2
HOMEDIR="$HOME/.transcriptviewer"          # no spaces in this path: the commands the model may run are named by path
name="$(basename "$VIDEO")"; key="$(printf '%s' "$VIDEO" | shasum | cut -c1-8)"
WORK="$HOMEDIR/work/$(printf '%s' "${name%.*}" | tr -c 'A-Za-z0-9._-' '_')-$key"
PROVIDER="${TV_PROVIDER:-cli}"          # cli: the claude tool with its own sign-in.  anthropic | openai: an API key in TV_API_KEY
case "$PROVIDER" in openai) DEF="gpt-6.3-astra"; FALLBACK="";; *) DEF="claude-opus-5-5"; FALLBACK="claude-sonnet-5-5";; esac
MODEL="${TV_MODEL:-$DEF}"
WHO="Claude"; [ "$PROVIDER" = openai ] && WHO="The model"
step() { echo "STEP $1/$TOTAL $2"; }
fail() { echo "FAILED $1"; exit 1; }
# Python 3: Homebrew's, or Apple's when the developer tools are installed (asking the bare /usr/bin/python3 without them opens an install dialog)
PY=""
for c in /opt/homebrew/bin/python3 /usr/local/bin/python3; do [ -z "$PY" ] && [ -x "$c" ] && PY="$c"; done
if [ -z "$PY" ] && xcode-select -p >/dev/null 2>&1 && /usr/bin/python3 -c 'import json' >/dev/null 2>&1; then PY=/usr/bin/python3; fi
[ -n "$PY" ] || fail "NEED_PYTHON Python 3 is not on this Mac. It comes with Apple's command line developer tools."
[ -x "$APPBIN" ] || fail "The app's own tool was not found at $APPBIN."
if [ "$MODE" != talk ]; then
  if [ "$PROVIDER" = cli ]; then command -v claude >/dev/null || fail "The claude tool was not found on this Mac. Set it up, or enter an API key, in Settings."
  else [ -n "${TV_API_KEY:-}" ] || fail "No API key is set. Enter one in Settings."; fi
fi
mkdir -p "$WORK/cu" "$WORK/tools" || fail "Could not make the work folder."
echo "work folder: $WORK"

step 1 "Reading the clip: words, silences and frames"
rm -rf "$WORK/sheets" "$WORK"/asr_*.json "$WORK/asr.txt" "$WORK"/*.wav "$WORK/sound.m4a" "$WORK/motion.txt"
"$APPBIN" --prep "$VIDEO" "$WORK" "$LANGUAGE" 2>&1 | grep --line-buffered -v '^$' | tee "$WORK/prep.log"
grep -q '^FAILED ' "$WORK/prep.log" && fail "$(grep '^FAILED ' "$WORK/prep.log" | head -1 | cut -c8-)"
# no talk: the analyst says so, or no words were recognised. The transcript then describes the conduct alone.
NOTALK="${TV_NOTALK:-}"
if [ "$(grep -m1 '^words: ' "$WORK/prep.log" | cut -c8-)" = 0 ]; then
  [ "$MODE" = talk ] && fail "No words were recognised in this clip. For a clip without talk, make a Mondada transcript: it describes the conduct."
  NOTALK=1; echo "No words were recognised: the transcript describes the conduct alone"
fi
ls "$WORK/sheets" 2>/dev/null | grep -q jpg || fail "No frames could be cut from the video."
# the words alone are shown at once; the full transcript replaces them later
if [ -f "$OUT" ]; then mv "$OUT" "${OUT%.txt}.previous.txt"; fi
if [ "$MODE" = talk ]; then
  "$PY" "$TOOLS/quick.py" "$WORK" "$OUT" --final || fail "The transcript file could not be written."
  echo "DONE $OUT"; exit 0
fi
[ -z "$NOTALK" ] && "$PY" "$TOOLS/quick.py" "$WORK" "$OUT" && echo "DRAFT $OUT"

cp "$TOOLS/method.md" "$TOOLS/spec-format.md" "$TOOLS/example-spec.py" "$TOOLS/gen.py" "$WORK/tools/"
q() { printf '%q' "$1"; }
cat > "$WORK/gen" <<X
#!/bin/bash
cd $(q "$WORK") && exec $(q "$PY") tools/gen.py .
X
cat > "$WORK/closeup" <<X
#!/bin/bash
# closeup T X Y W H NAME
cd $(q "$WORK") && exec $(q "$APPBIN") --closeup $(q "$VIDEO") "\$1" "\$2" "\$3" "\$4" "\$5" "cu/\$6.png" | sed 's|^.*/cu/|cu/|'
X
cat > "$WORK/frames" <<X
#!/bin/bash
# frames START FPS COUNT NAME [X Y W H]
cd $(q "$WORK") || exit 1
n="\$4"; s="\$1"; f="\$2"; c="\$3"; shift 4
exec $(q "$APPBIN") --strip $(q "$VIDEO") "cu/\$n.jpg" "\$s" "\$f" "\$c" "\$@" | sed 's|^.*/cu/|cu/|'
X
chmod +x "$WORK/gen" "$WORK/closeup" "$WORK/frames"
[ -f "$WORK/spec.py" ] && mv "$WORK/spec.py" "$WORK/spec.previous.py"

if [ "$PROVIDER" = openai ] && [ "${TV_SEND_SOUND:-}" = 1 ]; then
  mkdir -p "$WORK.sound" && "$APPBIN" --sound "$VIDEO" "$WORK.sound/sound.m4a" >/dev/null 2>&1 && export TV_SOUND="$WORK.sound/sound.m4a"
fi

# the analyst's advice, if any, goes after the standing instructions
PROMPT="$WORK/prompt.md"
cp "$TOOLS/prompt.md" "$PROMPT"
[ -n "$NOTALK" ] && cat "$TOOLS/notalk.md" >> "$PROMPT"
if [ -n "${TV_ADVICE:-}" ]; then
  printf '\n\n## Description and advice from the analyst for this clip\n\nThe person who asked for this transcript describes the clip below. Follow it: it can name the participants, describe the setting and the activity, say what to attend to, and give terms to use. It does not change the rules above: describe only what you have seen in a frame, and keep the conventions.\n\n%s\n' "$TV_ADVICE" >> "$PROMPT"
  printf '%s\n' "$TV_ADVICE" > "$WORK/advice.txt"
fi

if [ -n "$NOTALK" ]; then step 2 "$WHO now studies the frames and describes the conduct (the long step)"
else step 2 "The words are shown. $WHO now studies the frames and adds speakers, conduct and stills (the long step)"; fi
cd "$WORK" || fail "work folder"
ask() {
  if [ "$PROVIDER" = cli ]; then
    claude -p "$(cat "$PROMPT")" --model "$1" --no-session-persistence --permission-mode acceptEdits \
      --allowedTools "Read" "Write" "Edit" "Glob" "Grep" "Bash(./gen)" "Bash(./gen:*)" "Bash(./closeup:*)" "Bash(./frames:*)" "Bash(ls:*)" \
      > "$WORK/claude.log" 2>&1
  else
    TV_VIDEO="$VIDEO" "$PY" -u "$TOOLS/agent.py" "$WORK" "$PROMPT" "$PROVIDER" "$1" 2>&1 | tee "$WORK/claude.log"
  fi
}
ask "$MODEL"
# a fault of the account is the same for every model: stop and say so
if [ ! -s "$WORK/spec.py" ] && grep -qi 'credit balance\|not logged in\|please run /login\|invalid api key\|login expired\|authentication' "$WORK/claude.log"; then
  if grep -qi 'credit balance' "$WORK/claude.log"; then fail "The account the Claude tool is signed in to has no credit left. Add credit, or sign in with your Claude plan in Settings."
  else fail "The Claude tool is not signed in. Sign in in Settings. $(tail -c 200 "$WORK/claude.log" | tr '\n' ' ')"; fi
fi
if [ ! -s "$WORK/spec.py" ] && [ "$PROVIDER" = cli ] && [ "$MODEL" != "$FALLBACK" ]; then
  echo "The model $MODEL gave no transcript; trying $FALLBACK"
  ask "$FALLBACK"
fi
[ "$PROVIDER" = cli ] && echo "claude: $(tail -c 300 "$WORK/claude.log" | tr '\n' ' ')"
[ -s "$WORK/spec.py" ] || fail "$WHO did not write a transcript. $(tail -c 300 "$WORK/claude.log" | tr '\n' ' ')"

step 3 "Laying out the transcript"
"$PY" "$WORK/tools/gen.py" "$WORK" > "$WORK/gen.log" 2>&1 || fail "The transcript could not be laid out. $(tail -3 "$WORK/gen.log" | tr '\n' ' ')"
tail -1 "$WORK/gen.log"

step 4 "Writing the transcript beside the video"
"$PY" "$TOOLS/sidecar.py" "$WORK" "$OUT" || fail "The transcript file could not be written."
echo "DONE $OUT"

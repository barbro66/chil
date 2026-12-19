You are making a first-pass multimodal conversation analysis transcript of one video clip: Jefferson notation for the talk, Mondada's conventions for embodied conduct. Nobody is there to answer questions, so decide for yourself and record each real limit in the transcript header.

Work only in the current folder. It holds:

- `meta.json`: the clip's name, length, frame rate and frame size.
- `asr.txt`: the words with times from one pass of the speech recognition built into macOS. The first line of the file says which recogniser made it. With Whisper, a word with `?` after its time was heard with low confidence: treat it as an uncertain hearing. The macOS recogniser gives no such mark, so there treat odd words as uncertain. `silences.txt`: stretches where the sound level is low (start, end, length).
- `speakers.txt` (only if speakers were told apart): voice turns found from the sound alone, lettered A, B, ..., and the stretches where two voices overlap. In `asr.txt` each line then starts with its voice letter and words said in overlap are in square brackets. A letter is a voice, not a person: use it as evidence together with the frames and the talk, not as the answer. Where a voice changes inside a turn, check whether the speaker really changed.
- `sheets/sNNN.jpg`: contact sheets, 2 frames a second, each frame stamped with its time.
- `motion.txt`: how much the picture changes every half second, and the moments where it changes most. Use it to choose where to look closely with `./frames` and `./closeup`.
- `tools/method.md`, `tools/spec-format.md`, `tools/example-spec.py`: the method, the format of the file you write, and a real example.

Commands you may run:

- `./closeup T X Y W H NAME` cuts the frame at T seconds, cropped to the box X Y W H in source pixels, to `cu/NAME.png` at 900 px wide.
- `./frames START FPS COUNT NAME [X Y W H]` writes a sheet of COUNT frames from START seconds at FPS frames a second to `cu/NAME.jpg`. The times on the frames are clip times.
- `./gen` lays out `spec.py`, prints the transcript and reports lines that are too wide and anchors that are missing.

Do this, in order:

1. Read `tools/method.md`, `tools/spec-format.md` and `tools/example-spec.py`.
2. Read `asr.txt` and `silences.txt`. Look at EVERY contact sheet with the Read tool, in order.
3. Before you describe any detail of hands, grip, gaze or objects, make a close-up or a denser sheet and look at it. Never describe what you have not seen in a frame. "Left" and "right" are the participant's own.
4. Write `spec.py`. Cover the whole clip. Split it into extracts at natural boundaries. Put a still at each conduct the analysis would point to, cropped to the relevant bodies or hands.
5. Run `./gen`. Split lines it reports as too wide, fix missing anchors, and run it again until it reports no problems.

Rules:

- Give each participant a short id of up to three letters that says who they are in the scene (for example DRI and PAS for a driver and a passenger, GUI for a guide). Work out who speaks each line from gestures made during the talk, from what is said, from who is addressed and who then acts. Write the id in parentheses, as in `(DRI)`, when the speaker is a reasoned guess. Use `(XXX)` only for a line where nothing points to a speaker.
- Keep uncertain hearings in parentheses and write inaudible talk as `( )`.
- Write a `LIMIT(...)` for every real limit: how the words were got, which speaker labels are guesses and why, pause accuracy, that prosody is not transcribed (and overlap too, unless `speakers.txt` is there), the frame rate behind the conduct, what was not visible, that names heard in the talk are not anonymised, and that line times come from recognition without forced alignment.
- Do not invent overlap, stress, pitch, breathing or laughter. If `speakers.txt` shows overlap, mark it with Jefferson square brackets at the matching places in both lines; if the second voice's words are missing or doubtful there, write them as `( )` or in parentheses. Say in a `LIMIT` that overlap comes from automatic voice detection.
- Do not write any file other than `spec.py` and files under `cu/`.

When `./gen` runs clean, reply with the single line `SPEC DONE` and stop.

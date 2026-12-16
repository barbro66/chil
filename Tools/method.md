# Method notes

## Order of work

1. **Words first.** Compare the two recognition passes in `asr.txt`. Agreement between passes is the evidence for a word. Where they disagree, or only one pass has the item, put the words in parentheses. Short quiet turns ("yes", "okay", "thank you") are often missed or invented by a recogniser: check them against the silences.
2. **Speakers.** There is no speaker separation. Assign speakers from content, addressing, visible mouth movement and who acts on what is said. When that is not enough, write `(XXX)` and list those lines in a `LIMIT`.
3. **Lines and pauses.** Start a new line at each turn or clause boundary and at each silence of about 0.2 s or more between speakers. Pause lengths come from word times and `silences.txt`. They are accurate to about 0.2 s between turns and worse inside long turns: say so.
4. **Conduct.** Go through the contact sheets extract by extract. For each participant note gaze or head direction, hands and arms, body position and movement, objects, and contact between bodies. Record onset and offset times from the frame times. Two frames a second gives onsets to about 0.25 s; sample more densely where timing against talk matters.
5. **Anchor conduct to talk** by time: an onset at 9.0 s goes before the word that is being said at 9.0 s in `asr.txt`.
6. **Stills last**, at the moments the conduct tiers single out.

## Things that went wrong before

- **Describing what is not visible.** A grip was written as "takes GUI's arm" when the hand was hidden behind her body. Before writing any detail of touch, grip or hand shape, crop a close-up at 900 px or more and look. If it is not visible, write what is visible ("right arm behind GUI's left arm, hand hidden") and add a `LIMIT`.
- **Left and right.** "Her left" is the participant's left, not the viewer's. Check each one on a close-up.
- **End-of-line words on the wrong line.** Line times from recognition alone drift by up to half a second, so the last word of a turn was shown on the next line. `align.py` fixes most of this for English. Quiet lines align poorly and keep rougher times.
- **Over-wide lines.** A long turn with several conduct stretches pads out past 92 characters. Split the turn.
- **Gaze.** From a wide shot only head orientation is visible. Call it gaze only with that caveat in a `LIMIT`.
- **Not transcribed.** Overlap, stress, pitch movement, sound stretches, breathing and laughter need a human ear. Do not add them from guesswork; list them as not transcribed.

## The viewer

One HTML file (`assets/viewer.html`) filled in by `build.py`. Features: click a line or still to move the video; current line follows play; overview bar and detailed timeline; stills in the margin (hover enlarges, double-click zooms the video on that detail); subtitles (CC button, key C); zoom and pan; speed; loop a line, 1, 2 or 5 seconds, or from the play start to here (key L); back to play start (key B); steps of 1 s and 5 s and single frames (comma, full stop); copy of the plain-text transcript. On narrow screens the type shrinks to fit, and below 10 px the transcript scrolls sideways as one block so that talk and conduct stay aligned.

## Safari (iPhone, iPad, the Claude app)

These were found on real devices and are built into the template. They explain code that looks odd.

- Safari on iPhone and iPad would not reliably jump within the plain `video.mp4` while paused: the clock moved and the picture stayed. Other browsers fetch `video.mp4` whole into memory and jump freely.
- Safari therefore uses **one source only**: `video.js`, the video as base64 text, given to the player as a data address. A 19 MB inline copy made Safari stall; about 12 MB works. `build.py` keeps the inline copy near that size by lowering its bit rate for longer clips.
- Starting on `video.mp4` and changing to the inline copy later broke any play or jump under way at the changeover. So on Safari the controls wait, with a percentage, until the inline copy has loaded.
- Safari draws no new picture for a paused video that has never played. Each new source gets one short muted play (`helper`), at load if allowed, otherwise on the next tap.
- Play can start from 0:00 whatever position was set, seconds after the tap. A check that counts from the first moving picture puts it back.
- A jump is sent once and then left alone until it lands, because Safari restarts a jump each time the same position is sent again.
- iPhone and iPad show no first frame before play, so the page shows `poster.jpg`.

None of this can be tested in the sandbox: the Linux build of the Safari engine does not show these faults. If the user reports a playback fault, ask for the player details (tap the clock in the controls) before changing anything.

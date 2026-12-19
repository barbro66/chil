

## This clip has no talk

Either no words were recognised in it, or the analyst says it has no talk. Any words in `asr.txt` are stray sounds or misrecognitions: do not transcribe them as talk. The transcript describes the embodied conduct alone, in Mondada's conventions.

- Every `L` line is a silence line: speaker `''`, and talk made only of timed pauses with anchors, for example `L(12.0, 17.5, '', '{1}(2.1){2}(3.4){3}', ...)`. The lines follow one another without gaps and cover the whole clip. The pauses in a line add up to its length, to the nearest 0.1 s.
- Start a new line where the course of action moves on: a new action begins, another participant starts to act, or a stretch of stillness begins. Keep lines to about 8 seconds or less; split a long still stretch into several lines.
- Put an anchor where each stretch of conduct starts or ends, splitting a pause to do so: `(2.1){2}(3.4)`. The times of the conduct come from the frames, so look closely at the moments of change: `motion.txt` lists them. Sample those stretches at 4 to 8 frames a second with `./frames` before you give an onset or an offset.
- Participants: name them from the analyst's description if there is one, otherwise by their role in the scene. Who acts is the question here, not who speaks.
- Put a still at each conduct the analysis would point to, as with talk. Without talk, stills carry more of the transcript: use them generously, cropped to the bodies or hands.
- `LIMIT`s: that the clip has no transcribed talk (and, if `asr.txt` held anything, that vocal sounds were not transcribed); that the timing of conduct comes from frames, and at what rate; what was not visible.

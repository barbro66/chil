# Chil

<img src="Icon/Chil-1024.png" width="96" alt="The Chil icon">

A Mac app for viewing video alongside a conversation analysis transcript. Designed to support joint data sessions and individual analysis. It reads Jefferson talk and Mondada embodied conduct from a plain text file, and it can make a first-pass transcript of a clip using OpenAI or Claude. 

To support the needs of your data session, the Mondada notation and the transcript can be hidden, and the video zoomed in on specific features. You can also scrub through the video and flexibly jump around a large video file using the mouse, keyboard or transcript. The transcript generated is a plain text file. Existing text files can be imported and edited in the app. The app will analyse the audio and add timing data if it is not there.

![The Chil window: the video and timelines on the left, the transcript with stills on the right](docs/main-window.jpg)

Status: an early version, used by a few people. Expect faults.

## What it does

- Plays a video with the transcript beside it. The current line is marked, and a click on a line plays from it.
- Shows stills in the margin, timelines of talk and conduct, subtitles, zoom, loops, and in and out marks.
- Moves through the video with J, K and L as in video editors. This can be turned off in Settings, which gives L back to looping.
- Edits a line in place: double-click it, change the text, and save. The change goes into the transcript file.
- Trims a section to a new video with its own transcript.
- Prints the transcript with stills, or saves it as a PDF. An export window lets you choose what goes in and shows the pages first. It can blur heads in the stills, or show people as flat shapes, and replace names in the text. These covers are worked out on the Mac and can miss a person, so check each still before you share the file.
- Exports a web viewer: a folder with one page, the video and the stills.
- Shares a clip for a data session with colleagues (the Share Session button, or File, Share Session): a Claude page where people signed in to Claude watch the clip, comment on lines, edit them and rename speakers together. Chil makes the session folder and opens Claude with a request on the clipboard; you paste and send it. Ask Claude afterwards to write the changes back into the transcript file. This needs the Claude desktop app with your Mac connected, and the skill in `claude-skill/` added to Claude. The video is stored by Anthropic when you do this, so check the consent for the recording first.
- Shows the sound as a waveform under the timeline, with the length of each pause, and renames a speaker throughout the file (Edit, Rename Speaker).
- Makes a talk-only transcript on the Mac, with the speech recognition in macOS or with Whisper (downloaded once, then run on the Mac).
- Can tell speakers apart by voice and mark overlapping talk with square brackets, also on the Mac. A letter is a voice, not a person, and the words of the quieter voice in an overlap are often missing.
- Makes a first-pass Mondada transcript (speakers, embodied conduct, stills) with a language model.

## Install

Download `Chil.dmg` from the [latest release](https://github.com/barbro66/chil/releases/latest) and drag Chil to Applications.

**macOS blocks the app the first time, because it is not signed with an Apple Developer ID or notarised.** Open Chil once and close the warning. Then open System Settings, Privacy & Security, scroll down, and press **Open Anyway** beside the line about Chil. The release page has the steps in full.

## The transcript file

The transcript of `clip.mov` is `clip.txt` in the same folder. It is plain text that you can edit in any editor; the app reloads it when it changes. Each line of talk starts with its time. Notes go at the bottom. Lines that start with `#` hold data for stills and timelines. The reader is tolerant: lines it cannot read are ignored.

A transcript without times can be used too. Choose File, Import Transcript, or put it beside the video under the same name. The app then gives each line of talk a time by matching its words to the speech recognition in macOS, and keeps your file as `clip.previous.txt`. These times are approximate: check them against the recording.

## Editing the transcript

There are two ways to change a transcript, and both change the same plain text file.

- In the app: double-click a line. Its time, number, speaker, talk and conduct rows open in a small editor. Command-Return saves and Escape cancels.
- In your own text editor: choose Open plain text. The app shows your changes as soon as you save the file.

## Requirements

- macOS 14 or later. The talk-only transcript works best on macOS 26.
- Viewing, trimming, printing and the web export need nothing else.
- The Mondada transcript needs one of: Anthropic's Claude Code tool signed in to your own account, an Anthropic API key, or an OpenAI API key. Choose it in Settings. It also needs Python 3 (standard library only), which comes with Apple's command line developer tools.

## Your recordings

For a Mondada transcript, still frames from the whole clip and the recognised words are sent to the service you chose. The app asks every time before it sends anything. The sound stays on the Mac unless you turn on sending it (OpenAI only). Check that the consent for a recording allows this before you use real data.

![The question Chil asks before it sends frames to a service](docs/consent-question.jpg)

The web export holds the whole video with its sound. Anyone who gets the folder can watch and download it.

A transcript from the app is a draft made without a human listener. It marks its own limits in the notes. Check it against the recording before you rely on it.

## Build

You need Xcode.

```
./make_app.sh     # builds Chil.app for this Mac
./make_dmg.sh     # builds Chil.dmg for Apple silicon and Intel Macs
```

The build is signed ad hoc and is not notarised. On another Mac, open it once, then allow it in System Settings, Privacy & Security, with Open Anyway.

## Layout

- `Sources/TranscriptViewer/`: the app (Swift, SwiftUI, AVFoundation).
- `Tools/`: the steps of the Mondada transcript. `generate.sh` runs them; `prompt.md`, `method.md` and `spec-format.md` are what the model is given; `gen.py` lays out the transcript; `agent.py` talks to a service with an API key; `webviewer.html` is the page of the web export.

## Claude Code

The app can start Anthropic's Claude Code tool, unmodified, and can run Anthropic's own installer for it. Claude Code is Anthropic's program under Anthropic's terms. This project is not made or endorsed by Anthropic.

## Licence

MIT. See `LICENSE`.

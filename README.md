# Chil

<img src="Icon/Chil-1024.png" width="96" alt="The Chil icon">

A Mac and iPad app for viewing video alongside a conversation analysis transcript. Designed to support joint data sessions and individual analysis. It reads Jefferson talk and Mondada embodied conduct from a plain text file, and it can make a first-pass (surprisingly good) Mondada transcript of a clip using OpenAI or Claude. 

To support the needs of your data session, the Mondada notation and the transcript can be hidden, and the video zoomed in on specific features. You can also scrub through the video and flexibly jump around a large video file using the mouse, keyboard or transcript. The transcript generated is a plain text file. Existing text files can be imported and edited in the app. The app will analyse the audio and add timing data if it is not there.

![The Chil window: the video and timelines on the left, the transcript with stills on the right](docs/main-window.jpg)

Status: an early version, used by a few people. Expect faults. The iPad app is newer and does less (see below).

## What it does

- Plays a video with the transcript beside it. The current line is marked, and a click on a line plays from it.
- Opens each clip in its own window, so you can have several clips open side by side. Opening a clip that is already open brings its window forward, and when one window plays, the others pause.
- Shows stills in the margin, timelines of talk and conduct, subtitles, zoom, loops, and in and out marks.
- Moves through the video with J, K and L as in video editors. This can be turned off in Settings, which gives L back to looping.
- Edits a line in place: double-click it, change the text, and save. The change goes into the transcript file.
- Trims a section to a new video with its own transcript.
- Prints the transcript with stills, or saves it as a PDF. An export window lets you choose what goes in and shows the pages first. It can blur heads in the stills, or show people as flat shapes, and replace names in the text. These covers are worked out on the Mac and can miss a person, so check each still before you share the file.
- Exports a web viewer: a folder with one page, the video and the stills.
- Saves a clip as a Chil file (File, Save as Chil File, or for every clip in Batch Transcripts): one file, ending in .chil, with the video, its transcript and its description. A collaborator with Chil opens it with a double-click, sees the stills and the timeline, and edits the transcript; the edits are saved inside the file, so it can be sent back or kept in a shared folder. It holds the whole recording, so send it only where the consent allows. Some mail and upload services take it only compressed: choose Compress in the Finder, and a double-click on the .zip gives the Chil file back. With Keep the .txt beside the clip (on unless you turn it off), the Chil file and the clip's .txt are kept the same: an edit to either, in Chil or another app, is copied to the other while Chil is open. If both were changed, the newer wins and the other is kept, ending in .previous.txt. When a copy you sent comes back and you open it, Chil offers to copy its transcript to the clip it was made from.
- Works in shared folders (Nextcloud, Dropbox, iCloud Drive, Google Drive, OneDrive). While a transcript is open, Chil leaves a small note beside it, such as `clip (open in Chil by Anna Berg on Anna's MacBook).editing`, and removes it when the window closes. Someone who opens a transcript that another person is editing is told so and can open it read-only; the window shows who else has it open. If two Macs saved before the folder could sync and it kept two versions (a conflicted copy, `clip (1).txt`, `clip 2.txt` or an iCloud version), Chil says so and shows the differences, to keep one or the other or copy lines across.
- Shares a clip for a data session (the Share Session button, or File, Share Session). Chil runs a small web server and gives you a link. Colleagues on the same network open it in a browser, watch the clip, edit lines and comment. Every change goes straight into the transcript file, and changes made in Chil reach their browsers at once. The recording stays on your Mac. For people elsewhere, both sides need a VPN such as Tailscale.
- Shows the sound as a waveform under the timeline, with the length of each pause, and renames a speaker throughout the file (Edit, Rename Speaker).
- Makes a talk-only transcript on the Mac, with the speech recognition in macOS or with Whisper (downloaded once, then run on the Mac).
- Can tell speakers apart by voice and mark overlapping talk with square brackets, also on the Mac. A letter is a voice, not a person, and the words of the quieter voice in an overlap are often missing.
- Makes a first-pass Mondada transcript (speakers, embodied conduct, stills) with a language model.
- Makes transcripts for many clips in one run (File, Batch Transcripts). Add clips or folders of clips; each transcript is saved beside its clip under the same name, ending in .txt. Clips that have a transcript are left alone unless you ask for new ones, and a transcript that is replaced is kept, ending in .previous.txt. For Mondada transcripts the app asks once for the whole batch before anything is sent. Select a clip in the list to write its description (who is who, the setting, what to watch); it is kept for that clip and shown in its own window too.
- Makes a transcript of the conduct alone for a clip without talk. Tick No talk for the clip, or leave it: a clip with no sound, or in which no words are recognised, is treated this way. The model is told where the picture changes most, so it looks closely there.

## iPad and iPhone version

The `iPad` folder holds a separate, smaller app for the iPad, which also runs on the iPhone. It shares the Mac app's transcript reader and waveform code, and uses the same transcript files. It needs iPadOS or iOS 17 or later.

- Choose a folder of clips once in the Files app; it lists the clips in it and one level down, with or without a transcript. Clips in iCloud are downloaded before they open.
- Plays a clip beside its transcript, with stills, the whole-recording bar, the detailed timeline with the waveform and pause lengths, subtitles and zoom (pinch, or the buttons on the video).
- Has the Mac's controls on one line, with play in the middle, and the Mac's toolbar switches for the Mondada conduct (`*-->`) and the stills (off, small, large).
- The divider between video and transcript can be dragged, and the Video Size menu has standard, large and video-only sizes.
- Double-tap a line to edit it; the change goes into the transcript file.
- Exports the transcript as a PDF with its stills, with a preview, to share, print or save beside the clip.
- Shares the session with people on the same network, as the Mac app does.
- With a keyboard, the Mac's keys work: Space, the arrows, J, K and L, Shift-L to loop, I and O to mark, and the rest.

It cannot yet make transcripts, export a web viewer or trim: use the Mac app for those. There is no download for it: build it with Xcode and your own Apple developer team (see Build, and `iPad/README.md`).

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

The iPad and iPhone app: install XcodeGen (`brew install xcodegen`), run `xcodegen` in `iPad/`, open `ChilPad.xcodeproj`, choose your team under Signing, and run it on an iPad or iPhone connected to the Mac. You need an Xcode with the iOS platform.

## Layout

- `Sources/TranscriptViewer/`: the app (Swift, SwiftUI, AVFoundation).
- `iPad/`: the iPad and iPhone app. `Sources/` holds its own views and state; it also builds the Mac app's `Model.swift` (the transcript reader) and `Wave.swift` (waveform and speaker renaming).
- `Tools/`: the steps of the Mondada transcript. `generate.sh` runs them; `prompt.md`, `method.md` and `spec-format.md` are what the model is given; `gen.py` lays out the transcript; `agent.py` talks to a service with an API key; `webviewer.html` is the page of the web export.

## Claude Code

The app can start Anthropic's Claude Code tool, unmodified, and can run Anthropic's own installer for it. Claude Code is Anthropic's program under Anthropic's terms. This project is not made or endorsed by Anthropic.

## Licence

MIT. See `LICENSE`.

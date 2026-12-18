# Chil for iPad and iPhone

A smaller version of Chil for the iPad, which also runs on the iPhone. Version 0.7. It uses the same transcript files as the Mac app (`clip.txt` beside `clip.mov`) and builds the Mac app's transcript reader (`Model.swift`) and waveform code (`Wave.swift`).

## What it does

- Lists the clips in a folder you choose once in the Files app, and one level down, with or without a transcript. Clips in iCloud are downloaded before they open.
- Plays a clip beside its transcript. The current line is marked. Tap a line to play from it.
- Shows the whole-recording bar and the detailed timeline, with the waveform and the length of each pause.
- Has the Mac's controls on one line, with play in the middle: back, play, loop and the loop modes, mute and speed.
- Has the Mac's toolbar switches. Each one is marked when it is on: Mondada (`*-->`) shows or hides the embodied conduct, and Stills goes from off to small to large.
- Zooms the video with a pinch or the buttons on the video, and shows subtitles (CC).
- Sizes the video with the divider or the Video Size menu: standard, large or video only.
- Edits a line in place: double-tap it. The change goes into the transcript file.
- Exports the transcript as a PDF with its stills, with a preview, to share, print or save beside the clip.
- Shares the session with people on the same network, as the Mac app does.
- Works with a keyboard: Space plays, the arrows move 1 s (Shift 5 s), up and down go by line, comma and full stop by frame, J, K and L shuttle, Shift-L loops, B goes back, I and O mark, X clears the marks, M mutes and C shows subtitles.

On the iPhone the toolbar is shorter. The switches, Share and PDF export are in the More menu.

It cannot yet make transcripts, export a web viewer or trim. Use the Mac app for those.

## Build

There is no download. Build it with Xcode and your own Apple developer team.

1. Install XcodeGen: `brew install xcodegen`.
2. Run `xcodegen` in this folder. It makes `ChilPad.xcodeproj` and `Info.plist` from `project.yml`.
3. Open `ChilPad.xcodeproj`, choose your team under Signing & Capabilities, and run it on an iPad or iPhone connected to the Mac.

It needs iPadOS or iOS 17 or later, and an Xcode with the iOS platform. The version and build number are set in `project.yml` (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`). Run `xcodegen` again after you change them.

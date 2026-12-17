#!/bin/bash
# Packs Chil for other Macs: a universal build (Apple silicon and Intel) in a disk image, Chil.dmg.
# The app is not signed with a Developer ID or notarised, so the image carries a note on how to open it the first time.
set -e
cd "$(dirname "$0")"
UNIVERSAL=1 ./make_app.sh
TMP="$(mktemp -d)"; STAGE="$TMP/Chil"; mkdir -p "$STAGE"
trap 'rm -rf "$TMP"' EXIT        # no stray copies of the app are left behind for Launch Services to find
cp -R Chil.app "$STAGE/"; ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me first.txt" <<'T'
Chil: a viewer for video with a conversation analysis transcript

Install
  Drag Chil to the Applications folder.

First start
  This copy is not yet registered with Apple, so macOS stops it the first time.
  Open Chil once and close the warning. Then open System Settings, Privacy & Security,
  scroll down, and press Open Anyway beside the line about Chil.

What needs what
  Viewing, editing by hand, trim, print, PDF, web viewer:   nothing else.
  Talk-only transcript:   nothing else. It is made on your Mac (macOS 26 gives the best result).
  Mondada transcript (speakers, conduct, stills):   one of these, chosen in Settings:
      your Claude plan, through Anthropic's Claude Code tool (Chil can install it and open the sign-in);
      an Anthropic API key;
      an OpenAI API key.
    It also needs Python 3, which comes with Apple's command line developer tools.
    Chil offers to install them when they are missing.

Your recordings
  For a Mondada transcript, still frames and the recognised words are sent to the service you chose.
  Chil asks every time before it sends anything. The sound is sent only if you turn that on (OpenAI).
T
rm -f Chil.dmg
hdiutil create -volname Chil -srcfolder "$STAGE" -ov -format UDZO Chil.dmg >/dev/null
echo "BUILT Chil.dmg $(du -h Chil.dmg | cut -f1)"

#!/bin/bash
# Builds Chil.app in this folder (the transcript viewer). Needs Xcode (or its command line tools).
set -e
cd "$(dirname "$0")"
# UNIVERSAL=1 builds for Apple silicon and Intel Macs together (used for the disk image)
# (the build tool says where it put the program: the folder differs between Xcode versions)
if [ "${UNIVERSAL:-}" = 1 ]; then ARCHS="--arch arm64 --arch x86_64"; else ARCHS=""; fi
swift build -c release $ARCHS 2>&1
BIN="$(swift build -c release $ARCHS --show-bin-path)/TranscriptViewer"
APP="Chil.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/TranscriptViewer"
# the tools that make a transcript (Generate Transcript with Claude)
mkdir -p "$APP/Contents/Resources"; cp -R Tools "$APP/Contents/Resources/Tools"; rm -f "$APP/Contents/Resources/Tools/prep.py" "$APP/Contents/Resources/Tools/sheets.py" "$APP/Contents/Resources/Tools/notes_last.py"; chmod +x "$APP/Contents/Resources/Tools/generate.sh"
# the icon: Icon/Chil-1024.png in every size macOS wants
if [ -f Icon/Chil-1024.png ]; then
  SET="$(mktemp -d)/Chil.iconset"; mkdir -p "$SET"
  for n in 16 32 128 256 512; do
    sips -z $n $n Icon/Chil-1024.png --out "$SET/icon_${n}x${n}.png" >/dev/null
    sips -z $((n*2)) $((n*2)) Icon/Chil-1024.png --out "$SET/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o "$APP/Contents/Resources/Chil.icns"
fi
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Chil</string>
<key>CFBundleDisplayName</key><string>Chil</string>
<key>CFBundleIdentifier</key><string>dk.ku.di.transcriptviewer</string>
<key>CFBundleIconFile</key><string>Chil</string><key>CFBundleExecutable</key><string>TranscriptViewer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.7</string>
<key>CFBundleVersion</key><string>13</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Chil recognises the words in your video on this Mac to make a transcript.</string><key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Video</string><key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSItemContentTypes</key><array><string>public.movie</string></array></dict>
<dict><key>CFBundleTypeName</key><string>Chil File</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Owner</string>
<key>LSTypeIsPackage</key><true/><key>CFBundleTypeIconFile</key><string>Chil</string>
<key>LSItemContentTypes</key><array><string>dk.ku.di.transcriptviewer.chil</string></array></dict></array>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>dk.ku.di.transcriptviewer.chil</string><key>UTTypeDescription</key><string>Chil File</string>
<key>UTTypeConformsTo</key><array><string>com.apple.package</string><string>public.composite-content</string></array>
<key>UTTypeIconFile</key><string>Chil</string>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>chil</string></array></dict></dict></array>
</dict></plist>
P
codesign --force -s - "$APP" 2>&1
echo "BUILT $APP"

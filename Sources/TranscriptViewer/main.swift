import Foundation

// Started with --prep, --closeup or --strip, the program is a tool for generate.sh and shows no window.
if Helper.start(CommandLine.arguments) { dispatchMain() } else { TranscriptViewerApp.main() }

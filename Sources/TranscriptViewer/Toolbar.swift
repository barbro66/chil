import SwiftUI

/// The window's toolbar while a clip is open: what to show, the picture's zoom, the transcript file, sharing and the keys.
/// These used to float over the video and sit above the transcript.
struct ViewerToolbar: ToolbarContent {
    @ObservedObject var s: AppState
    @Binding var showKeys: Bool
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            // the icon echoes a Mondada conduct line: a mark, then the arrow of a movement that goes on
            Button { s.showMondada.toggle() } label: { OnOff(title: "Mondada", text: "*-->", on: s.showMondada) }
                .help("Mondada transcript: conduct lines and their timeline rows (Shift-Command-M)")
            // stills: off, then small, then large, then off again
            Button {
                if !s.showStills { s.showStills = true; s.largeStills = false }
                else if !s.largeStills { s.largeStills = true }
                else { s.showStills = false; s.largeStills = false }
            } label: {
                OnOff(title: "Stills", image: s.showStills && s.largeStills ? "photo.fill.on.rectangle.fill" : "photo", on: s.showStills)
            }
            .help(!s.showStills ? "Stills beside the transcript are off. Click for small stills." :
                  s.largeStills ? "Large stills. Click to turn the stills off." : "Small stills. Click for large stills.")
            Button { s.subtitles.toggle() } label: { OnOff(title: "Subtitles", image: "captions.bubble", on: s.subtitles) }
                .help("Subtitles on the video (C)")
        }
        ToolbarItem(placement: .primaryAction) {
            ControlGroup {
                Button { s.setZoom(s.zoom / 1.5) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                    .help("Zoom out of the picture (Command-minus)")
                Button { s.zoomReset() } label: { Text("\(Int((s.zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 38) }
                    .help("Zoom of the picture. Click for the whole picture (Command-0).")
                Button { s.setZoom(s.zoom * 1.5) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                    .help("Zoom into the picture (Command-plus); drag the picture to move around it")
            } label: { Label("Zoom", systemImage: "magnifyingglass") }
            .help("Zoom into the picture; drag the picture to move around it")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { s.follow.toggle() } label: { OnOff(title: "Follow", image: "arrow.down.forward.and.arrow.up.backward", on: s.follow) }
                .help("The transcript follows the video")
            Button { s.openPlainText() } label: { Label { Text("Plain Text") } icon: { OpensElsewhere(image: "doc.plaintext") } }
                .disabled(s.transcript.lines.isEmpty && s.transcript.header.isEmpty)
                .help("Open the transcript file in your text editor. Changes you save there show here at once (Command-E).")
            Button { s.startSharing() } label: { Label("Share", systemImage: s.server != nil ? "person.2.fill" : "person.2") }
                .disabled(s.transcript.lines.isEmpty || s.sidecarURL == nil)
                .help(s.server != nil ? "Sharing: \(s.shareViewers) open. Click for the link or to stop." : "Share Session: colleagues watch, comment and edit in a browser (Option-Command-S)")
            Button { showKeys.toggle() } label: { Label("Keys", systemImage: "keyboard") }
                .help("Keyboard shortcuts (Command-/)")
                .popover(isPresented: $showKeys, arrowEdge: .bottom) { KeysHelp(loopKey: s.loopKey, jkl: s.jklKeys).padding(18).frame(width: 460) }
        }
    }
}

/// The keyboard shortcuts, grouped; shown from the toolbar and from Help.
struct KeysHelp: View {
    let loopKey: String
    let jkl: Bool
    var groups: [(String, [(String, String)])] {
        [("Playing", [("Space", "Play or pause"),
                      ("← →", "Back or forward 1 second; with Shift, 5 seconds"),
                      (", .", "Back or forward one frame"),
                      ("B", "Back to where play started"),
                      (loopKey, "Loop from where play started to here")]
                     + (jkl ? [("J K L", "Play backwards, pause, play forwards; J or L again goes faster")] : [])
                     + [("M", "Sound off or on")]),
         ("Sections", [("I  O", "Mark the start and end of a section"),
                       ("X", "Clear the marks (or mark the same place twice)"),
                       ("Command-T", "Trim the section to its own video and transcript")]),
         ("View", [("C", "Subtitles on or off"),
                   ("V", "Standard or large video"),
                   ("Command-1  2", "Standard or large video"),
                   ("Command-+  −  0", "Zoom the picture in, out, or back to the whole")]),
         ("Mouse", [("Line or still", "Click to move the video there"),
                    ("Still", "Hover to enlarge; double-click to zoom the video on it"),
                    ("Line", "Double-click to edit it"),
                    ("Timelines", "Drag to scrub"),
                    ("Divider", "Drag to size the video; double-click for 40%")])]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard shortcuts").font(Th.ui(15, .semibold))
            ForEach(groups, id: \.0) { g in
                VStack(alignment: .leading, spacing: 5) {
                    Text(g.0).font(Th.ui(12, .semibold)).foregroundStyle(Th.mut)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                        ForEach(g.1, id: \.0) { k in
                            GridRow {
                                Text(k.0).font(g.0 == "Mouse" ? Th.ui(13) : .system(size: 12, design: .monospaced)).foregroundStyle(Th.fg).frame(minWidth: 110, alignment: .leading)
                                Text(k.1).font(Th.ui(13)).foregroundStyle(Th.fg).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            Text("The dotted line on the timelines marks where play last started. The sound row shows the length of each pause of 0.2 s or more.")
                .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Help > Keyboard Shortcuts, as a small window of its own.
struct KeysWindow: View {
    @ObservedObject private var prefs = AppPrefs.shared
    var body: some View {
        KeysHelp(loopKey: prefs.jklKeys ? "Shift+L" : "L", jkl: prefs.jklKeys).padding(22).frame(width: 480)
    }
}

/// A toolbar switch that plainly shows whether it is on: on, it sits in a soft accent-coloured box with its symbol in the
/// accent colour; off, it is a plain grey symbol. (macOS's own toggle is a filled blue disc, which clashes with the red.)
struct OnOff: View {
    let title: String
    var image: String? = nil
    var text: String? = nil
    let on: Bool
    var body: some View {
        Label {
            Text(title)
        } icon: {
            Group {
                if let text { Text(text).font(.system(size: 11, weight: .bold, design: .monospaced)).fixedSize() }
                else if let image { Image(systemName: image) }
            }
            .foregroundStyle(on ? Th.acc : Th.mut)
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Th.acc.opacity(0.14) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Th.acc.opacity(0.45) : Color.clear, lineWidth: 1))
        }
        .accessibilityValue(on ? "on" : "off")
    }
}

/// An icon with a small arrow at its lower right: the button opens something in another app.
struct OpensElsewhere: View {
    let image: String
    var body: some View {
        Image(systemName: image)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.forward").font(.system(size: 7, weight: .heavy))
                    .padding(1.5).background(Circle().fill(Th.bg)).offset(x: 4, y: 3)
            }
    }
}

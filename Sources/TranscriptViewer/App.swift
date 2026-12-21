import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct TranscriptViewerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Bindable private var prefs = AppPrefs.shared
    init() {
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")   // always start with one empty window, whatever was open last time
        UserDefaults.standard.set(250, forKey: "NSInitialToolTipDelay")          // tooltips after a quarter of a second, not macOS's usual second or more
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if let s = AppPrefs.shared.windows.first { selfTest(s) } }
    }
    var body: some Scene {
        // one window for each clip; the clip's URL is the window's value
        WindowGroup("Chil", id: "viewer", for: URL.self) { $url in
            ViewerWindow(url: $url)
        }
        .defaultSize(width: 1280, height: 820)
        // files opened from the Finder go through AppDelegate, which picks the window; SwiftUI must not make one of its own for them
        .handlesExternalEvents(matching: [])
        .commands { ChilCommands() }
        Window("Batch Transcripts", id: "batch") { BatchWindow() }
            .defaultSize(width: 680, height: 620)
            .handlesExternalEvents(matching: [])
        Window("Keyboard Shortcuts", id: "keys") { KeysWindow() }
            .windowResizability(.contentSize)
            .handlesExternalEvents(matching: [])      // an opened file must never land here
        Settings { SettingsView() }
    }
}

/// The menus act on the window in front; with no viewer window in front, its items are disabled.
struct ChilCommands: Commands {
    @FocusedValue(\.chilState) private var state: AppState?
    @Bindable private var prefs = AppPrefs.shared
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "viewer") }.keyboardShortcut("n")
            Button("Open Video…") { openPanel(state) }.keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(prefs.recents.filter { FileManager.default.fileExists(atPath: $0) }, id: \.self) { p in
                    Button(recentLabel(p, among: prefs.recents)) { AppPrefs.shared.open(URL(fileURLWithPath: p), preferring: state) }
                }
                if !prefs.recents.isEmpty { Divider() }
                Button("Clear Menu") { prefs.recents = [] }.disabled(prefs.recents.isEmpty)
            }
            Button("Import Transcript…") { state?.importTranscript() }.keyboardShortcut("i", modifiers: [.command, .shift]).disabled(state?.videoURL == nil || state?.genRunning == true)
            Button("Open Plain Text") { state?.openPlainText() }.keyboardShortcut("e").disabled(state?.sidecarURL == nil)
            Button("Reload Transcript") { state?.reloadTranscript() }.keyboardShortcut("r").disabled(state?.videoURL == nil)
            Divider()
            Button("Generate Transcript…") { if let s = state { if s.transcript.lines.isEmpty { s.askGenerate = true } else { s.askRegenerate = true } } }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(state?.videoURL == nil || state?.genRunning == true)
            Button("Batch Transcripts…") { openWindow(id: "batch") }
            Button("Save as Chil File…") { state?.saveChilFile() }.disabled(state?.videoURL == nil || state?.trimBusy == true || state?.genRunning == true)
        }
        CommandGroup(replacing: .printItem) {
            let empty = state?.transcript.lines.isEmpty ?? true
            Button("Print Transcript…") { state?.askExport = true }.keyboardShortcut("p").disabled(empty)
            Button("Export Web Viewer…") { state?.exportWeb() }.disabled(empty || state?.trimBusy == true)
            Button(state?.server != nil ? "Sharing Session…" : "Share Session…") { state?.startSharing() }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(empty || state?.sidecarURL == nil)
            Button("Export Transcript as PDF…") { state?.askExport = true }.keyboardShortcut("p", modifiers: [.command, .shift]).disabled(empty)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: "keys") }.keyboardShortcut("/")
        }
        CommandGroup(after: .toolbar) {
            if let s = state { ViewMenu(state: s) }
        }
        CommandGroup(after: .pasteboard) {
            if let s = state { EditMenu(state: s) }
        }
    }
}

/// The View menu items for one window's state (they need bindings, so the state must be there).
struct ViewMenu: View {
    @Bindable var state: AppState
    var body: some View {
        Toggle("Transcript", isOn: $state.showTranscript).keyboardShortcut("t", modifiers: [.command, .shift])
        Toggle("Mondada Transcript", isOn: $state.showMondada).keyboardShortcut("m", modifiers: [.command, .shift])
        Toggle("Translation", isOn: $state.showTranslation)
        Toggle("Thumbnail Timeline", isOn: $state.showFilm)
        Toggle("Stills", isOn: $state.showStills).keyboardShortcut("k", modifiers: [.command, .shift])
        Toggle("Large Stills", isOn: $state.largeStills).disabled(!state.showStills)
        Toggle("Subtitles", isOn: $state.subtitles)
        Divider()
        Button("Standard Video (40%)") { state.largeVideo = false }.keyboardShortcut("1")
        Button("Large Video") { state.largeVideo = true }.keyboardShortcut("2")
        Divider()
        Button("Zoom In") { state.setZoom(state.zoom * 1.5) }.keyboardShortcut("+")
        Button("Zoom Out") { state.setZoom(state.zoom / 1.5) }.keyboardShortcut("-")
        Button("Whole Picture") { state.zoomReset() }.keyboardShortcut("0")
    }
}

struct EditMenu: View {
    @Bindable var state: AppState
    var body: some View {
        Button("Copy Plain-Text Transcript") { state.copyTranscript() }.keyboardShortcut("c", modifiers: [.command, .shift])
        Button("Rename Speaker…") { state.askRename = true }.disabled(state.transcript.speakers.isEmpty || state.sidecarURL == nil || state.genRunning)
        Divider()
        Button("Mark In") { state.markIn() }.disabled(state.videoURL == nil)
        Button("Mark Out") { state.markOut() }.disabled(state.videoURL == nil)
        Button("Clear Marks") { state.clearMarks() }.disabled(state.inPoint == nil && state.outPoint == nil)
        Button("Trim to Marked Section…") { state.trimSelection() }.keyboardShortcut("t").disabled(state.selection == nil || state.trimBusy)
    }
}

/// Open Video: into this window when it is empty, otherwise into a new one.
@MainActor func openPanel(_ state: AppState?) {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie, ChilFile.type]
    p.allowsMultipleSelection = false
    p.message = "Choose a video or a Chil file. A video's transcript is the .txt file of the same name beside it."
    if p.runModal() == .OK, let u = p.url { AppPrefs.shared.open(u, preferring: state) }
}

/// Development check, used only when the environment asks for it:
///   TV_OPEN=<video> TV_SEEK=<seconds> TV_SNAPSHOT=<png path> TranscriptViewer
/// opens the video, moves to the time, writes a picture of the window and a short report beside it, and quits.
@MainActor func selfTest(_ state: AppState) {
    let env = ProcessInfo.processInfo.environment
    guard let shot = env["TV_SNAPSHOT"] else { return }
    if let o = env["TV_OPEN"], let n = env["TV_SCRUB"].flatMap(Int.init) {
        // TV_SCRUB=<n>: opens the clip, then drags back and forth along it n times, 60 moves a second, as a hand scrubbing the
        // overview bar would, and writes how long the main thread was held between moves. A stall shows as a long gap.
        state.open(URL(fileURLWithPath: o))
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            var gaps: [Double] = [], last = Date(), k = 0
            let total = n * 120
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { t in
                MainActor.assumeIsolated {
                    let now = Date(); gaps.append(now.timeIntervalSince(last)); last = now
                    let phase = Double(k % 120) / 119, forth = (k / 120) % 2 == 0
                    state.scrub((forth ? phase : 1 - phase) * state.duration)
                    k += 1
                    if k >= total {
                        t.invalidate()
                        state.seek(state.time)
                        let sorted = gaps.dropFirst().sorted()
                        let r = String(format: "moves %d  median gap %.1f ms  95%% %.1f ms  worst %.1f ms  over 100 ms: %d",
                                       sorted.count, sorted[sorted.count / 2] * 1000, sorted[Int(Double(sorted.count) * 0.95)] * 1000,
                                       (sorted.last ?? 0) * 1000, sorted.filter { $0 > 0.1 }.count)
                            + "  at moves " + gaps.enumerated().filter { $0.element > 0.1 }.map { "\($0.offset) (\(Int($0.element * 1000)) ms)" }.joined(separator: ", ")
                        try? r.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
                        NSApplication.shared.terminate(nil)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        return
    }
    if let p = env["TV_PARSE"] {
        // TV_PARSE=<txt>: reads that transcript file as for a 60 s clip, writes what it made of it, and quits
        let t = Transcript.parse(Transcript.read(URL(fileURLWithPath: p)) ?? "", duration: 60)
        var r = "lines \(t.lines.count) extracts \(t.extracts.map { "\($0.id) \($0.title) \($0.t0)-\($0.t1)" }) stills \(t.stills.keys.sorted()) events \(t.events.count) tracks \(t.tracks.map { $0.id })\nheader: \(t.header.replacingOccurrences(of: "\n", with: " | "))\n"
        for l in t.lines { r += "\(clock(l.t0)) [\(l.num)] [\(l.spk)] \(l.talk) | tr [\(l.translation)] rows \(l.rows.map { $0.who + ":" + $0.text }) figs \(l.figs) | plain: \(l.plainTalk)\n" }
        try? r.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
        NSApplication.shared.terminate(nil)
        return
    }
    if let f = env["TV_IMPORT"], let v = env["TV_IMPORT_VIDEO"] {
        // TV_IMPORT=<txt without times> TV_IMPORT_VIDEO=<video>: writes the timed transcript to <shot>.txt, and quits
        Task {
            var r: String
            do {
                let u = URL(fileURLWithPath: v)
                let dur = (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0
                r = try await TranscriptImport.timed(text: Transcript.read(URL(fileURLWithPath: f)) ?? "", video: u, source: "test", duration: dur, size: CGSize(width: 960, height: 540), language: env["TV_WORDS_LANG"] ?? "en-GB") { print($0) }
            } catch { r = "FAILED \(error.localizedDescription)\n" }
            try? r.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
            await MainActor.run { NSApplication.shared.terminate(nil) }
        }
        return
    }
    if let v = env["TV_WORDS"] {
        // TV_WORDS=<video> [TV_WORDS_LANG=en-GB]: writes the built-in talk-only transcript to <shot>.txt, and quits
        Task {
            var r: String
            do {
                let u = URL(fileURLWithPath: v), lang = env["TV_WORDS_LANG"] ?? "en-GB"
                let started = Date()
                let words = try await NativeWords.recognise(video: u, language: lang) { print($0) }
                let dur = (try? await AVURLAsset(url: u).load(.duration).seconds) ?? 0
                r = "words \(words.count) seconds \(Int(Date().timeIntervalSince(started)))\n" + NativeWords.sidecar(words: words, videoName: u.lastPathComponent, duration: dur, size: CGSize(width: 960, height: 540), language: lang)
            } catch { r = "FAILED \(error.localizedDescription)\n" }
            try? r.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
            await MainActor.run { NSApplication.shared.terminate(nil) }
        }
        return
    }
    if let o = env["TV_OPEN"] { state.open(URL(fileURLWithPath: o)) }
    let at = Double(env["TV_SEEK"] ?? "") ?? 0
    if env["TV_LARGE"] != nil { state.largeVideo = true }
    if let web = env["TV_WEB"] {
        // TV_WEB=<folder>: writes the web viewer of TV_OPEN there, and quits
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Task { @MainActor in
                var r = "web ok\n"
                do { try await state.writeWeb(to: URL(fileURLWithPath: web)) } catch { r = "FAILED \(error.localizedDescription)\n" }
                try? r.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
                NSApplication.shared.terminate(nil)
            }
        }
        return
    }
    if let pdf = env["TV_PDF"] {
        // TV_PDF=<file>: saves the transcript of TV_OPEN as a PDF there, and quits
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Task { @MainActor in
                var o = state.viewOptions
                if let f = env["TV_PDF_FACES"] { o.faces = f == "blur" ? .blur : .shape }
                if let n = env["TV_PDF_NAMES"] { o.replaceNames = true; o.nameText = n }
                await state.printTranscript(toPDF: URL(fileURLWithPath: pdf), options: o)
                try? "pdf \(FileManager.default.fileExists(atPath: pdf))\n".write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
                NSApplication.shared.terminate(nil)
            }
        }
        return
    }
    if let tr = env["TV_TRIM"], let out = env["TV_TRIM_OUT"] {
        // TV_TRIM="10,20" TV_TRIM_OUT=<file>: saves that section without asking, reports, and quits
        let p = tr.split(separator: ",").compactMap { Double($0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard p.count == 2, let v = state.videoURL else { NSApplication.shared.terminate(nil); return }
            state.inPoint = p[0]; state.outPoint = p[1]
            let guess = state.trimNameGuess
            Task { @MainActor in
                let ok = await state.exportSection(p[0]...p[1], of: v, to: URL(fileURLWithPath: out), open: false)
                try? "trim ok \(ok) guess \(guess) message \(state.trimMessage ?? "")\n".write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
                NSApplication.shared.terminate(nil)
            }
        }
        return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        state.seek(at)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            var report = "video \(state.videoURL?.lastPathComponent ?? "none") duration \(state.duration) size \(state.videoSize)\n"
            report += "lines \(state.transcript.lines.count) stills \(state.transcript.stills.count) extracts \(state.transcript.extracts.count) speakers \(state.transcript.speakers)\n"
            report += "time \(state.time) player \(state.player.currentTime().seconds) current \(String(describing: state.current)) message \(state.message ?? "none")\n"
            if let i = state.current { let l = state.transcript.lines[i]; report += "line \(l.num) [\(l.spk)] \(l.talk) | rows \(l.rows.count) figs \(l.figs) | sub: \(l.subtitle)\n" }
            for w in NSApplication.shared.windows { report += "window \(type(of: w)) frame \(w.frame) visible \(w.isVisible) key \(w.isKeyWindow) title \(w.title) content \(String(describing: w.contentView.map { type(of: $0) })) subviews \(w.contentView?.subviews.count ?? -1)\n" }
            if let w = NSApplication.shared.windows.first(where: { $0.contentView != nil && $0.isVisible }) ?? NSApplication.shared.windows.first, let v = w.contentView {
                w.setContentSize(NSSize(width: 1400, height: 900))
                w.orderFrontRegardless(); NSApplication.shared.activate(ignoringOtherApps: true)
                report += "occlusion visible \(w.occlusionState.contains(.visible)) screen \(String(describing: w.screen?.frame))\n"
                RunLoop.current.run(until: Date().addingTimeInterval(1.0))
                v.needsLayout = true; v.layoutSubtreeIfNeeded(); v.displayIfNeeded()
                report += "tracks \(state.transcript.tracks.map { $0.id }) events \(state.transcript.events.count) maxChars \(state.transcript.maxChars) plain \(state.transcript.plain.count)\n"
                v.layoutSubtreeIfNeeded()
                // the layer tree is drawn (the moving picture itself is not part of it)
                let sc: CGFloat = 2, W = Int(v.bounds.width * sc), H = Int(v.bounds.height * sc)
                if let layer = v.layer, let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    cg.setFillColor(NSColor.windowBackgroundColor.cgColor); cg.fill(CGRect(x: 0, y: 0, width: W, height: H))
                    cg.scaleBy(x: sc, y: sc)
                    if layer.isGeometryFlipped || v.isFlipped { cg.translateBy(x: 0, y: v.bounds.height); cg.scaleBy(x: 1, y: -1) }
                    layer.render(in: cg)
                    if let im = cg.makeImage() {
                        try? NSBitmapImageRep(cgImage: im).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
                        report += "snapshot \(W)x\(H) flipped \(layer.isGeometryFlipped) \(v.isFlipped)\n"
                    }
                }
            } else { report += "no window\n" }
            try? report.write(toFile: shot + ".txt", atomically: true, encoding: .utf8)
            NSApplication.shared.terminate(nil)
        }
    }
}

/// The file's name, with its folder when two recent files share a name.
func recentLabel(_ path: String, among all: [String]) -> String {
    let u = URL(fileURLWithPath: path), name = u.lastPathComponent
    return all.filter { URL(fileURLWithPath: $0).lastPathComponent == name }.count > 1 ? "\(name) — \(u.deletingLastPathComponent().lastPathComponent)" : name
}

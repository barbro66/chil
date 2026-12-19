import Foundation
import AVFoundation
import AppKit

enum LoopMode: String, CaseIterable, Identifiable {
    case off = "no loop", line = "loop line", s1 = "loop 1 s", s2 = "loop 2 s", s5 = "loop 5 s", part = "loop part"
    var id: String { rawValue }
    /// The label on the loop button: short, so that the controls stay on one line.
    var short: String {
        switch self { case .off: "No loop"; case .line: "Line"; case .s1: "1 s"; case .s2: "2 s"; case .s5: "5 s"; case .part: "Part" }
    }
}

/// The play position, in two speeds. Each is its own small observed object, so that only the views that show the position
/// are redrawn as it moves: the playhead 30 times a second (PlayClock), the slower panels a few times a second (SlowClock).
@MainActor @Observable final class PlayClock { var time: Double = 0 }
@MainActor @Observable final class SlowClock { var time: Double = 0 }
/// Pictures for the thumbnail timeline have arrived; at most ten redraws a second however many arrive.
@MainActor @Observable final class FilmTick {
    private(set) var version = 0
    private var queued = false
    func bump() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.queued = false; self.version += 1 }
    }
}


/// The state of one viewer window: its clip, player, transcript, sharing and transcript making. Each window has its own;
/// what belongs to the whole app is in AppPrefs (Windows.swift).
@MainActor @Observable final class AppState {
    let player = AVPlayer()
    weak var window: NSWindow?                 // the window this state belongs to (keys answer only there)
    var opening = false                        // a clip is being opened in this window
    var videoURL: URL?
    var sidecarURL: URL?
    var transcript = Transcript() { didSet { if transcript != oldValue { transcriptRev += 1; updateTracks() } } }
    private(set) var transcriptRev = 0         // goes up with every new transcript, so that a line can tell its text has changed
    /// The play position changes 30 times a second. It lives in an object of its own, so that only the views that show the
    /// position are drawn again at that rate; the transcript is drawn again only when the current line changes.
    let playClock = PlayClock()
    /// The same position, passed on at most five times a second while the video plays (and at once when it is paused or moved by hand).
    /// For the views that do not need every frame: the subtitle, the whole-clip bar and the panel of what is going on now.
    let slowClock = SlowClock()
    var time: Double {
        get { playClock.time }
        set {
            playClock.time = newValue
            if !isPlaying || abs(newValue - slowClock.time) >= 0.2 { slowClock.time = newValue }
        }
    }
    var duration: Double = 0
    var isPlaying = false
    var current: Int? = nil
    var rate: Float = 1
    var loop: LoopMode = .off
    var follow = true
    var subtitles = true
    var message: String? = nil
    // working in a shared folder (Shared.swift)
    var readOnly = false
    var others: [Editor] = []
    var conflicts: [OtherVersion] = []
    @ObservationIgnored var noteSince = Date()
    @ObservationIgnored var noteWritten = Date()
    @ObservationIgnored var conflictsLater: Set<String> = []
    var videoSize: CGSize = CGSize(width: 16, height: 9)
    var loopWindow: ClosedRange<Double>? = nil   // the part that repeats
    var playStart: Double = 0                    // where play last began: the last jump, or where Play was pressed
    var muted = false
    /// On: the stills beside the lines are about twice as wide (View > Large Stills).
    var largeStills: Bool = UserDefaults.standard.bool(forKey: "largeStills") { didSet { UserDefaults.standard.set(largeStills, forKey: "largeStills") } }
    /// On: the detailed timeline has a row of small pictures from the video, one a second (View > Thumbnail Timeline).
    var showFilm: Bool = (UserDefaults.standard.object(forKey: "showFilm") as? Bool) ?? true { didSet { UserDefaults.standard.set(showFilm, forKey: "showFilm") } }
    /// On: J plays backwards, K pauses and L plays forwards, as in video editors, and Shift+L loops (Settings). Off: L loops.
    var askExport = false          // the export window is open
    var coverCache: [String: NSImage] = [:]   // stills with the people covered, by kind of cover and still
    var editing: Int? = nil        // the line of the transcript that is being edited in place
    var editText = ""                         // its text as it stands in the file, changed by the editor
    var editOriginal: [String] = []           // those lines of the file when the edit began
    var editStart = 0
    var jklKeys: Bool { AppPrefs.shared.jklKeys }
    var loopKey: String { jklKeys ? "Shift+L" : "L" }
    var wave: [Float] = []          // the sound level, 100 values a second, for the waveform
    var wavePauses: [(Double, Double)] = []    // quiet stretches of 0.2 s or more, labelled with their length
    var waveTask: Task<Void, Never>?
    let showWave = true                        // the waveform is always shown under the timeline
    var askRename = false
    // sharing on the local network (LocalShare.swift)
    var server: SessionServer?
    var shareStills: [Int: String] = [:]
    var shareLinks: [String] = []
    var shareViewers = 0
    var askShare = false
    var sharePreparing = false
    var shareError: String? = nil
    /// Goes up when new pictures for the thumbnail timeline are ready. Its own object, seen only by the timeline: as part
    /// of the window's state, each picture redrew the whole window, and a scrub brings dozens of them.
    let filmTick = FilmTick()
    let film = FilmCache()
    /// Off: the transcript side is hidden and the video side has the whole window (View > Transcript).
    var showTranscript: Bool = (UserDefaults.standard.object(forKey: "showTranscript") as? Bool) ?? true { didSet { UserDefaults.standard.set(showTranscript, forKey: "showTranscript") } }
    /// Off: translation lines are hidden (View > Translation).
    var showTranslation: Bool = (UserDefaults.standard.object(forKey: "showTranslation") as? Bool) ?? true { didSet { UserDefaults.standard.set(showTranslation, forKey: "showTranslation") } }
    /// Off: no still pictures beside the transcript lines (View > Stills).
    var showStills: Bool = (UserDefaults.standard.object(forKey: "showStills") as? Bool) ?? true { didSet { UserDefaults.standard.set(showStills, forKey: "showStills") } }
    /// Off: the transcript shows the talk alone, without the conduct tiers and their symbols (View > Mondada Transcript).
    var showMondada: Bool = (UserDefaults.standard.object(forKey: "showMondada") as? Bool) ?? true { didSet { UserDefaults.standard.set(showMondada, forKey: "showMondada"); updateTracks() } }
    /// The timeline's rows: all of them, or the talk only. Kept, not worked out on every drawing of the timeline.
    private(set) var visibleTracks: [Track] = []
    private func updateTracks() { visibleTracks = showMondada ? transcript.tracks : transcript.tracks.filter { $0.kind == "t" } }
    /// The share of the window's width that the video side takes. The divider between the sides is dragged to change it.
    var split: Double = (UserDefaults.standard.object(forKey: "split") as? Double) ?? 0.42 { didSet { UserDefaults.standard.set(split, forKey: "split") } }
    /// The large video style: the video side wide (V switches between this and the standard 40%).
    var largeVideo: Bool { get { split > 0.55 } set { split = newValue ? 0.8 : 0.42 } }
    var zoom: CGFloat = 1                        // video zoom, and the point of the picture held at the centre (0...1, y down)
    var cx: CGFloat = 0.5
    var cy: CGFloat = 0.5
    var copied = false
    var recents: [String] { AppPrefs.shared.recents }
    // a marked section and its saving (see Trim.swift)
    var inPoint: Double? = nil
    var outPoint: Double? = nil
    var leftSelection = false                 // play was sent past the end of the marked section, so it does not repeat
    var trimBusy = false
    var trimMessage: String? = nil
    // making a transcript (see Generate.swift)
    var genRunning = false
    var genStep = ""
    var genStepNo = 0
    var genLog: [String] = []
    var genError: String? = nil
    var genStarted: Date? = nil
    var genEstimate = 10
    var genVideoName = ""
    var askGenerate = false        // a video without a transcript was opened: offer to make one
    var askRegenerate = false      // the user asked for a new transcript where one exists
    var sidecarStamp: Date? = nil
    var watch: Timer?
    var genProcess: Process?
    var genTask: Task<Void, Never>?
    var genBuffer = ""
    var genCancelled = false
    var genSteps = 4
    var genNeedsPython = false     // the layout step found no Python 3: offer Apple's developer tools
    /// Advice to guide the Mondada transcript of this clip (who is who, what to look at, terms to use); kept for each video.
    var genAdvice: String = "" { didSet { if let v = videoURL, genAdvice != oldValue { ClipNotes.setDescription(genAdvice, for: v) } } }
    /// On: this clip has no talk, and its Mondada transcript describes the conduct alone; kept for each video.
    var genNoTalk = false { didSet { if let v = videoURL, genNoTalk != oldValue { ClipNotes.setNoTalk(genNoTalk, for: v) } } }
    /// The language of the clip for speech recognition, kept between launches.
    var genLanguage: String = UserDefaults.standard.string(forKey: "genLanguage") ?? NativeWords.defaultLanguage { didSet { UserDefaults.standard.set(genLanguage, forKey: "genLanguage") } }
    /// Goes up when a setting kept outside this state changes (the recogniser, speaker detection), so that views reading it redraw.
    var settingsTick = 0
    var genMondada: Bool = (UserDefaults.standard.object(forKey: "genMondada") as? Bool) ?? true { didSet { UserDefaults.standard.set(genMondada, forKey: "genMondada") } }   // off: the talk only
    var genDraftShown = false      // the words alone are on screen; the rest is still being made
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var rateObs: NSKeyValueObservation?
    let thumbs = ThumbCache()

    /// Starts the player's observers, the transcript file watch and the key monitor. Called when the window appears, not in
    /// init: SwiftUI may make a state value it then throws away, and that one must not leave monitors running.
    @ObservationIgnored private var started = false
    func start() {
        guard !started else { return }
        started = true
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        rateObs = player.observe(\.rate, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPlaying = p.rate != 0
                if self.isPlaying { AppPrefs.shared.playing(self) } else { self.slowClock.time = self.playClock.time }
            }
        }
        player.actionAtItemEnd = .pause
        // a slow look at the file as a safety net; the file-system watch below sees changes at once
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkSidecar(); self?.sharedCheck() } }
        RunLoop.main.add(timer, forMode: .common)       // also while a menu is open or the window is being resized
        watch = timer
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
          MainActor.assumeIsolated { () -> NSEvent? in
            // the monitor sees the keys of every window in the app: answer only for this one
            guard let self, self.videoURL != nil else { return ev }
            // if the window was never reported, the only window with a clip is this one's
            if self.window == nil, let ew = ev.window, AppPrefs.shared.windows.filter({ $0.videoURL != nil }).count == 1 { self.window = ew }
            guard let w = self.window, ev.window === w else { return ev }
            if ev.modifierFlags.contains(.command) || ev.modifierFlags.contains(.control) || ev.modifierFlags.contains(.option) { return ev }
            if NSApp.keyWindow?.firstResponder is NSTextView { return ev }
            let shift = ev.modifierFlags.contains(.shift)
            switch ev.keyCode {
            case 49: self.toggle(); return nil
            // While the video plays, Left is the Back button and Right goes to the end of the marked section. Paused, they step.
            case 123: if self.isPlaying && !shift { self.back() } else { self.step(shift ? -5 : -1) }; return nil
            case 124: if self.isPlaying && !shift, let sel = self.selection, self.time < sel.upperBound - 0.05 { self.skipToOut() } else { self.step(shift ? 5 : 1) }; return nil
            default: break
            }
            let key = ev.charactersIgnoringModifiers?.lowercased()
            if self.jklKeys, !shift, let key, ["j", "k", "l"].contains(key) {
                if ev.isARepeat { return nil }          // a key held down does not run through the speeds
                if key == "k" { self.player.pause() } else { self.shuttle(forward: key == "l") }
                return nil
            }
            switch key {
            case ",": self.frame(-1); return nil
            case ".": self.frame(1); return nil
            case "c": self.subtitles.toggle(); return nil
            case "b": self.back(); return nil
            case "l": self.loopPart(); return nil
            case "m": self.setMuted(!self.muted); return nil
            case "v": self.largeVideo.toggle(); return nil
            case "i": self.markIn(); return nil
            case "o": self.markOut(); return nil
            case "x": self.clearMarks(); return nil
            default: return ev
            }
          }
        }
    }

    /// The window is closing: stop everything this clip has running. (A single window used to live until the app quit.)
    func close() {
        sharedClosed()
        if server != nil { stopSharing() }
        if genRunning { cancelGenerate() }
        waveTask?.cancel(); waveTask = nil
        watch?.invalidate(); watch = nil
        fileWatch.forEach { $0.cancel() }; fileWatch = []
        if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
        if let o = observer { player.removeTimeObserver(o); observer = nil }
        rateObs?.invalidate(); rateObs = nil
        player.pause(); player.replaceCurrentItem(with: nil)
    }

    func mark(_ t: Double) { let v = min(max(0, t), max(0, duration)); if v != playStart { playStart = v } }
    /// Goes to the end of the marked section and plays on from there. A loop that is on stops.
    func skipToOut() {
        guard let sel = selection else { return }
        if loop == .part { loop = .off; loopWindow = nil }
        seek(sel.upperBound, mark: false)
    }
    /// Back: to the start of the marked section when there is one, otherwise to where play last started.
    func back() {
        if let sel = selection { seek(sel.lowerBound, keepLoop: true, mark: false); return }
        seek(playStart, keepLoop: loop == .part, mark: false)
    }
    func setMuted(_ m: Bool) { muted = m; player.isMuted = m }
    /// Repeats the stretch from where play last started to the present position. A second call stops it.
    func loopPart() {
        if loop == .part { loop = .off; loopWindow = nil; return }
        // a marked section is what repeats; without one, the stretch from where play last started to here
        let w: ClosedRange<Double>
        if let sel = selection { w = sel } else {
            let b = time
            guard b - playStart >= 0.2 else { return }
            w = playStart...b
        }
        loop = .part
        loopWindow = w
        seek(w.lowerBound, keepLoop: true, mark: false)
        if !isPlaying { player.playImmediately(atRate: rate) }
    }

    // zoom: the picture is enlarged about the point (cx, cy), which is kept inside the picture
    func setZoom(_ z: CGFloat) {
        zoom = min(8, max(1, z))
        let h = 0.5 / zoom
        cx = min(1 - h, max(h, cx)); cy = min(1 - h, max(h, cy))
    }
    func zoomTo(x: CGFloat, y: CGFloat, scale: CGFloat) { cx = x; cy = y; setZoom(scale) }
    func zoomReset() { cx = 0.5; cy = 0.5; zoom = 1 }
    func pan(dx: CGFloat, dy: CGFloat) { cx -= dx; cy -= dy; setZoom(zoom) }
    func zoomOn(_ st: Still) {
        seek(st.t)
        let src = transcript.sourceSize ?? videoSize
        guard let b = st.box, src.width > 0, src.height > 0, b.width > 0, b.height > 0 else { return }
        zoomTo(x: b.midX / src.width, y: b.midY / src.height, scale: min(6, 0.8 * min(src.width / b.width, src.height / b.height)))
    }
    func copyTranscript() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.plain, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.copied = false }
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        time = t
        if let w = loopWindow, isPlaying {
            if player.rate < 0 {        // backwards: from the start of the part to its end
                if t <= w.lowerBound || t > w.upperBound + 0.3 { seek(w.upperBound, keepLoop: true, mark: false) }
            } else if t >= w.upperBound || t < w.lowerBound - 0.3 { seek(w.lowerBound, keepLoop: true, mark: false) }
        }
        let i = transcript.index(at: t)
        if i != current { current = i }
    }

    func open(_ url: URL) {
        let url = ChilFile.video(in: url.standardizedFileURL)      // a Chil file opens the clip inside it
        opening = true
        Task { @MainActor in
            defer { self.opening = false }
            let asset = AVURLAsset(url: url)
            var dur = 0.0
            var size = CGSize(width: 16, height: 9)
            do {
                dur = try await asset.load(.duration).seconds
                if let tr = try await asset.loadTracks(withMediaType: .video).first {
                    let n = try await tr.load(.naturalSize)
                    let tf = try await tr.load(.preferredTransform)
                    let r = CGRect(origin: .zero, size: n).applying(tf)
                    size = CGSize(width: abs(r.width), height: abs(r.height))
                }
            } catch {
                self.message = "This file could not be opened as a video: \(error.localizedDescription)"
                return
            }
            self.sharedClosed()          // the clip shown before, if any
            self.videoURL = url
            self.genAdvice = ClipNotes.description(url)
            self.genNoTalk = ClipNotes.noTalk(url)
            self.duration = dur
            self.videoSize = size
            self.player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            self.thumbs.setAsset(asset)
            self.film.setAsset(asset) { [weak self] in self?.filmTick.bump() }
            self.waveTask?.cancel(); self.wave = []; self.wavePauses = []
            self.waveTask = Task.detached(priority: .utility) { [weak self] in
                let v = await Wave.levels(video: url)
                await MainActor.run {
                    guard let self, self.videoURL == url, !v.isEmpty else { return }
                    self.wavePauses = Wave.pauses(v); self.wave = v
                }
            }
            self.time = 0
            self.loopWindow = nil
            self.playStart = 0
            if self.loop == .part { self.loop = .off }
            self.zoomReset()
            self.player.isMuted = self.muted
            self.clearMarks()
            // the transcript sits beside the video: clip.mov -> clip.txt
            let side = url.deletingPathExtension().appendingPathExtension("txt")
            self.loadSidecar(side)
            if !FileManager.default.fileExists(atPath: side.path), !self.genRunning, ProcessInfo.processInfo.environment["TV_SNAPSHOT"] == nil { self.askGenerate = true }
            else if FileManager.default.fileExists(atPath: side.path), ProcessInfo.processInfo.environment["TV_SNAPSHOT"] == nil { self.timeSidecarIfNeeded(video: url, side: side) }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            AppPrefs.shared.remember(url)
            if ProcessInfo.processInfo.environment["TV_SNAPSHOT"] == nil { ChilLinks.shared.offerReturn(url); self.sharedOpened() }
        }
    }

    /// When the transcript file was last changed on disk, as last seen.
    func stamp(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
    /// Reads the transcript again when its file has been edited and saved in another app, or has appeared or gone.
    func checkSidecar() {
        guard let side = sidecarURL, videoURL != nil else { return }
        if fileWatch.isEmpty { watchFile(side) }
        let now = stamp(side)
        if now != sidecarStamp { loadSidecar(side) }
    }
    func openPlainText() {
        guard let side = sidecarURL, FileManager.default.fileExists(atPath: side.path) else { return }
        NSWorkspace.shared.open(side)
    }

    // Watches the transcript file and its folder, so that a change saved in another app shows at once. The folder is watched
    // too because many editors save by writing a new file and renaming it over the old one, which a watch on the file misses.
    @ObservationIgnored private var fileWatch: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var watched: URL?
    private func watchFile(_ url: URL) {
        guard watched != url || fileWatch.isEmpty else { return }
        fileWatch.forEach { $0.cancel() }; fileWatch = []
        watched = url
        for (path, events) in [(url.path, DispatchSource.FileSystemEvent([.write, .extend, .delete, .rename, .attrib])),
                               (url.deletingLastPathComponent().path, DispatchSource.FileSystemEvent.write)] {
            let fd = Darwin.open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
            src.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // the file was replaced: watch the new one
                    if path == url.path, !src.data.intersection([.delete, .rename]).isEmpty { self.fileWatch.forEach { $0.cancel() }; self.fileWatch = [] }
                    // let the saving app finish writing before reading
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { self.checkSidecar() } }
                }
            }
            src.setCancelHandler { Darwin.close(fd) }
            src.resume()
            fileWatch.append(src)
        }
    }

    func loadSidecar(_ side: URL) {
        sidecarURL = side
        watchFile(side)
        sidecarStamp = stamp(side)
        if let text = Transcript.read(side) {
            transcript = Transcript.parse(text, duration: duration)
            message = transcript.lines.isEmpty ? "\(side.lastPathComponent) has no lines that start with a time, such as 0:08.0. Its text is shown as notes." : nil
        } else {
            transcript = Transcript()
            message = "No transcript file found. Expected \(side.lastPathComponent) beside the video."
        }
        current = transcript.index(at: time)
        server?.changed()
    }

    func reloadTranscript() { if let s = sidecarURL { loadSidecar(s) } }

    func seek(_ t: Double, keepLoop: Bool = false, mark: Bool = true) {
        let tt = min(max(0, t), max(0, duration))
        if mark { self.mark(tt) }
        chase(tt)
        time = tt
        let i = transcript.index(at: tt)
        if i != current { current = i }
        if !keepLoop { setLoopWindow(at: tt) }
    }

    /// Moving while a timeline is dragged: only the picture, the playhead and the current line follow. Where play started
    /// and the loop are set once, when the drag ends (seek). Each change to those redraws the whole window, which during a
    /// drag of 60 moves a second made the app stall.
    func scrub(_ t: Double) {
        let tt = min(max(0, t), max(0, duration))
        chase(tt)
        time = tt
        let i = transcript.index(at: tt)
        if i != current { current = i }
    }

    // Seeks go one at a time: while one is under way, only the latest wanted time is kept, and it is sought when the
    // first is done. Without this a fast drag queued dozens of exact seeks, each decoding frames, and the picture lagged.
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var chaseTarget: Double? = nil
    private func chase(_ t: Double) {
        chaseTarget = t
        guard !seeking else { return }
        seeking = true
        seekNext()
    }
    private func seekNext() {
        guard let t = chaseTarget else { seeking = false; return }
        chaseTarget = nil
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.seekNext() }
        }
    }

    func setLoopWindow(at t: Double) {
        switch loop {
        case .off: if loopWindow != nil { loopWindow = nil }
        case .part:
            if let w = loopWindow, t >= w.lowerBound - 0.05, t <= w.upperBound + 0.05 { return }
            loop = .off; loopWindow = nil
        case .line:
            if let i = transcript.index(at: t) { let l = transcript.lines[i]; loopWindow = l.t0...max(l.t1, l.t0 + 0.3) } else { loopWindow = nil }
        case .s1: loopWindow = t...(t + 1)
        case .s2: loopWindow = t...(t + 2)
        case .s5: loopWindow = t...(t + 5)
        }
    }

    func toggle() {
        if isPlaying { player.pause() } else {
            if duration > 0, time >= duration - 0.05 { seek(0) }
            if loopWindow == nil || loop != .part { mark(time) }
            player.playImmediately(atRate: rate)
        }
    }
    /// J and L: plays backwards or forwards at the chosen speed. Again in the same direction doubles it, up to eight times.
    func shuttle(forward: Bool) {
        guard let item = player.currentItem else { return }
        let now = player.rate
        if now == 0 {
            if forward, duration > 0, time >= duration - 0.05 { seek(0) }
            if loopWindow == nil || loop != .part { mark(time) }
        }
        let same = forward ? now > 0 : now < 0
        var speed = same ? min(abs(now) * 2, rate * 8) : rate
        if forward {
            if speed > 2, !item.canPlayFastForward { speed = 2 }
            player.playImmediately(atRate: speed)
        } else {
            guard item.canPlayReverse else { return }
            if speed > 1, !item.canPlayFastReverse { speed = 1 }
            player.rate = -speed
        }
    }
    func step(_ d: Double) { seek(time + d) }
    func frame(_ n: Int) { player.pause(); player.currentItem?.step(byCount: n) }
    func setRate(_ r: Float) { rate = r; if isPlaying { player.rate = r } }
    func seekLine(_ i: Int) { guard transcript.lines.indices.contains(i) else { return }; seek(transcript.lines[i].t0 + 0.001) }
    var windowTitle: String { videoURL?.lastPathComponent ?? "Chil" }
}

/// Stills are cut from the original video at the still's time, cropped to its box.
final class ThumbCache {
    private var gen: AVAssetImageGenerator?
    private var cache: [Int: NSImage] = [:]
    private let lock = NSLock()
    func setAsset(_ a: AVAsset) {
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        lock.lock(); gen = g; cache = [:]; lock.unlock()
    }
    func image(for s: Still, sourceSize: CGSize?) async -> NSImage? {
        let (c, g) = lock.withLock { (cache[s.id], gen) }
        if let c { return c }
        guard let g else { return nil }
        guard let r = try? await g.image(at: CMTime(seconds: s.t, preferredTimescale: 600)) else { return nil }
        var cg = r.image
        if var b = s.box {
            if let ss = sourceSize, ss.width > 0, ss.height > 0 {      // boxes are in the declared frame size; this file may be a larger or smaller copy
                let fx = CGFloat(cg.width) / ss.width, fy = CGFloat(cg.height) / ss.height
                b = CGRect(x: b.minX * fx, y: b.minY * fy, width: b.width * fx, height: b.height * fy)
            }
            if let cut = cg.cropping(to: b.integral) { cg = cut }
        }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        lock.withLock { cache[s.id] = img }
        return img
    }
}

/// Small pictures of the video, one for each second, made when the timeline needs them.
final class FilmCache {
    private var gen: AVAssetImageGenerator?
    private(set) var images: [Int: CGImage] = [:]
    private var pending: Set<Int> = []
    private var ready: (() -> Void)?
    private var serial = 0
    func setAsset(_ a: AVAsset, ready: @escaping () -> Void) {
        let g = AVAssetImageGenerator(asset: a)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 220, height: 220)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)       // a near frame is enough, and much quicker to get
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen = g; images = [:]; pending = []; self.ready = ready; serial += 1
    }
    /// Asks for the pictures of these seconds. Call on the main thread.
    func want(_ seconds: ClosedRange<Int>) {
        guard let g = gen else { return }
        let mine = serial
        for s in seconds where s >= 0 && images[s] == nil && !pending.contains(s) {
            pending.insert(s)
            Task {
                let img = try? await g.image(at: CMTime(seconds: Double(s) + 0.5, preferredTimescale: 600)).image
                await MainActor.run {
                    guard mine == self.serial else { return }
                    self.pending.remove(s)
                    if let img { self.images[s] = img; self.ready?() }
                }
            }
        }
    }
}

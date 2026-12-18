import SwiftUI
import AVFoundation
import UIKit

/// The play position, kept apart so that only the views that show it are drawn again as the video plays.
final class PadClock: ObservableObject { @Published var t: Double = 0 }

@MainActor final class PadState: ObservableObject {
    static let shared = PadState()
    let player = AVPlayer()
    let clock = PadClock()

    // the folder the person gave Chil, and the clips in it
    @Published var folder: URL?
    @Published var videos: [URL] = []
    // the open clip
    @Published var videoURL: URL?
    @Published var sidecar: URL?
    @Published var transcript = Transcript() { didSet { transcriptRev += 1 } }
    @Published var duration: Double = 0
    @Published var videoSize = CGSize(width: 16, height: 9)
    @Published var playing = false
    @Published var current: Int? = nil
    @Published var follow = true
    @Published var showMondada = true
    @Published var showStills = true
    @Published var largeStills = false            // the Stills button steps through off, small and large
    private(set) var transcriptRev = 0            // goes up with each new transcript, so that a line can tell its text changed
    @Published var wave: [Float] = []
    var pauses: [(Double, Double)] = []
    @Published var stills: [Int: UIImage] = [:]
    @Published var message: String? = nil
    // editing
    @Published var editing: Int? = nil          // index of the line being edited
    @Published var editText = ""
    var editOld: [String] = []
    var editStart = 0
    // the Mac's controls
    @Published var loop: LoopMode = .off
    @Published var loopWindow: ClosedRange<Double>? = nil
    @Published var playStart: Double = 0
    @Published var inPoint: Double? = nil
    @Published var outPoint: Double? = nil
    @Published var muted = false
    @Published var subtitles = false
    @Published var zoom: CGFloat = 1
    @Published var cx: CGFloat = 0.5
    @Published var cy: CGFloat = 0.5
    @Published var split: CGFloat = (UserDefaults.standard.object(forKey: "split") as? CGFloat) ?? 0.45 { didSet { UserDefaults.standard.set(split, forKey: "split") } }
    @Published var trimBusy = false
    // sharing
    var server: PadServer?
    var shareStills: [Int: String] = [:]
    @Published var shareLinks: [String] = []
    @Published var shareViewers = 0
    @Published var sharePreparing = false
    @Published var shareError: String? = nil
    @Published var showShare = false
    @Published var showExport = false

    private var timeObs: Any?
    private var stamp: Date?
    private var poll: Timer?
    private var waveTask: Task<Void, Never>?
    private var stillTask: Task<Void, Never>?
    private var rate: Float = 1

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                let s = t.seconds.isFinite ? t.seconds : 0
                self.clock.t = s
                if let w = self.loopWindow, self.player.rate > 0, s >= w.upperBound { self.seek(w.lowerBound, keepLoop: true, mark: false); return }
                let k = self.transcript.index(at: s)
                if k != self.current { self.current = k }
                let p = self.player.rate != 0
                if p != self.playing { self.playing = p }
            }
        }
        restoreFolder()
    }

    var time: Double { clock.t }

    // MARK: folder

    func useFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { message = "Chil was not given access to that folder."; return }
        folder?.stopAccessingSecurityScopedResource()
        folder = url
        if let b = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(b, forKey: "folder") }
        listVideos()
    }

    private func restoreFolder() {
        guard let b = UserDefaults.standard.data(forKey: "folder") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: b, options: [], relativeTo: nil, bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() else { return }
        folder = url
        if stale, let nb = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(nb, forKey: "folder") }
        listVideos()
    }

    /// The clips in the folder and one level down. A clip in iCloud that is not on this iPad yet shows as ".name.icloud": it is listed by its own name and fetched when opened.
    func listVideos() {
        guard let f = folder else { videos = []; return }
        func clips(in d: URL) -> ([URL], [URL]) {
            let all = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
            var vids: [URL] = [], dirs: [URL] = []
            for u in all {
                var name = u.lastPathComponent
                if name.hasPrefix("."), name.hasSuffix(".icloud") { name = String(name.dropFirst().dropLast(7)) }
                else if name.hasPrefix(".") { continue }
                let real = d.appendingPathComponent(name)
                if ["mov", "mp4", "m4v"].contains(real.pathExtension.lowercased()) { vids.append(real) }
                else if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { dirs.append(u) }
            }
            return (vids, dirs)
        }
        let (top, dirs) = clips(in: f)
        var out = top
        for d in dirs { out += clips(in: d).0 }     // a folder per clip is common
        videos = out.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Makes sure a file is on this iPad: a file in iCloud that is not downloaded is fetched, and this waits until it is all here.
    nonisolated static func fetch(_ u: URL, say: @escaping @Sendable (String) -> Void = { _ in }) async -> Bool {
        let fm = FileManager.default
        let placeholder = u.deletingLastPathComponent().appendingPathComponent("." + u.lastPathComponent + ".icloud")
        if !fm.fileExists(atPath: u.path) && !fm.fileExists(atPath: placeholder.path) { return false }
        try? fm.startDownloadingUbiquitousItem(at: u)
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        for i in 0..<1200 {                     // up to ten minutes
            var v = u; v.removeAllCachedResourceValues()
            guard let r = try? v.resourceValues(forKeys: keys) else { if fm.fileExists(atPath: u.path) { break }; try? await Task.sleep(nanoseconds: 500_000_000); continue }
            if r.isUbiquitousItem != true || r.ubiquitousItemDownloadingStatus == .current { break }
            if r.ubiquitousItemDownloadingError != nil { return false }
            if i % 4 == 0 {
                let have = Double(r.totalFileAllocatedSize ?? 0), all = Double(r.fileSize ?? 0)
                say(all > 0 ? "Downloading \(u.lastPathComponent) from iCloud: \(Int(min(99, have / all * 100)))%" : "Downloading \(u.lastPathComponent) from iCloud…")
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                var err: NSError?
                var ok = false
                NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { real in ok = fm.isReadableFile(atPath: real.path) }
                c.resume(returning: ok)
            }
        }
    }

    func hasTranscript(_ v: URL) -> Bool {
        let t = v.deletingPathExtension().appendingPathExtension("txt")
        return FileManager.default.fileExists(atPath: t.path) || FileManager.default.fileExists(atPath: t.deletingLastPathComponent().appendingPathComponent("." + t.lastPathComponent + ".icloud").path)
    }

    // MARK: open a clip

    func open(_ url: URL) {
        if server != nil { stopSharing() }
        player.pause()
        message = nil
        message = "Getting \(url.lastPathComponent) ready…"
        Task {
            let side = url.deletingPathExtension().appendingPathExtension("txt")
            guard await PadState.fetch(url, say: { t in Task { @MainActor in PadState.shared.message = t } }) else { message = "\(url.lastPathComponent) could not be fetched. Open it once in the Files app, or check that iCloud Drive is on, then try again."; return }
            _ = await PadState.fetch(side)
            let asset = AVURLAsset(url: url)
            do {
                let dur = try await asset.load(.duration).seconds
                var size = CGSize(width: 16, height: 9)
                if let tr = try await asset.loadTracks(withMediaType: .video).first {
                    let n = try await tr.load(.naturalSize), tf = try await tr.load(.preferredTransform)
                    let r = CGRect(origin: .zero, size: n).applying(tf)
                    size = CGSize(width: abs(r.width), height: abs(r.height))
                }
                videoURL = url; duration = dur; videoSize = size
                player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
                clock.t = 0; current = nil; editing = nil
                loop = .off; loopWindow = nil; playStart = 0; inPoint = nil; outPoint = nil; zoomReset()
                player.isMuted = muted
                message = nil
                loadSidecar(side)
                startWave(url); startStills(url)
                poll?.invalidate()
                poll = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFile() } }
            } catch { message = "\(url.lastPathComponent) could not be opened as a video: \(error.localizedDescription)" }
        }
    }

    func close() {
        if server != nil { stopSharing() }
        player.pause(); player.replaceCurrentItem(with: nil)
        poll?.invalidate(); poll = nil
        videoURL = nil; sidecar = nil; transcript = Transcript(); stills = [:]; wave = []; pauses = []
        listVideos()
    }

    func loadSidecar(_ side: URL) {
        sidecar = side
        stamp = modDate(side)
        if let text = Transcript.read(side) {
            transcript = Transcript.parse(text, duration: duration)
            message = transcript.lines.isEmpty ? "\(side.lastPathComponent) has no lines that start with a time." : nil
        } else {
            transcript = Transcript()
            message = "No transcript beside this video. Expected \(side.lastPathComponent) in the same folder."
        }
        current = transcript.index(at: time)
        server?.changed()
    }

    private func modDate(_ u: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date }

    /// Reads the transcript again when another program (or the Mac, through iCloud) changed it.
    private func checkFile() {
        guard let s = sidecar, editing == nil else { return }
        let d = modDate(s)
        if d != stamp { let wasStills = transcript.stills.count; loadSidecar(s); if transcript.stills.count != wasStills, let v = videoURL { startStills(v) } }
    }

    private func startWave(_ url: URL) {
        waveTask?.cancel(); wave = []; pauses = []
        waveTask = Task.detached(priority: .utility) { [weak self] in
            let v = await Wave.levels(video: url)
            await MainActor.run {
                guard let self, self.videoURL == url, !v.isEmpty else { return }
                self.pauses = Wave.pauses(v); self.wave = v
            }
        }
    }

    private func startStills(_ url: URL) {
        stillTask?.cancel(); stills = [:]
        let list = transcript.stills.values.sorted { $0.id < $1.id }, src = transcript.sourceSize, size = videoSize
        stillTask = Task.detached(priority: .utility) { [weak self] in
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            for s in list {
                if Task.isCancelled { return }
                guard var cg = try? await g.image(at: CMTime(seconds: s.t, preferredTimescale: 600)).image else { continue }
                if let b = s.box, b.width > 1, b.height > 1 {
                    let sx = CGFloat(cg.width) / (src?.width ?? size.width), sy = CGFloat(cg.height) / (src?.height ?? size.height)
                    let r = CGRect(x: b.minX * sx, y: b.minY * sy, width: b.width * sx, height: b.height * sy).integral
                    if let c = cg.cropping(to: r) { cg = c }
                }
                let img = UIImage(cgImage: cg)
                await MainActor.run { if self?.videoURL == url { self?.stills[s.id] = img } }
            }
        }
    }

    // MARK: playing

    func toggle() {
        if player.rate != 0 { player.pause(); return }
        if duration > 0, time >= duration - 0.05 { seek(0) }
        if loopWindow == nil || loop != .part { mark(time) }
        player.rate = rate
    }
    func seek(_ t: Double, keepLoop: Bool = false, mark doMark: Bool = true) {
        let tt = min(max(0, t), max(0, duration))
        if doMark { mark(tt) }
        chase(tt)
        clock.t = tt
        let i = transcript.index(at: tt); if i != current { current = i }
        if !keepLoop { setLoopWindow(at: tt) }
    }
    /// While a bar is dragged only the picture, the playhead and the current line follow; where play started and the loop
    /// are set when the drag ends (seek). Changing those redraws much of the screen, too often for a drag.
    func scrub(_ t: Double) {
        let tt = min(max(0, t), max(0, duration))
        chase(tt)
        clock.t = tt
        let i = transcript.index(at: tt); if i != current { current = i }
    }
    // One seek at a time: while one is under way only the latest wanted time is kept, so a fast drag does not queue up seeks.
    private var seeking = false
    private var chaseTarget: Double? = nil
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
    func step(_ d: Double) { seek(time + d) }
    func frame(_ n: Int) { player.pause(); player.currentItem?.step(byCount: n) }
    func seekLine(_ i: Int) { guard transcript.lines.indices.contains(i) else { return }; seek(transcript.lines[i].t0 + 0.001) }
    func playLine(_ i: Int) { seekLine(i); player.rate = rate }
    func mark(_ t: Double) { let v = min(max(0, t), max(0, duration)); if v != playStart { playStart = v } }
    /// The marked section, when both ends are set and it has some length.
    var selection: ClosedRange<Double>? {
        guard let a = inPoint, let b = outPoint, b - a >= 0.2 else { return nil }
        return a...b
    }
    /// Back: to the start of the marked section, or without one to where play last started.
    func back() {
        if let sel = selection { seek(sel.lowerBound, keepLoop: true, mark: false); return }
        seek(playStart, keepLoop: loop == .part, mark: false)
    }
    /// Repeats the marked section, or the stretch from where play last started to here. Again stops it.
    func loopPart() {
        if loop == .part { loop = .off; loopWindow = nil; return }
        let w: ClosedRange<Double>
        if let sel = selection { w = sel } else { guard time - playStart >= 0.2 else { return }; w = playStart...time }
        loop = .part; loopWindow = w
        seek(w.lowerBound, keepLoop: true, mark: false)
        if player.rate == 0 { player.rate = rate }
    }
    func setLoop(_ m: LoopMode) { if m == .part { loopPart() } else { loop = m; loopWindow = nil; setLoopWindow(at: time) } }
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
    /// Marking In or Out a second time at the same place clears the marks.
    func markIn() {
        if let i = inPoint, abs(i - time) < 0.08 { clearMarks(); return }
        if let o = outPoint, abs(o - time) < 0.08 { clearMarks(); return }
        inPoint = time
        if let o = outPoint, o <= time { outPoint = nil }
    }
    func markOut() {
        if let o = outPoint, abs(o - time) < 0.08 { clearMarks(); return }
        if let i = inPoint, abs(i - time) < 0.08 { clearMarks(); return }
        outPoint = time
        if let i = inPoint, i >= time { inPoint = nil }
    }
    func clearMarks() { inPoint = nil; outPoint = nil }
    func setMuted(_ m: Bool) { muted = m; player.isMuted = m }
    // zoom: the picture is enlarged about (cx, cy), which stays inside the picture
    func setZoom(_ z: CGFloat) { zoom = min(8, max(1, z)); let h = 0.5 / zoom; cx = min(1 - h, max(h, cx)); cy = min(1 - h, max(h, cy)) }
    func zoomReset() { cx = 0.5; cy = 0.5; zoom = 1 }
    func pan(dx: CGFloat, dy: CGFloat) { cx -= dx; cy -= dy; setZoom(zoom) }
    func zoomOn(_ st: Still) {
        seek(st.t)
        let src = transcript.sourceSize ?? videoSize
        guard let b = st.box, src.width > 0, src.height > 0, b.width > 0, b.height > 0 else { return }
        cx = b.midX / src.width; cy = b.midY / src.height
        setZoom(min(6, 0.8 * min(src.width / b.width, src.height / b.height)))
    }
    func setRate(_ r: Float) { rate = r; if player.rate != 0 { player.rate = r } }
    var currentRate: Float { rate }
    /// J and L: play backwards or forwards, faster with each press. K pauses.
    func shuttle(forward: Bool) {
        let now = player.rate
        if now == 0, loopWindow == nil || loop != .part { mark(time) }
        let same = forward ? now > 0 : now < 0
        var speed = same ? min(abs(now) * 2, 8) : rate
        if forward { player.rate = speed }
        else { guard player.currentItem?.canPlayReverse == true else { return }; if speed > 1, player.currentItem?.canPlayFastReverse != true { speed = 1 }; player.rate = -speed }
    }

    // MARK: the file, line by line

    func fileLines() -> [String]? {
        guard let s = sidecar, let text = Transcript.read(s) else { return nil }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }

    /// The lines of the file that belong to one line of talk: its own and the rows under it.
    func span(of line: TLine, in lines: [String]) -> Range<Int>? {
        guard line.src >= 0, line.src < lines.count else { return nil }
        var end = line.src + 1
        while end < lines.count {
            let l = lines[end]
            if l.trimmingCharacters(in: .whitespaces).isEmpty || !(l.hasPrefix(" ") || l.hasPrefix("\t")) { break }
            if l.range(of: "^\\s{0,6}\\d+:\\d{1,2}", options: .regularExpression) != nil { break }
            end += 1
        }
        return line.src..<end
    }

    func write(_ lines: [String]) -> String? {
        guard let s = sidecar else { return "No transcript file." }
        do { try lines.joined(separator: "\n").write(to: s, atomically: true, encoding: .utf8) } catch { return "The change could not be saved: \(error.localizedDescription)" }
        let t = time; loadSidecar(s); current = transcript.index(at: t)
        return nil
    }

    func beginEdit(_ i: Int) {
        guard transcript.lines.indices.contains(i), let lines = fileLines(), let r = span(of: transcript.lines[i], in: lines) else { return }
        player.pause()
        editOld = Array(lines[r]); editStart = r.lowerBound
        editText = editOld.joined(separator: "\n")
        editing = i
    }

    func commitEdit() {
        guard editing != nil else { return }
        var new = editText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ").components(separatedBy: "\n")
        while let l = new.last, l.trimmingCharacters(in: .whitespaces).isEmpty { new.removeLast() }
        defer { editing = nil }
        if new == editOld || new.isEmpty { return }
        guard var lines = fileLines(), editStart + editOld.count <= lines.count, Array(lines[editStart..<(editStart + editOld.count)]) == editOld else {
            message = "The transcript was changed elsewhere while you were editing, so your change was not saved. Edit the line again."
            if let s = sidecar { loadSidecar(s) }
            return
        }
        lines.replaceSubrange(editStart..<(editStart + editOld.count), with: new)
        message = write(lines)
    }

    func renameSpeaker(_ old: String, to raw: String) -> String? {
        let new = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard !new.isEmpty, new.range(of: "^[A-Z0-9ÆØÅÄÖÜ]+$", options: .regularExpression) != nil else { return "Use letters and digits only, with no spaces." }
        if new == old { return nil }
        if transcript.speakers.contains(new) { return "\(new) is already a speaker in this transcript." }
        guard let lines = fileLines() else { return "The transcript file could not be read." }
        switch SpeakerRename.rename(lines, from: old, to: new) {
        case .failure(.notFound): return "\(old) was not found in the file."
        case .failure(.tooLong(let n)): return "The columns of this transcript leave room for \(n) characters."
        case .success(let out): return write(out)
        }
    }

    func colour(_ spk: String) -> Color {
        let id = spk.trimmingCharacters(in: CharacterSet(charactersIn: "() "))
        guard let i = transcript.speakers.firstIndex(of: id) else { return Th.fg }
        return Th.speakers[i % Th.speakers.count]
    }
}

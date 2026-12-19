import AVFoundation
import AppKit

/// The parts of making a transcript that used to need ffmpeg and Python packages: clip facts, words, silences,
/// contact sheets, close-ups. generate.sh runs the app's own program with one of these commands.
enum Helper {
    static func start(_ a: [String]) -> Bool {
        guard a.count > 1, ["--prep", "--closeup", "--strip", "--sound", "--rename", "--wave"].contains(a[1]) else { return false }
        setvbuf(stdout, nil, _IOLBF, 0)
        Task {
            do {
                switch a[1] {
                case "--prep" where a.count >= 5: try await prep(video: URL(fileURLWithPath: a[2]), work: URL(fileURLWithPath: a[3]), language: a[4])
                case "--closeup" where a.count >= 9: try await closeup(video: URL(fileURLWithPath: a[2]), t: num(a[3]), box: CGRect(x: num(a[4]), y: num(a[5]), width: num(a[6]), height: num(a[7])), out: URL(fileURLWithPath: a[8]))
                case "--strip" where a.count >= 7:
                    let box = a.count >= 11 ? CGRect(x: num(a[7]), y: num(a[8]), width: num(a[9]), height: num(a[10])) : nil
                    try await strip(video: URL(fileURLWithPath: a[2]), out: URL(fileURLWithPath: a[3]), start: num(a[4]), fps: max(0.2, num(a[5])), count: min(48, max(1, Int(num(a[6])))), box: box)
                case "--sound" where a.count >= 4:
                    let tmp = try await NativeWords.extractAudio(from: URL(fileURLWithPath: a[2])), out = URL(fileURLWithPath: a[3])
                    try? FileManager.default.removeItem(at: out); try FileManager.default.moveItem(at: tmp, to: out)
                case "--rename" where a.count >= 5:     // FILE OLD NEW: prints the renamed file
                    let lines = try String(contentsOfFile: a[2], encoding: .utf8).components(separatedBy: "\n")
                    switch SpeakerRename.rename(lines, from: a[3], to: a[4]) {
                    case .success(let out): print(out.joined(separator: "\n"))
                    case .failure(let f): throw WordsError("rename: \(f)")
                    }
                case "--wave" where a.count >= 3:       // VIDEO: prints the number of levels and the pauses
                    let v = await Wave.levels(video: URL(fileURLWithPath: a[2]))
                    let ps = Wave.pauses(v)
                    print("levels: \(v.count), pauses: \(ps.count)")
                    for p in ps.prefix(12) { print(String(format: "%7.2f %7.2f  (%.1f)", p.0, p.1, p.1 - p.0)) }
                default: throw WordsError("wrong arguments")
                }
                exit(0)
            } catch { print("FAILED \(error.localizedDescription)"); exit(1) }
        }
        return true
    }
    static func num(_ s: String) -> Double { Double(s) ?? 0 }

    static func generator(_ video: URL, maxWidth: CGFloat?) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        g.appliesPreferredTrackTransform = true; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        if let w = maxWidth { g.maximumSize = CGSize(width: w, height: 0) }
        return g
    }
    static func write(_ cg: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: cg)
        let png = url.pathExtension.lowercased() == "png"
        guard let d = rep.representation(using: png ? .png : .jpeg, properties: png ? [:] : [.compressionFactor: 0.8]) else { throw WordsError("The picture could not be written.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: url)
    }
    static func stamp(_ t: Double) -> String { String(format: "%02d:%02d:%06.3f", Int(t) / 3600, Int(t) % 3600 / 60, t - Double(60 * (Int(t) / 60))) }

    /// Frames side by side, four to a row, each with its clip time in the corner.
    static func tile(_ frames: [(CGImage, Double)]) throws -> CGImage {
        guard let first = frames.first else { throw WordsError("No frames could be cut from the video.") }
        let w = 480, h = max(2, Int((480.0 * Double(first.0.height) / Double(max(1, first.0.width))).rounded()))
        let cols = 4, rows = (frames.count + cols - 1) / cols
        guard let ctx = CGContext(data: nil, width: w * cols, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw WordsError("The sheet could not be drawn.") }
        ctx.setFillColor(.black); ctx.fill(CGRect(x: 0, y: 0, width: w * cols, height: h * rows))
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        let font = NSFont(name: "Menlo-Bold", size: 20) ?? NSFont.monospacedSystemFont(ofSize: 20, weight: .bold)
        for (i, f) in frames.enumerated() {
            let x = (i % cols) * w, y = (rows - 1 - i / cols) * h
            ctx.draw(f.0, in: CGRect(x: x, y: y, width: w, height: h))
            let s = NSAttributedString(string: stamp(f.1), attributes: [.font: font, .foregroundColor: NSColor.white])
            let size = s.size()
            ctx.setFillColor(.black); ctx.fill(CGRect(x: CGFloat(x) + 2, y: CGFloat(y + h) - size.height - 9, width: size.width + 8, height: size.height + 6))
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
            s.draw(at: CGPoint(x: CGFloat(x) + 6, y: CGFloat(y + h) - size.height - 6))
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let out = ctx.makeImage() else { throw WordsError("The sheet could not be drawn.") }
        return out
    }
    static func frames(_ g: AVAssetImageGenerator, times: [Double], box: CGRect? = nil) async -> [(CGImage, Double)] {
        var out: [(CGImage, Double)] = []
        for t in times {
            guard let r = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { continue }
            var cg = r.image
            if let b = box, let cut = cg.cropping(to: b.integral) { cg = cut }
            out.append((cg, t))
        }
        return out
    }

    static func closeup(video: URL, t: Double, box: CGRect, out: URL) async throws {
        let g = generator(video, maxWidth: nil)
        guard let f = await frames(g, times: [t], box: box.width > 1 && box.height > 1 ? box : nil).first else { throw WordsError("No frame at \(t) s.") }
        let cg = f.0, w = 900, h = max(2, Int((900.0 * Double(cg.height) / Double(max(1, cg.width))).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw WordsError("The close-up could not be drawn.") }
        ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        try write(ctx.makeImage()!, to: out); print(out.path)
    }
    static func strip(video: URL, out: URL, start: Double, fps: Double, count: Int, box: CGRect?) async throws {
        let g = generator(video, maxWidth: box == nil ? 480 : nil)
        let fs = await frames(g, times: (0..<count).map { start + Double($0) / fps }, box: box)
        try write(try tile(fs), to: out); print(out.path)
    }

    /// Silent stretches: where the level stays under -35 dB for a quarter of a second or more.
    static func silences(video: URL) async -> [(Double, Double)] {
        let asset = AVURLAsset(url: video)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let rate = 16000.0
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(o); guard reader.startReading() else { return [] }
        let floor = Int16(32768 * pow(10, -35.0 / 20)), block = 160
        var out: [(Double, Double)] = [], n = 0, quietFrom: Int? = nil, peak: Int16 = 0, inBlock = 0
        func close(_ end: Int) { if let q = quietFrom, Double(end - q) / rate >= 0.25 { out.append((Double(q) / rate, Double(end) / rate)) }; quietFrom = nil }
        while let buf = o.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(buf) {
            var len = 0; var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let p = ptr else { continue }
            p.withMemoryRebound(to: Int16.self, capacity: len / 2) { s in
                for i in 0..<(len / 2) {
                    let v = s[i] == Int16.min ? Int16.max : abs(s[i]); if v > peak { peak = v }
                    inBlock += 1; n += 1
                    if inBlock == block {
                        if peak < floor { if quietFrom == nil { quietFrom = n - block } } else { close(n - block) }
                        peak = 0; inBlock = 0
                    }
                }
            }
        }
        close(n)
        return out
    }

    static func prep(video: URL, work: URL, language: String) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: work.appendingPathComponent("sheets"), withIntermediateDirectories: true)
        let asset = AVURLAsset(url: video)
        let dur = try await asset.load(.duration).seconds
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else { throw WordsError("This file has no video.") }
        let n = try await vt.load(.naturalSize), tf = try await vt.load(.preferredTransform), fps = try await vt.load(.nominalFrameRate)
        let r = CGRect(origin: .zero, size: n).applying(tf)
        let meta: [String: Any] = ["name": video.lastPathComponent, "video": video.path, "dur": (dur * 100).rounded() / 100, "fps": Double(fps), "w": Int(abs(r.width)), "h": Int(abs(r.height))]
        try JSONSerialization.data(withJSONObject: meta).write(to: work.appendingPathComponent("meta.json"))
        print("clip: \(video.lastPathComponent), \(Int(dur)) s, \(Int(abs(r.width)))x\(Int(abs(r.height)))")

        // a clip without sound, or without words, still gets its frames: its transcript then describes the conduct alone
        let hasSound = !((try? await asset.loadTracks(withMediaType: .audio)) ?? []).isEmpty
        let words = hasSound ? try await NativeWords.recognise(video: video, language: language) { print($0) } : []
        if !hasSound { print("This clip has no sound track") }
        let list = words.map { w -> [String: Any] in
            var d: [String: Any] = ["w": w.w, "t0": (w.t0 * 100).rounded() / 100, "t1": (w.t1 * 100).rounded() / 100, "p": (w.p * 100).rounded() / 100]
            if let sp = w.sp { d["sp"] = SpeakerTurns.name(sp); d["ov"] = w.ov }
            return d
        }
        try JSONSerialization.data(withJSONObject: list).write(to: work.appendingPathComponent("asr_native.json"))
        let whisper = Recogniser.chosen == .whisper
        let told = words.contains { $0.sp != nil }
        var txt = words.isEmpty ? (hasSound ? "== No words were recognised in this clip ==\n" : "== This clip has no sound track ==\n") : whisper ? "== Whisper speech recognition (\(NativeWords.name(language))). A word with ? after it was heard with low confidence. ==\n" : "== macOS speech recognition (\(NativeWords.name(language))) ==\n"
        if told { txt += "== Each line starts with the voice (A, B, ...) told apart by sound; see speakers.txt. Words in [ ] were said while another voice was speaking. ==\n" }
        var line: [SpokenWord] = []; var last: Double? = nil
        func flush() {
            guard let f = line.first else { return }
            var parts: [String] = []
            for (i, w) in line.enumerated() {
                let open = w.ov && (i == 0 || !line[i - 1].ov), close = w.ov && (i == line.count - 1 || !line[i + 1].ov)
                parts.append((open ? "[" : "") + String(format: "%@@%.2f%@", w.w, w.t0, w.p < 0.5 ? "?" : "") + (close ? "]" : ""))
            }
            txt += String(format: "%7.2f  ", f.t0) + (told ? (f.sp.map { SpeakerTurns.name($0) } ?? "?") + "  " : "") + parts.joined(separator: " ") + "\n"; line = []
        }
        for w in words {
            if let l = last, w.t0 - l > 0.45 { flush(); txt += String(format: "         (gap %.1f)\n", w.t0 - l) }
            else if told, let p = line.last, p.sp != w.sp { flush() }
            line.append(w); last = w.t1
        }
        flush()
        try txt.write(to: work.appendingPathComponent("asr.txt"), atomically: true, encoding: .utf8)
        print("words: \(words.count)")
        let spk = work.appendingPathComponent("speakers.txt")
        if told {
            try SpeakerTurns.text(SpeakerTurns.last).write(to: spk, atomically: true, encoding: .utf8)
            print("voices: \(Set(SpeakerTurns.last.map { $0.speaker }).count), overlaps: \(SpeakerTurns.overlaps(SpeakerTurns.last).count)")
        } else { try? FileManager.default.removeItem(at: spk) }

        let sil = await silences(video: video)
        try sil.map { String(format: "%8.2f %8.2f %6.2f\n", $0.0, $0.1, $0.1 - $0.0) }.joined().write(to: work.appendingPathComponent("silences.txt"), atomically: true, encoding: .utf8)
        print("silences: \(sil.count)")

        print("Cutting the frames")
        let g = generator(video, maxWidth: 480)
        let times = stride(from: 0.0, to: dur, by: 0.5).map { $0 }
        var k = 0
        var change: [(Double, Double)] = [], before: [UInt8]? = nil
        while k * 12 < times.count {
            let fs = await frames(g, times: Array(times[(k * 12)..<min(times.count, k * 12 + 12)]))
            if !fs.isEmpty { try write(try tile(fs), to: work.appendingPathComponent(String(format: "sheets/s%03d.jpg", k + 1))) }
            for (cg, t) in fs {
                let now = small(cg)
                if let b = before, b.count == now.count { change.append((t, zip(b, now).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(now.count) / 2.55)) }
                before = now
            }
            k += 1
        }
        print("contact sheets: \(k) (each covers 6.0 s at 2 frames a second)")
        try motion(change).write(to: work.appendingPathComponent("motion.txt"), atomically: true, encoding: .utf8)
    }

    /// A frame as 64 by 36 grey levels, for measuring how much the picture changes.
    static func small(_ cg: CGImage) -> [UInt8] {
        let w = 64, h = 36
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return px
    }

    /// How much the picture changes from one half second to the next, and where it changes most: where to look closely.
    static func motion(_ c: [(Double, Double)]) -> String {
        var out = ["== How much the picture changes from the frame half a second before (0 none, 100 all of it). Bodies moving show as change; so do camera moves and cuts. ==", ""]
        let top = max(0.5, c.map { $0.1 }.max() ?? 0)
        let peaks = c.indices.filter { i in c[i].1 >= top * 0.35 && (i == 0 || c[i].1 >= c[i - 1].1) && (i == c.count - 1 || c[i].1 > c[i + 1].1) }
            .sorted { c[$0].1 > c[$1].1 }.prefix(15).sorted()
        out.append("Most change at: " + (peaks.isEmpty ? "nowhere in particular (a still picture)" : peaks.map { String(format: "%.1f s", c[$0].0) }.joined(separator: ", ")))
        out.append("")
        for (t, v) in c { out.append(String(format: "%7.1f  %5.1f  %@", t, v, String(repeating: "#", count: Int((v / top * 30).rounded())))) }
        return out.joined(separator: "\n") + "\n"
    }
}

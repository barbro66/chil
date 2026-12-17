import Foundation
import AVFoundation

enum LoopMode: String, CaseIterable, Identifiable {
    case off = "no loop", line = "loop line", s1 = "loop 1 s", s2 = "loop 2 s", s5 = "loop 5 s", part = "loop part"
    var id: String { rawValue }
}

// The same as the Mac app's Trim.swift: the part of a transcript in a section, and the transcript as a text file.
extension Transcript {
    func trimmed(from a: Double, to b: Double) -> Transcript {
        var t = Transcript()
        t.header = header; t.sourceSize = sourceSize; t.tracks = tracks
        for l in lines where l.t0 < b && l.t1 > a {
            var n = TLine(id: t.lines.count, t0: max(0, l.t0 - a), t1: min(b, l.t1) - a, num: l.num, spk: l.spk, talk: l.talk)
            n.rows = l.rows; n.figs = l.figs; n.translation = l.translation
            t.lines.append(n)
        }
        for e in extracts where e.t0 < b && e.t1 > a { t.extracts.append(Extract(id: e.id, title: e.title, t0: max(0, e.t0 - a), t1: min(b, e.t1) - a)) }
        for (k, s) in stills where s.t >= a && s.t <= b { t.stills[k] = Still(id: s.id, t: s.t - a, box: s.box, caption: s.caption) }
        for e in events where e.t0 < b && e.t1 > a { t.events.append(TEvent(track: e.track, t0: max(0, e.t0 - a), t1: min(b, e.t1) - a, text: e.text)) }
        t.tracks = tracks.filter { tr in t.events.contains { $0.track == tr.id } }
        return t
    }

    func sidecarText(videoName: String, note: String? = nil) -> String {
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        var out: [String] = []
        var last: Int? = nil
        for l in lines {
            let e = extracts.last(where: { $0.t0 <= l.t0 + 0.0005 })
            if let e, e.id != last {
                if last != nil { out += ["", ""] }
                out += ["Extract \(e.id)  \(e.title)  (\(clock(e.t0))-\(clock(e.t1)))", ""]
                last = e.id
            }
            let time = clock(l.t0, decimals: 2) + "  "
            out.append(time + pad(l.num, 4) + pad(l.spk, 6) + l.talk)
            if !l.translation.isEmpty { out.append(String(repeating: " ", count: time.count + 4) + pad("tr", 6) + l.translation) }
            for r in l.rows { out.append(String(repeating: " ", count: time.count + 4) + pad(r.who, 6) + r.text) }
        }
        if note != nil || !header.isEmpty { out += ["", ""] }
        if let note { out.append(note) }
        if !header.isEmpty { out.append(header) }
        if note != nil || !header.isEmpty { out.append("") }
        if let s = sourceSize { out.append("#video \(videoName) \(Int(s.width))x\(Int(s.height))") }
        for k in stills.keys.sorted() {
            guard let s = stills[k] else { continue }
            let box = s.box.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.maxX)),\(Int($0.maxY))" } ?? "full"
            out.append("#fig.\(s.id)  \(clock(s.t, decimals: 2))  \(box)  \(s.caption)")
        }
        for tr in tracks { out.append("#track  \(tr.id)  \(tr.kind)") }
        for e in events { out.append("#ev  \(clock(e.t0, decimals: 2))  \(clock(e.t1, decimals: 2))  \(e.track)  \(e.text.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression))") }
        return out.joined(separator: "\n") + "\n"
    }
}

extension PadState {
    /// Saves the marked section beside the clip as its own video and transcript, then opens it.
    func trimSelection() {
        guard let video = videoURL, let sel = selection, !trimBusy else { return }
        let base = video.deletingPathExtension().lastPathComponent
        func stamp(_ t: Double) -> String { String(format: "%d.%02d", Int(t) / 60, Int(t) % 60) }
        var name = "\(base) \(stamp(sel.lowerBound))-\(stamp(sel.upperBound))"
        if let e = transcript.extracts.first(where: { sel.lowerBound >= $0.t0 - 0.5 && sel.upperBound <= $0.t1 + 0.5 }) {
            let title = e.title.replacingOccurrences(of: "[/:\\\\]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { name = "\(base) - \(title)" }
        }
        let ext = ["mp4", "m4v"].contains(video.pathExtension.lowercased()) ? "mp4" : "mov"
        var out = video.deletingLastPathComponent().appendingPathComponent(name + "." + ext)
        var k = 2
        while FileManager.default.fileExists(atPath: out.path) { out = video.deletingLastPathComponent().appendingPathComponent("\(name) \(k).\(ext)"); k += 1 }
        let whole = transcript
        trimBusy = true; message = "Saving \(out.lastPathComponent)…"
        Task {
            let asset = AVURLAsset(url: video)
            guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { trimBusy = false; message = "This video cannot be trimmed."; return }
            ex.outputURL = out; ex.outputFileType = ext == "mp4" ? .mp4 : .mov
            ex.timeRange = CMTimeRange(start: CMTime(seconds: sel.lowerBound, preferredTimescale: 600), end: CMTime(seconds: sel.upperBound, preferredTimescale: 600))
            await ex.export()
            trimBusy = false
            guard ex.status == .completed else { message = "The section was not saved: \(ex.error?.localizedDescription ?? "unknown fault")"; return }
            if !whole.lines.isEmpty {
                let note = "Trimmed from \(video.lastPathComponent), \(ChilPad.clock(sel.lowerBound, decimals: 2)) to \(ChilPad.clock(sel.upperBound, decimals: 2)). Times count from the start of the trimmed clip. Line numbers are those of the whole transcript."
                try? whole.trimmed(from: sel.lowerBound, to: sel.upperBound).sidecarText(videoName: out.lastPathComponent, note: note)
                    .write(to: out.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
            }
            message = "Saved \(out.lastPathComponent) beside the clip."
            listVideos()
            open(out)
        }
    }
}

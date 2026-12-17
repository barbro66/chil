import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// Marking a section (in and out points) and saving it as its own video with its own transcript.

extension Transcript {
    /// The part of the transcript between a and b seconds, with its times counted from a. Line numbers stay those of the whole transcript.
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

    /// The transcript as the text file the app reads.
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
        // the notes come after the transcript, then the lines of data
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

extension AppState {
    /// The marked section, when both ends are set and it has some length.
    var selection: ClosedRange<Double>? {
        guard let a = inPoint, let b = outPoint, b - a >= 0.2 else { return nil }
        return a...b
    }
    /// Marking In or Out a second time at the same place, or putting both at one place, clears the marks.
    func markIn() {
        if let i = inPoint, abs(i - time) < 0.08 { clearMarks(); return }
        if let o = outPoint, abs(o - time) < 0.08 { clearMarks(); return }
        inPoint = time; leftSelection = false
        if let o = outPoint, o <= time { outPoint = nil }
    }
    func markOut() {
        if let o = outPoint, abs(o - time) < 0.08 { clearMarks(); return }
        if let i = inPoint, abs(i - time) < 0.08 { clearMarks(); return }
        outPoint = time; leftSelection = false
        if let i = inPoint, i >= time { inPoint = nil }
    }
    func clearMarks() { inPoint = nil; outPoint = nil; leftSelection = false }

    /// A name for the trimmed file: the extract's title when the section lies in one extract, otherwise its times.
    var trimNameGuess: String {
        guard let v = videoURL, let sel = selection else { return "clip" }
        let base = v.deletingPathExtension().lastPathComponent
        func stamp(_ t: Double) -> String { String(format: "%d.%02d", Int(t) / 60, Int(t) % 60) }
        if let e = transcript.extracts.first(where: { sel.lowerBound >= $0.t0 - 0.5 && sel.upperBound <= $0.t1 + 0.5 }) {
            let title = e.title.replacingOccurrences(of: "[/:\\\\]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty { return "\(base) - \(title)" }
        }
        return "\(base) \(stamp(sel.lowerBound))-\(stamp(sel.upperBound))"
    }

    /// Asks for a name, saves the marked section as a video with its transcript, and opens it in a new viewer.
    func trimSelection() {
        guard let video = videoURL, let sel = selection, !trimBusy else { return }
        let ext = video.pathExtension.lowercased()
        let asMP4 = ["mp4", "m4v"].contains(ext)
        let panel = NSSavePanel()
        panel.title = "Save the marked section"
        panel.message = "The section \(clock(sel.lowerBound)) to \(clock(sel.upperBound)) is saved as a video, with its part of the transcript beside it."
        panel.directoryURL = video.deletingLastPathComponent()
        panel.nameFieldStringValue = trimNameGuess + (asMP4 ? ".mp4" : ".mov")
        panel.allowedContentTypes = [asMP4 ? .mpeg4Movie : .quickTimeMovie]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let out = panel.url, out != video else { return }
        Task { @MainActor in _ = await self.exportSection(sel, of: video, to: out, open: true) }
    }

    /// Saves the section as a video (the pictures and sound are copied, not encoded again) and writes its part of the transcript beside it.
    @MainActor func exportSection(_ sel: ClosedRange<Double>, of video: URL, to out: URL, open: Bool) async -> Bool {
        let whole = transcript, sourceName = video.lastPathComponent
        let asMP4 = ["mp4", "m4v"].contains(out.pathExtension.lowercased())
        trimBusy = true; trimMessage = "Saving \(out.lastPathComponent)"
        defer { trimBusy = false }
        let asset = AVURLAsset(url: video)
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { trimMessage = "This video cannot be trimmed."; return false }
        try? FileManager.default.removeItem(at: out)
        ex.outputURL = out
        ex.outputFileType = asMP4 ? .mp4 : .mov
        ex.timeRange = CMTimeRange(start: CMTime(seconds: sel.lowerBound, preferredTimescale: 600), end: CMTime(seconds: sel.upperBound, preferredTimescale: 600))
        await ex.export()
        guard ex.status == .completed else { trimMessage = "The section was not saved: \(ex.error?.localizedDescription ?? "unknown fault")"; return false }
        if !whole.lines.isEmpty {
            let note = "Trimmed from \(sourceName), \(clock(sel.lowerBound, decimals: 2)) to \(clock(sel.upperBound, decimals: 2)). Times count from the start of the trimmed clip. Line numbers are those of the whole transcript."
            let text = whole.trimmed(from: sel.lowerBound, to: sel.upperBound).sidecarText(videoName: out.lastPathComponent, note: note)
            try? text.write(to: out.deletingPathExtension().appendingPathExtension("txt"), atomically: true, encoding: .utf8)
        }
        trimMessage = "Saved \(out.lastPathComponent)"
        if open { openInNewViewer(out) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.trimBusy == false { self?.trimMessage = nil } }
        return true
    }

    /// Another copy of the app, showing that video.
    func openInNewViewer(_ url: URL) {
        let p = Process()
        if Bundle.main.bundlePath.hasSuffix(".app") {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-n", Bundle.main.bundlePath, "--args", url.path]
        } else if let me = Bundle.main.executablePath {
            p.executableURL = URL(fileURLWithPath: me); p.arguments = [url.path]
        } else { return }
        try? p.run()
    }
}

/// The buttons for marking a section and saving it.
struct MarkButtons: View {
    @EnvironmentObject var s: AppState
    // short fixed labels, so that the controls stay on one line and do not move; the marks and their times show on the timelines
    var body: some View {
        Button("In") { s.markIn() }.buttonStyle(Pill(on: s.inPoint != nil, width: 28))
            .help(s.inPoint.map { "Section starts at \(clock($0, decimals: 2)). Click to set it here (I). X clears the marks." } ?? "Mark the start of a section here (I)")
        Button("Out") { s.markOut() }.buttonStyle(Pill(on: s.outPoint != nil, width: 34))
            .help(s.outPoint.map { "Section ends at \(clock($0, decimals: 2)). Click to set it here (O). X clears the marks." } ?? "Mark the end of a section here (O)")
        Button(s.trimBusy ? "…" : "Trim") { s.trimSelection() }.buttonStyle(Pill(width: 38)).disabled(s.selection == nil || s.trimBusy).opacity(s.selection == nil ? 0.45 : 1)
            .help("Save the marked section as its own video and transcript, and open it in a new viewer")
    }
}

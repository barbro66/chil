import SwiftUI
import AppKit
import AVFoundation

/// File > Export Web Viewer: a folder with one web page, the video and the stills. It opens in any browser and can be put on any web host.
extension AppState {
    func exportWeb() {
        guard let video = videoURL, !transcript.lines.isEmpty, !trimBusy else { return }
        let a = NSAlert()
        a.messageText = "Export a web viewer with the whole video?"
        a.informativeText = "The folder will hold the video with its sound, the transcript and the stills. Anyone who gets the folder, or its address when you put it on a web host, can watch and download the recording.\n\nCheck that the consent given for this recording allows that."
        a.addButton(withTitle: "Choose Folder…"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let p = NSSavePanel()
        p.title = "Export Web Viewer"; p.prompt = "Export"
        p.nameFieldStringValue = video.deletingPathExtension().lastPathComponent + " web viewer"
        p.directoryURL = video.deletingLastPathComponent(); p.canCreateDirectories = true
        guard p.runModal() == .OK, let dir = p.url else { return }
        trimBusy = true; trimMessage = "Making the web viewer. The video is being copied in a form browsers play."
        Task { @MainActor in
            do {
                try await writeWeb(to: dir)
                trimMessage = "The web viewer is in the folder \(dir.lastPathComponent). Open index.html, or put the folder on a web host."
                NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent("index.html")])
            } catch { trimMessage = "The web viewer was not made: \(error.localizedDescription)" }
            trimBusy = false
        }
    }

    @MainActor func writeWeb(to dir: URL) async throws {
        guard let video = videoURL else { throw WordsError("No video is open.") }
        guard let tools = toolsURL, var page = try? String(contentsOf: tools.appendingPathComponent("webviewer.html"), encoding: .utf8) else { throw WordsError("The web page template is missing from the app.") }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let t = transcript
        // the stills, cut as the viewer shows them
        var stills: [String: Any] = [:]
        for (n, s) in t.stills.sorted(by: { $0.key < $1.key }) {
            guard let img = await thumbs.image(for: s, sourceSize: t.sourceSize), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let scale = min(1, 900 / CGFloat(cg.width))
            let w = Int(CGFloat(cg.width) * scale), h = Int(CGFloat(cg.height) * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = ctx.makeImage(), let data = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { continue }
            let name = "fig\(n).jpg"
            try data.write(to: dir.appendingPathComponent(name))
            stills["\(n)"] = ["t": s.t, "cap": s.caption, "file": name]
        }
        let lines: [[String: Any]] = t.lines.map { l in
            ["t0": l.t0, "t1": l.t1, "num": l.num, "spk": l.spk, "talk": l.talk, "plain": l.plainTalk.isEmpty ? l.talk : l.plainTalk,
             "rows": l.rows.map { [$0.who, $0.text] }, "tr": l.translation, "figs": l.figs, "head": l.heading ?? "", "span": l.headingSpan]
        }
        let data: [String: Any] = ["title": video.deletingPathExtension().lastPathComponent, "video": "video.mp4", "duration": duration,
                                   "speakers": t.speakers, "notes": t.header, "lines": lines, "stills": stills]
        let json = String(data: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), encoding: .utf8)!.replacingOccurrences(of: "</", with: "<\\/")
        page = page.replacingOccurrences(of: "/*DATA*/", with: json)
        try page.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        // the video as H.264 in an MP4, which every current browser plays, with the index at the front so that it starts at once
        let out = dir.appendingPathComponent("video.mp4")
        try? fm.removeItem(at: out)
        let asset = AVURLAsset(url: video)
        let preset = max(videoSize.width, videoSize.height) > 1300 ? AVAssetExportPreset1920x1080 : AVAssetExportPreset1280x720
        guard let ex = AVAssetExportSession(asset: asset, presetName: preset) else { throw WordsError("The video could not be prepared for the web.") }
        ex.outputURL = out; ex.outputFileType = .mp4; ex.shouldOptimizeForNetworkUse = true
        // a size a web host and a phone can carry: about 3.5 megabits a second (5 for full HD)
        let rate = preset == AVAssetExportPreset1920x1080 ? 5_000_000.0 : 3_500_000.0
        if duration > 0 { ex.fileLengthLimit = Int64(max(2_000_000, duration * rate / 8)) }
        await ex.export()
        guard ex.status == .completed else { throw WordsError("The video could not be prepared for the web. \(ex.error?.localizedDescription ?? "")") }
    }
}

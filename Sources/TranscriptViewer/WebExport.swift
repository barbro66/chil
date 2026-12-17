import SwiftUI
import AppKit
import AVFoundation

/// File > Export Web Viewer and File > Share Session: a folder with one web page, the video and the stills. It opens in any browser and can be put on any web host.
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

    /// Where the shared session of a video is kept: ~/Documents/Chil Sessions/<video name>.
    static func sessionFolder(for video: URL) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        let name = video.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return docs.appendingPathComponent("Chil Sessions", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }

    /// File > Share Session: makes the session folder, then opens Claude with a request on the clipboard to make
    /// (or update) the shared Claude page from it. Claude cannot be driven from here; the person pastes and sends the request.
    func shareSession() {
        guard let video = videoURL, let side = sidecarURL, !transcript.lines.isEmpty, !trimBusy else { return }
        let dir = AppState.sessionFolder(for: video)
        let info = dir.appendingPathComponent("session.json")
        var meta = (try? JSONSerialization.jsonObject(with: Data(contentsOf: info))) as? [String: Any] ?? [:]
        let update = meta["slug"] is String
        let a = NSAlert()
        a.messageText = update ? "Update the shared page of this clip?" : "Share this clip as a Claude page?"
        a.informativeText = "Chil makes a folder for the session in Documents, Chil Sessions: the video with its sound (made smaller, under 30 MB), the transcript and the stills. It then opens Claude with a request on the clipboard: paste it and send it, and Claude makes the page\(update ? " again" : ""). This needs the Claude desktop app with this Mac connected.\n\nPeople you share the page with, signed in to Claude, can watch, comment, edit lines and rename speakers. Ask Claude afterwards to write the changes back into the transcript file.\n\nThe recording is then stored by Anthropic. Check that the consent given for this recording, and your data agreement, allow that."
        a.addButton(withTitle: update ? "Update" : "Share"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        trimBusy = true; trimMessage = "Making the shared session. The video is being made small enough to share."
        Task { @MainActor in
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                // the last export goes; session.json (which page it is) stays
                for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent != "session.json" { try? fm.removeItem(at: f) }
                try await writeWeb(to: dir, shared: true)
                if let tools = toolsURL { try? fm.copyItem(at: tools.appendingPathComponent("apply_session.py"), to: dir.appendingPathComponent("apply_session.py")) }
                meta["name"] = video.deletingPathExtension().lastPathComponent
                meta["video"] = video.path; meta["transcript"] = side.path
                meta["exported"] = ISO8601DateFormatter().string(from: Date())
                meta["chil"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]).write(to: info)
                let where_ = "~/Documents/Chil Sessions/" + dir.lastPathComponent
                let request = update
                    ? "Update my shared Chil session page from the folder \(where_) (use the chil-shared-session skill)."
                    : "Make a shared Chil session page from the folder \(where_) (use the chil-shared-session skill)."
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(request, forType: .string)
                let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
                if let claude { NSWorkspace.shared.openApplication(at: claude, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil) }
                else if let web = URL(string: "https://claude.ai/new") { NSWorkspace.shared.open(web) }
                trimMessage = "The session is ready. \(claude != nil ? "Claude is open" : "Claude is open in the browser"): paste the request that is on the clipboard (Command-V) and send it."
            } catch { trimMessage = "The shared session was not made: \(error.localizedDescription)" }
            trimBusy = false
        }
    }

    @MainActor func writeWeb(to dir: URL, shared: Bool = false) async throws {
        guard let video = videoURL else { throw WordsError("No video is open.") }
        guard let tools = toolsURL, var page = try? String(contentsOf: tools.appendingPathComponent(shared ? "sharedviewer.html" : "webviewer.html"), encoding: .utf8) else { throw WordsError("The web page template is missing from the app.") }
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
        // for a shared session: the file itself, and where each line's block sits in it, so that edits can go back into the file
        let file = shared ? (sidecarURL.flatMap { fileLines($0) } ?? []) : []
        let lines: [[String: Any]] = t.lines.map { l in
            var d: [String: Any] = ["t0": l.t0, "t1": l.t1, "num": l.num, "spk": l.spk, "talk": l.talk, "plain": l.plainTalk.isEmpty ? l.talk : l.plainTalk,
             "rows": l.rows.map { [$0.who, $0.text] }, "tr": l.translation, "figs": l.figs, "head": l.heading ?? "", "span": l.headingSpan]
            if shared, let r = span(of: l, in: file) { d["src"] = r.lowerBound; d["raw"] = file[r].joined(separator: "\n") }
            return d
        }
        var data: [String: Any] = ["title": video.deletingPathExtension().lastPathComponent, "video": "video.mp4", "duration": duration,
                                   "speakers": t.speakers, "notes": t.header, "lines": lines, "stills": stills]
        if shared { data["file"] = file.joined(separator: "\n"); data["fileName"] = sidecarURL?.lastPathComponent ?? "transcript.txt" }
        let json = String(data: try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), encoding: .utf8)!.replacingOccurrences(of: "</", with: "<\\/")
        page = page.replacingOccurrences(of: "/*DATA*/", with: json)
        try page.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        // the video as H.264 in an MP4, which every current browser plays, with the index at the front so that it starts at once
        let out = dir.appendingPathComponent("video.mp4")
        try? fm.removeItem(at: out)
        let asset = AVURLAsset(url: video)
        let preset = shared ? AVAssetExportPreset960x540 : max(videoSize.width, videoSize.height) > 1300 ? AVAssetExportPreset1920x1080 : AVAssetExportPreset1280x720
        guard let ex = AVAssetExportSession(asset: asset, presetName: preset) else { throw WordsError("The video could not be prepared for the web.") }
        ex.outputURL = out; ex.outputFileType = .mp4; ex.shouldOptimizeForNetworkUse = true
        // a size a web host and a phone can carry: about 3.5 megabits a second (5 for full HD)
        let rate = preset == AVAssetExportPreset1920x1080 ? 5_000_000.0 : 3_500_000.0
        if duration > 0 { ex.fileLengthLimit = Int64(max(2_000_000, duration * rate / 8)) }
        if shared { ex.fileLengthLimit = min(ex.fileLengthLimit > 0 ? ex.fileLengthLimit : 26_000_000, 26_000_000) }     // a Claude page takes files of up to 32 MB
        await ex.export()
        guard ex.status == .completed else { throw WordsError("The video could not be prepared for the web. \(ex.error?.localizedDescription ?? "")") }
    }
}

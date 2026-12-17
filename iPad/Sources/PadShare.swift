import SwiftUI
import UIKit

extension PadState {
    static let commentsHeading = "Comments from the shared session"

    /// Starts the server for the open clip. The consent question is asked in the sharing sheet before this.
    func startSharing() {
        guard server == nil, let video = videoURL, sidecar != nil, !transcript.lines.isEmpty else { return }
        guard let pageURL = Bundle.main.url(forResource: "localviewer", withExtension: "html"), let page = try? Data(contentsOf: pageURL) else { shareError = "The sharing page is missing from the app."; return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        shareStills = [:]
        for (n, img) in stills {
            let scale = min(1, 900 / img.size.width)
            let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
            let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            if let d = small.jpegData(compressionQuality: 0.82), (try? d.write(to: dir.appendingPathComponent("fig\(n).jpg"))) != nil { shareStills[n] = "fig\(n).jpg" }
        }
        sharePreparing = true; shareError = nil
        let srv = PadServer(folder: dir, video: video, page: page)
        srv.data = { [weak self] in MainActor.assumeIsolated { self?.liveData() ?? Data("{}".utf8) } }
        srv.transcript = { [weak self] in MainActor.assumeIsolated { self?.sidecar.flatMap { try? Data(contentsOf: $0) } } }
        srv.api = { [weak self] what, body in MainActor.assumeIsolated { self?.shareAPI(what, body) ?? (500, ["error": "Chil is not ready."]) } }
        srv.onViewers = { [weak self] n in MainActor.assumeIsolated { self?.shareViewers = n } }
        srv.start { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.sharePreparing = false
                switch result {
                case .success(let port):
                    self.server = srv
                    self.shareLinks = PadServer.addresses().map { "http://\($0):\(port)/?k=\(srv.token)" }
                    if self.shareLinks.isEmpty { self.shareError = "This iPad has no network address. Join a Wi-Fi network and try again." }
                    UIApplication.shared.isIdleTimerDisabled = true
                case .failure(let e): self.shareError = "Sharing could not start: \(e.localizedDescription)"
                }
            }
        }
    }

    func stopSharing() {
        server?.stop(); server = nil
        shareLinks = []; shareViewers = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func liveData() -> Data {
        let file = fileLines() ?? []
        let t = transcript
        let lines: [[String: Any]] = t.lines.map { l in
            var d: [String: Any] = ["t0": l.t0, "t1": l.t1, "num": l.num, "spk": l.spk, "talk": l.talk, "plain": l.plainTalk.isEmpty ? l.talk : l.plainTalk, "figs": l.figs, "head": l.heading ?? "", "span": l.headingSpan]
            if let r = span(of: l, in: file) { d["src"] = r.lowerBound; d["raw"] = file[r].joined(separator: "\n") }
            return d
        }
        var stillsOut: [String: Any] = [:]
        for (n, s) in t.stills { if let f = shareStills[n] { stillsOut["\(n)"] = ["t": s.t, "cap": s.caption, "file": f] } }
        var notes = t.header
        if let r = notes.range(of: PadState.commentsHeading) { notes = String(notes[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) }
        let data: [String: Any] = ["title": videoURL?.deletingPathExtension().lastPathComponent ?? "Chil", "video": "video.mp4", "speakers": t.speakers,
                                   "notes": notes, "lines": lines, "stills": stillsOut, "comments": comments(in: file), "host": UIDevice.current.name]
        return (try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    func comments(in file: [String]) -> [[String: Any]] {
        guard let start = file.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == PadState.commentsHeading }),
              let re = try? NSRegularExpression(pattern: "^Line (\\S+) \\((\\d+):(\\d+(?:\\.\\d+)?)\\), (.+?): (.*)$") else { return [] }
        var out: [[String: Any]] = []
        for l in file[(start + 1)...] {
            let ns = l as NSString
            guard let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else { continue }
            let num = ns.substring(with: m.range(at: 1)), tt = (Double(ns.substring(with: m.range(at: 2))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 3))) ?? 0)
            let idx = transcript.lines.firstIndex { $0.num == num && abs($0.t0 - tt) < 1.5 } ?? transcript.lines.firstIndex { $0.num == num }
            guard let i = idx else { continue }
            out.append(["line": i, "who": ns.substring(with: m.range(at: 4)), "text": ns.substring(with: m.range(at: 5))])
        }
        return out
    }

    /// Changes from the browsers. Each writes the transcript file and reads it again, which tells every page.
    func shareAPI(_ what: String, _ b: [String: Any]) -> (Int, [String: Any]) {
        guard var file = fileLines() else { return (500, ["error": "The transcript file could not be read."]) }
        func save() -> (Int, [String: Any]) {
            if let e = write(file) { return (500, ["error": e]) }
            return (200, ["ok": true])
        }
        switch what {
        case "edit":
            guard let old = b["old"] as? String, var raw = b["raw"] as? String, raw.count < 20000 else { return (400, ["error": "Bad request."]) }
            raw = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
            var new = raw.components(separatedBy: "\n")
            while let l = new.last, l.trimmingCharacters(in: .whitespaces).isEmpty { new.removeLast() }
            if new.isEmpty { return (400, ["error": "A line cannot be left empty."]) }
            let was = old.components(separatedBy: "\n")
            var at: Int? = nil
            if let src = b["src"] as? Int, src >= 0, src + was.count <= file.count, Array(file[src..<(src + was.count)]) == was { at = src }
            else if file.count >= was.count {
                let hits = (0...(file.count - was.count)).filter { Array(file[$0..<($0 + was.count)]) == was }
                if hits.count == 1 { at = hits[0] }
            }
            guard let i = at else { return (409, ["error": "Someone changed this line in the meantime. It now shows their version; make your change again."]) }
            file.replaceSubrange(i..<(i + was.count), with: new)
            return save()
        case "comment":
            guard let li = b["line"] as? Int, transcript.lines.indices.contains(li), let text = b["text"] as? String else { return (400, ["error": "Bad request."]) }
            let clean = { (s: String, n: Int) in String(s.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(n)) }
            let body = clean(text, 1000), who0 = clean((b["who"] as? String) ?? "", 40).replacingOccurrences(of: ":", with: "")
            if body.isEmpty { return (400, ["error": "The comment is empty."]) }
            let who = who0.isEmpty ? "Someone" : who0
            let l = transcript.lines[li]
            let entry = String(format: "Line %@ (%d:%04.1f), %@: %@", l.num, Int(l.t0 / 60), l.t0.truncatingRemainder(dividingBy: 60), who, body)
            if let h = file.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == PadState.commentsHeading }) {
                var end = h + 1
                while end < file.count, !file[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
                file.insert(entry, at: end)
            } else {
                while let last = file.last, last.trimmingCharacters(in: .whitespaces).isEmpty { file.removeLast() }
                file += ["", PadState.commentsHeading, entry]
            }
            return save()
        case "rename":
            guard let old = b["old"] as? String, let new = b["new"] as? String else { return (400, ["error": "Bad request."]) }
            if let problem = renameSpeaker(old, to: new) { return (400, ["error": problem]) }
            return (200, ["ok": true])
        default:
            return (404, ["error": "Unknown request."])
        }
    }
}

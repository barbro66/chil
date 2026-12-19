import SwiftUI
import AppKit
import AVFoundation
import Network
import SystemConfiguration

/// A small web server inside Chil for a shared data session. People on the same network open a link in a browser:
/// they watch the clip beside the transcript, edit lines and comment. Every change goes straight into
/// the transcript file, and every change to the file (from a browser or from Chil) reaches all browsers at once.
/// The recording stays on this Mac. The link carries a random key; without it the server answers nothing.
final class SessionServer {
    let token: String
    let folder: URL                    // video.mp4 and the stills
    private let page: Data
    private let q = DispatchQueue(label: "dk.ku.di.chil.share")
    private var listener: NWListener?
    private var streams: [ObjectIdentifier: NWConnection] = [:]
    private var ping: DispatchSourceTimer?
    /// Called on the main thread.
    var onViewers: ((Int) -> Void)?
    var data: (() -> Data)?
    var api: ((String, [String: Any]) -> (Int, [String: Any]))?
    var transcript: (() -> Data?)?

    init(folder: URL, page: Data) {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        token = String((0..<10).map { _ in chars.randomElement()! })
        self.folder = folder; self.page = page
    }

    func start(port: UInt16 = 8740, _ ready: @escaping (Result<UInt16, Error>) -> Void) {
        func open(_ p: NWEndpoint.Port, fallback: Bool) {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let l = try? NWListener(using: params, on: p) else {
                if fallback { open(.any, fallback: false) } else { ready(.failure(WordsError("The sharing server could not start."))) }
                return
            }
            l.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready: DispatchQueue.main.async { ready(.success(l.port?.rawValue ?? 0)) }
                case .failed(let e):
                    l.cancel()
                    if fallback { self?.q.async { open(.any, fallback: false) } } else { DispatchQueue.main.async { ready(.failure(e)) } }
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            listener = l
            l.start(queue: q)
        }
        q.async { open(NWEndpoint.Port(rawValue: port) ?? .any, fallback: true) }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 15, repeating: 15)
        t.setEventHandler { [weak self] in self?.broadcast(": ping\n\n") }
        t.resume(); ping = t
    }

    func stop() {
        q.async {
            self.ping?.cancel(); self.ping = nil
            self.listener?.cancel(); self.listener = nil
            for c in self.streams.values { c.cancel() }
            self.streams = [:]
        }
    }

    /// The transcript changed: every open page reloads its data.
    func changed() { q.async { self.broadcast("data: reload\n\n") } }

    private func broadcast(_ s: String) {
        let d = Data(s.utf8)
        for c in streams.values { c.send(content: d, completion: .contentProcessed { _ in }) }
    }

    private func viewersChanged() {
        let n = streams.count
        DispatchQueue.main.async { self.onViewers?(n) }
    }

    // MARK: HTTP

    private struct Request { var method = "", path = "", query: [String: String] = [:], headers: [String: String] = [:], body = Data() }

    private func accept(_ c: NWConnection) {
        c.start(queue: q)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, done, err in
            guard let self else { c.cancel(); return }
            var buf = buf
            if let d { buf.append(d) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                guard var r = self.head(buf[..<end.lowerBound]) else { self.send(c, 400, "text/plain", Data("Bad request".utf8)); return }
                let need = Int(r.headers["content-length"] ?? "0") ?? 0
                if need > 1_000_000 { self.send(c, 413, "text/plain", Data("Too large".utf8)); return }
                let have = buf.count - end.upperBound
                if have >= need {
                    r.body = buf.subdata(in: end.upperBound..<(end.upperBound + need))
                    self.route(c, r)
                    return
                }
            } else if buf.count > 65536 { c.cancel(); return }
            if done || err != nil { c.cancel(); return }
            self.read(c, buf)
        }
    }

    private func head(_ d: Data) -> Request? {
        guard let s = String(data: d, encoding: .utf8) else { return nil }
        var lines = s.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var r = Request(); r.method = String(first[0])
        let target = String(first[1])
        let parts = target.split(separator: "?", maxSplits: 1)
        r.path = String(parts.first ?? "/").removingPercentEncoding ?? "/"
        if parts.count > 1 {
            for kv in parts[1].split(separator: "&") {
                let p = kv.split(separator: "=", maxSplits: 1)
                r.query[String(p[0])] = p.count > 1 ? (String(p[1]).removingPercentEncoding ?? "") : ""
            }
        }
        for l in lines {
            guard let k = l.firstIndex(of: ":") else { continue }
            r.headers[l[..<k].lowercased()] = l[l.index(after: k)...].trimmingCharacters(in: .whitespaces)
        }
        return r
    }

    private func allowed(_ r: Request) -> Bool {
        if r.query["k"] == token { return true }
        for part in (r.headers["cookie"] ?? "").split(separator: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces)
            if kv == "chil=" + token { return true }
        }
        return false
    }

    private func route(_ c: NWConnection, _ r: Request) {
        guard allowed(r) else {
            send(c, 403, "text/plain; charset=utf-8", Data("This sharing link is not valid any more. Ask for a new one.".utf8)); return
        }
        switch (r.method, r.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            send(c, 200, "text/html; charset=utf-8", page, extra: ["Set-Cookie": "chil=\(token); Path=/; SameSite=Strict; HttpOnly"])
        case ("GET", "/data.json"):
            DispatchQueue.main.async { let d = self.data?() ?? Data("{}".utf8); self.q.async { self.send(c, 200, "application/json", d) } }
        case ("GET", "/transcript.txt"):
            DispatchQueue.main.async { let d = self.transcript?() ?? Data(); self.q.async { self.send(c, 200, "text/plain; charset=utf-8", d, extra: ["Content-Disposition": "attachment"]) } }
        case ("GET", "/events"):
            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: keep-alive\r\n\r\nretry: 2000\n\n"
            c.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
            let id = ObjectIdentifier(c)
            streams[id] = c
            c.stateUpdateHandler = { [weak self] st in
                switch st {
                case .failed, .cancelled: self?.q.async { if self?.streams.removeValue(forKey: id) != nil { self?.viewersChanged() } }
                default: break
                }
            }
            // a closed page is noticed when a read ends
            c.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in c.cancel() }
            viewersChanged()
        case ("GET", "/video.mp4"):
            file(c, folder.appendingPathComponent("video.mp4"), "video/mp4", range: r.headers["range"])
        case ("GET", let p) where p.range(of: "^/fig[0-9]+\\.jpg$", options: .regularExpression) != nil:
            file(c, folder.appendingPathComponent(String(p.dropFirst())), "image/jpeg", range: nil)
        case ("POST", let p) where p.hasPrefix("/api/"):
            let body = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:]
            let what = String(p.dropFirst(5))
            DispatchQueue.main.async {
                let (code, out) = self.api?(what, body) ?? (404, ["error": "Unknown"])
                let d = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
                self.q.async { self.send(c, code, "application/json", d) }
            }
        default:
            send(c, 404, "text/plain", Data("Not found".utf8))
        }
    }

    private func file(_ c: NWConnection, _ url: URL, _ type: String, range: String?) {
        guard let h = try? FileHandle(forReadingFrom: url), let size = try? h.seekToEnd() else { send(c, 404, "text/plain", Data("Not found".utf8)); return }
        defer { try? h.close() }
        let total = Int(size)
        var a = 0, b = total - 1, partial = false
        if let r = range, r.hasPrefix("bytes=") {
            let spec = r.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
            let ab = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            if ab.count == 2 {
                if ab[0].isEmpty, let n = Int(ab[1]) { a = max(0, total - n) }
                else { a = Int(ab[0]) ?? 0; if let e = Int(ab[1]) { b = min(e, total - 1) } }
                partial = true
            }
        }
        if a >= total || a > b { send(c, 416, "text/plain", Data(), extra: ["Content-Range": "bytes */\(total)"]); return }
        if partial { b = min(b, a + 4_000_000 - 1) }          // a part at a time; the browser asks for the next
        try? h.seek(toOffset: UInt64(a))
        let d = (try? h.read(upToCount: b - a + 1)) ?? Data()
        var extra = ["Accept-Ranges": "bytes"]
        if partial { extra["Content-Range"] = "bytes \(a)-\(a + d.count - 1)/\(total)" }
        send(c, partial ? 206 : 200, type, d, extra: extra)
    }

    private func send(_ c: NWConnection, _ code: Int, _ type: String, _ body: Data, extra: [String: String] = [:]) {
        let reason = [200: "OK", 206: "Partial Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 413: "Payload Too Large", 416: "Range Not Satisfiable"][code] ?? "OK"
        var h = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n"
        for (k, v) in extra { h += "\(k): \(v)\r\n" }
        h += "\r\n"
        var out = Data(h.utf8); out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: addresses

    /// The addresses other machines can use to reach this Mac: its Bonjour name first, then its IPv4 addresses.
    static func addresses() -> [String] {
        var out: [String] = []
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { out.append(name + ".local") }
        var ifs: UnsafeMutablePointer<ifaddrs>? = nil
        if getifaddrs(&ifs) == 0, let first = ifs {
            var p: UnsafeMutablePointer<ifaddrs>? = first
            while let i = p {
                let name = String(cString: i.pointee.ifa_name)
                if let sa = i.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), name.hasPrefix("en") || name.hasPrefix("utun") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") && !out.contains(ip) { out.append(ip) }
                    }
                }
                p = i.pointee.ifa_next
            }
            freeifaddrs(ifs)
        }
        return out
    }
}

extension AppState {
    static let commentsHeading = "Comments from the shared session"

    /// Share Session: asks first, then prepares the video and stills and starts the server.
    func startSharing() {
        if server != nil { askShare = true; return }
        guard let video = videoURL, sidecarURL != nil, !transcript.lines.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Share this clip with people on your network?"
        a.informativeText = "Chil gives you a link. Anyone on the same network who has the link can watch the video with its sound, read the transcript, edit lines and comment in a web browser. Every change goes straight into the transcript file. The recording stays on this Mac; sharing stops when you press Stop or quit Chil.\n\nFor people elsewhere, both sides need a VPN such as Tailscale.\n\nCheck that the consent given for this recording allows others to see it."
        a.addButton(withTitle: "Share"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        guard let tools = toolsURL, let page = try? Data(contentsOf: tools.appendingPathComponent("localviewer.html")) else { message = "The sharing page is missing from the app."; return }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Chil/share/" + video.deletingPathExtension().lastPathComponent, isDirectory: true)
        sharePreparing = true; shareError = nil; askShare = true
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                shareStills = await cutStills(to: dir)
                try await webVideo(to: dir.appendingPathComponent("video.mp4"), from: video)
                guard self.videoURL == video else { sharePreparing = false; return }
                let srv = SessionServer(folder: dir, page: page)
                srv.data = { [weak self] in self?.liveData() ?? Data("{}".utf8) }
                srv.transcript = { [weak self] in self?.sidecarURL.flatMap { try? Data(contentsOf: $0) } }
                srv.api = { [weak self] what, body in self?.shareAPI(what, body) ?? (500, ["error": "Chil is not ready."]) }
                srv.onViewers = { [weak self] n in self?.shareViewers = n }
                srv.start { [weak self] result in
                    guard let self else { return }
                    self.sharePreparing = false
                    switch result {
                    case .success(let port):
                        self.server = srv
                        // links by number first (they work where .local names do not), Tailscale (100.64/10) before this network
                        let all = SessionServer.addresses()
                        let isIP = { (a: String) in a.first?.isNumber == true }
                        let isTail = { (a: String) -> Bool in let p = a.split(separator: "."); return p.count == 4 && p[0] == "100" && (64...127).contains(Int(p[1]) ?? 0) }
                        let order = all.filter(isTail) + all.filter { isIP($0) && !isTail($0) } + all.filter { !isIP($0) }
                        self.shareLinks = order.map { "http://\($0):\(port)/?k=\(srv.token)" }
                        if let first = self.shareLinks.first { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(first, forType: .string) }
                    case .failure(let e): self.shareError = "Sharing could not start: \(e.localizedDescription)"
                    }
                }
            } catch {
                sharePreparing = false
                shareError = "Sharing could not start: \(error.localizedDescription)"
            }
        }
    }

    func stopSharing() {
        server?.stop(); server = nil
        shareLinks = []; shareViewers = 0; askShare = false
    }

    /// The stills as the viewer shows them, cut once into the sharing folder.
    @MainActor func cutStills(to dir: URL) async -> [Int: String] {
        var out: [Int: String] = [:]
        let t = transcript
        for (n, s) in t.stills.sorted(by: { $0.key < $1.key }) {
            let name = "fig\(n).jpg", url = dir.appendingPathComponent(name)
            guard let img = await thumbs.image(for: s, sourceSize: t.sourceSize), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let scale = min(1, 900 / CGFloat(cg.width))
            let w = Int(CGFloat(cg.width) * scale), h = Int(CGFloat(cg.height) * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            ctx.interpolationQuality = .high; ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let small = ctx.makeImage(), let data = NSBitmapImageRep(cgImage: small).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { continue }
            try? data.write(to: url); out[n] = name
        }
        return out
    }

    /// An H.264 copy that every browser plays, made once and kept while the video does not change.
    func webVideo(to out: URL, from video: URL) async throws {
        let fm = FileManager.default
        let vd = (try? fm.attributesOfItem(atPath: video.path)[.modificationDate] as? Date) ?? Date()
        if let od = try? fm.attributesOfItem(atPath: out.path)[.modificationDate] as? Date, od > vd { return }
        try? fm.removeItem(at: out)
        let preset = max(videoSize.width, videoSize.height) > 1300 ? AVAssetExportPreset1920x1080 : AVAssetExportPreset1280x720
        guard let ex = AVAssetExportSession(asset: AVURLAsset(url: video), presetName: preset) else { throw WordsError("The video could not be prepared.") }
        ex.outputURL = out; ex.outputFileType = .mp4; ex.shouldOptimizeForNetworkUse = true
        if duration > 0 { ex.fileLengthLimit = Int64(max(4_000_000, duration * 4_000_000 / 8)) }
        await ex.export()
        guard ex.status == .completed else { throw WordsError("The video could not be prepared. \(ex.error?.localizedDescription ?? "")") }
    }

    /// What the page shows, from the transcript as it is now.
    func liveData() -> Data {
        let file = sidecarURL.flatMap { fileLines($0) } ?? []
        let t = transcript
        let lines: [[String: Any]] = t.lines.map { l in
            var d: [String: Any] = ["t0": l.t0, "t1": l.t1, "num": l.num, "spk": l.spk, "talk": l.talk, "plain": l.plainTalk.isEmpty ? l.talk : l.plainTalk, "figs": l.figs, "head": l.heading ?? "", "span": l.headingSpan]
            if let r = span(of: l, in: file) { d["src"] = r.lowerBound; d["raw"] = file[r].joined(separator: "\n") }
            return d
        }
        var stills: [String: Any] = [:]
        for (n, s) in t.stills { if let f = shareStills[n] { stills["\(n)"] = ["t": s.t, "cap": s.caption, "file": f] } }
        var notes = t.header
        if let r = notes.range(of: AppState.commentsHeading) { notes = String(notes[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) }
        let data: [String: Any] = ["title": videoURL?.deletingPathExtension().lastPathComponent ?? "Chil", "video": "video.mp4", "speakers": t.speakers,
                                   "notes": notes, "lines": lines, "stills": stills, "comments": comments(in: file), "host": Host.current().localizedName ?? "this Mac"]
        return (try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// The comments kept at the bottom of the transcript file, each tied to the line it names.
    func comments(in file: [String]) -> [[String: Any]] {
        guard let start = file.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == AppState.commentsHeading }),
              let re = try? NSRegularExpression(pattern: "^Line (\\S+) \\((\\d+):(\\d+(?:\\.\\d+)?)\\), (.+?): (.*)$") else { return [] }
        var out: [[String: Any]] = []
        for l in file[(start + 1)...] {
            let ns = l as NSString
            guard let m = re.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else { continue }
            let num = ns.substring(with: m.range(at: 1)), t = (Double(ns.substring(with: m.range(at: 2))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 3))) ?? 0)
            let idx = transcript.lines.firstIndex { $0.num == num && abs($0.t0 - t) < 1.5 } ?? transcript.lines.firstIndex { $0.num == num }
            guard let i = idx else { continue }
            out.append(["line": i, "who": ns.substring(with: m.range(at: 4)), "text": ns.substring(with: m.range(at: 5))])
        }
        return out
    }

    /// Changes from the browsers. Each writes the transcript file and reads it again, which tells every page.
    func shareAPI(_ what: String, _ b: [String: Any]) -> (Int, [String: Any]) {
        if readOnly { return (409, ["error": "The transcript is open read-only in Chil, as someone else is editing it."]) }
        guard let side = sidecarURL, var file = fileLines(side) else { return (500, ["error": "The transcript file could not be read."]) }
        func save() -> (Int, [String: Any]) {
            do { try file.joined(separator: "\n").write(to: side, atomically: true, encoding: .utf8) } catch { return (500, ["error": "The file could not be written."]) }
            let t = time; loadSidecar(side); current = transcript.index(at: t)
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
            else {
                let hits = (0...max(0, file.count - was.count)).filter { $0 + was.count <= file.count && Array(file[$0..<($0 + was.count)]) == was }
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
            if let h = file.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == AppState.commentsHeading }) {
                var end = h + 1
                while end < file.count, !file[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
                file.insert(entry, at: end)
            } else {
                while let last = file.last, last.trimmingCharacters(in: .whitespaces).isEmpty { file.removeLast() }
                file += ["", AppState.commentsHeading, entry]
            }
            return save()
        default:
            return (404, ["error": "Unknown request."])
        }
    }
}

/// The sharing window: the link, how many are watching, and Stop.
struct ShareSheet: View {
    @Environment(AppState.self) var s
    @Environment(\.dismiss) var dismiss
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(s.server == nil ? "Share this clip" : "Sharing \(s.videoURL?.deletingPathExtension().lastPathComponent ?? "this clip")").font(Th.ui(15, .semibold))
            if s.sharePreparing {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Preparing the video and stills for browsers…").font(Th.ui(13)).foregroundStyle(Th.mut) }
            } else if let e = s.shareError {
                Text(e).font(Th.ui(13)).foregroundStyle(Th.acc).fixedSize(horizontal: false, vertical: true)
            } else if let first = s.shareLinks.first {
                Text("This link is on the clipboard. Send it to the people in your data session; they open it in a browser on the same network. Edits and comments go straight into the transcript file.")
                    .font(Th.ui(13)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
                Text(first).font(Th.mono(12.5)).textSelection(.enabled).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Th.panel)
                if s.shareLinks.count > 1 {
                    Text("If that does not open, try: " + s.shareLinks.dropFirst().joined(separator: "  ")).font(Th.mono(11)).foregroundStyle(Th.mut).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Text(s.shareViewers == 1 ? "1 browser is open on this session." : "\(s.shareViewers) browsers are open on this session.").font(Th.ui(13)).foregroundStyle(Th.fg)
                Text("For people elsewhere, both sides need a VPN such as Tailscale. Sharing stops when you press Stop or quit Chil.").font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if s.server != nil { Button("Stop Sharing") { s.stopSharing(); dismiss() }.help("Close the session: the link stops working") }
                Spacer()
                if let first = s.shareLinks.first {
                    Button(copied ? "Copied" : "Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(first, forType: .string); copied = true }.help("Copy the link to send to the people in the session")
                }
                Button(s.server == nil && !s.sharePreparing ? "Close" : "Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 520)
    }
}

import Foundation
import Network
import UIKit

struct WordsError: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

/// A small web server inside Chil for a shared data session, as on the Mac: people on the same network open a link,
/// watch the clip beside the transcript, edit lines, comment and rename speakers, and every change goes into the
/// transcript file. The recording stays on this iPad, which has to stay awake with Chil open.
final class PadServer {
    let token: String
    let folder: URL                    // the stills
    let video: URL                     // the clip itself, served as it is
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

    init(folder: URL, video: URL, page: Data) {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        token = String((0..<10).map { _ in chars.randomElement()! })
        self.folder = folder; self.video = video; self.page = page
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
            file(c, video, video.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4", range: r.headers["range"])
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

    /// The addresses other machines can use to reach this iPad: its IPv4 addresses.
    static func addresses() -> [String] {
        var out: [String] = []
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


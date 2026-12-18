import Foundation
import CoreGraphics

struct Still: Identifiable, Equatable {
    let id: Int
    var t: Double
    var box: CGRect?
    var caption: String
}

struct TierRow: Equatable {
    var who: String
    var text: String
}

struct TLine: Identifiable, Equatable {
    let id: Int
    var t0: Double
    var t1: Double
    var num: String
    var spk: String
    var talk: String
    var rows: [TierRow] = []
    var figs: [Int] = []
    var heading: String? = nil      // extract heading shown above this line
    var translation: String = ""    // a free translation of the talk, shown in italics under it
    var plainTalk: String = ""      // the talk without the conduct symbols and the padding that makes room for them
    var headingSpan: String = ""    // its time span, shown lighter
    var src: Int = -1               // the line of the file this line of talk starts on (for editing)
    var speakerID: String { spk.trimmingCharacters(in: CharacterSet(charactersIn: "() ")) }
    var uncertainSpeaker: Bool { spk.hasPrefix("(") }
    /// The talk without action symbols and timed pauses, for subtitles.
    var subtitle: String {
        var s = talk
        for ch in ["+", "•", "*", "§", "#", "°", "↑", "↓", "<", ">", "=", "∆", "%"] { s = s.replacingOccurrences(of: ch, with: "") }
        s = s.replacingOccurrences(of: "\\(\\d*\\.\\d*\\)", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\(\\s*\\)", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }
}

struct Extract: Identifiable, Equatable {
    let id: Int
    var title: String
    var t0: Double
    var t1: Double
}

struct TEvent: Equatable {
    var track: String
    var t0: Double
    var t1: Double
    var text: String
}

/// A row of the detailed timeline. kind: t talk, g/p/o conduct (three tints).
struct Track: Identifiable, Equatable {
    let id: String
    var kind: String
}

/// Equatable, like the types in it, so that setting an unchanged transcript (a reload of a file that did not change) does not
/// redraw the views that read it.
struct Transcript: Equatable {
    var events: [TEvent] = []
    var tracks: [Track] = []
    var plain: String = ""           // the transcript without the time column, for copying
    var maxPlainChars: Int = 40      // the widest row when only the talk is shown
    var maxChars: Int = 60           // the widest transcript row, in characters, time column included
    var header: String = ""
    var lines: [TLine] = []
    var stills: [Int: Still] = [:]
    var extracts: [Extract] = []
    var speakers: [String] = []
    var sourceSize: CGSize? = nil    // the frame size the still boxes were measured in ("#video name WxH")

    /// "1:23.4", "1:23,4", "0:01:23.4" or plain seconds. Anything else is not a time.
    static let translationLabels: Set<String> = ["tr", "tra", "tran", "trans", "transl", "eng", "en", "engl"]
    static let glossLabels: Set<String> = ["gl", "gls", "glo", "gloss"]      // a word-by-word gloss: kept as a row under the talk, aligned with it

    static func parseTime(_ s: String) -> Double? {
        let p = s.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard !p.isEmpty, p.count <= 3, !p.contains(where: { $0 == nil || !$0!.isFinite || $0! < 0 }) else { return nil }
        return p.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }

    /// Reads the file whatever its text encoding, and tidies what a text editor may have left in it.
    static func read(_ url: URL) -> String? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        var s = String(data: d, encoding: .utf8)
            ?? (d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) ? String(data: d, encoding: .utf16) : nil)
            ?? String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .macOSRoman) ?? String(decoding: d, as: UTF8.self)
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        return s
    }

    /// The sidecar format: the plain Mondada transcript with a time before each numbered line.
    ///   Extract 1  Title  (0:00.0-0:19.0)
    ///   0:08.0  06  GUI   you can *just (0.5) put it on the counter
    ///               gui           *points LH--->
    ///               fig            #fig.3
    ///   #fig.3  0:09.0  600,110,1020,380  GUI points to the counter
    /// The notes (title, setting, participants, conventions, limits) come after the transcript, as text that starts at the margin.
    /// A file with the notes before the first extract heading or timed line, the older order, is read as well.
    /// The reader is forgiving: a line it cannot make sense of is left out, and the rest is used. Tabs, odd spacing, a missing
    /// line number or speaker, times out of order or past the end, and broken "#" lines do not stop it.
    static func parse(_ text: String, duration: Double) -> Transcript {
        var t = Transcript()
        var header: [String] = []
        var started = false
        var pendingHeading: String? = nil
        var pendingSpan = ""
        var prefixLen = 9
        var strictRows = true
        var plain: [String] = []
        func re(_ p: String) -> NSRegularExpression { (try? NSRegularExpression(pattern: p)) ?? NSRegularExpression() }
        let tm = "\\d+:\\d{1,2}(?::\\d{1,2})?(?:[.,]\\d+)?"
        let gap = re("\\s{2,}")
        let vid = re("^#video\\s+.*?(\\d+)\\s*[x×]\\s*(\\d+)\\s*$")
        let timed = re("^\\s{0,6}(\(tm))(?:\\s+(.*))?$")
        let ext = re("^\\s*Extract\\s+(\\d+)[.:]?\\s*(.*?)\\s*(?:\\(\\s*(\(tm))\\s*(?:-|–|—|to)\\s*(\(tm))\\s*\\))?\\s*$")
        let still = re("^#fig\\.?\\s*(\\d+)\\s+(\(tm))\\s*(.*)$")
        let boxRe = re("^(-?\\d+(?:\\.\\d+)?)\\s*,\\s*(-?\\d+(?:\\.\\d+)?)\\s*,\\s*(-?\\d+(?:\\.\\d+)?)\\s*,\\s*(-?\\d+(?:\\.\\d+)?)\\s*(.*)$")
        let figRef = re("#fig\\.(\\d+)")
        let looseSpk = re("^(\\(?[A-Z?]{1,4}\\)?)(:?)(?:\\s+(.*))?$")
        func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
            let ns = s as NSString
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        func fields(_ s: String, _ n: Int) -> [String] {      // split on runs of two or more spaces, at most n fields
            var out: [String] = []; var rest = s.trimmingCharacters(in: .whitespaces)
            while out.count < n - 1 {
                let ns = rest as NSString
                guard let m = gap.firstMatch(in: rest, range: NSRange(location: 0, length: ns.length)) else { break }
                out.append(ns.substring(to: m.range.location)); rest = ns.substring(from: m.range.location + m.range.length)
            }
            out.append(rest); return out
        }
        func untab(_ s: String) -> String {                   // tabs become spaces up to the next multiple of 8
            guard s.contains("\t") else { return s }
            var out = ""
            for ch in s { if ch == "\t" { out += String(repeating: " ", count: 8 - out.count % 8) } else { out.append(ch) } }
            return out
        }
        let limit = duration > 0 ? duration : Double.greatestFiniteMagnitude
        var lastT0 = 0.0
        var pendingExt: [Int] = []        // extract headings waiting for their first line
        var notesMode = false, notes: [String] = []
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
        for (fileLine, raw) in clean.components(separatedBy: "\n").enumerated() {
            let line = untab(raw)
            if line.hasPrefix("#") {
                // lines of data. One that is wrong is left out.
                if let g = groups(vid, line), let w = Double(g[1]), let h = Double(g[2]), w > 0, h > 0 { t.sourceSize = CGSize(width: w, height: h); started = true; continue }
                if line.hasPrefix("#track") {
                    let f = fields(line, 3)
                    if f.count >= 2, !f[1].isEmpty, !t.tracks.contains(where: { $0.id == f[1] }) { t.tracks.append(Track(id: f[1], kind: f.count > 2 && ["t", "g", "p", "o"].contains(f[2]) ? f[2] : "o")) }
                    started = true; continue
                }
                if line.hasPrefix("#ev") {
                    let f = fields(line, 5)
                    if f.count >= 4, let a = parseTime(f[1]), let b = parseTime(f[2]), !f[3].isEmpty {
                        let lo = min(a, b, limit), hi = min(max(a, b), limit)
                        t.events.append(TEvent(track: f[3], t0: lo, t1: hi, text: f.count > 4 ? f[4] : ""))
                    }
                    started = true; continue
                }
                if let g = groups(still, line), let n = Int(g[1]), let tt = parseTime(g[2]) {
                    var box: CGRect? = nil
                    var caption = g[3].trimmingCharacters(in: .whitespaces)
                    if let b = groups(boxRe, caption), let x0 = Double(b[1]), let y0 = Double(b[2]), let x1 = Double(b[3]), let y1 = Double(b[4]) {
                        if x1 > x0, y1 > y0, x0 >= 0, y0 >= 0 { box = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) }
                        caption = b[5].trimmingCharacters(in: .whitespaces)
                    } else if caption.lowercased().hasPrefix("full") {
                        caption = String(caption.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                    }
                    t.stills[n] = Still(id: n, t: min(tt, limit), box: box, caption: caption)
                    started = true; continue
                }
                if started { continue }          // an unknown "#" line among the data
            }
            if let g2 = groups(ext, line) {
                started = true; notesMode = false
                let a = parseTime(g2[3]), b = parseTime(g2[4])
                let e = Extract(id: Int(g2[1]) ?? t.extracts.count + 1, title: g2[2], t0: a.map { min($0, limit) } ?? -1, t1: b.map { min($0, limit) } ?? -1)
                t.extracts.append(e)
                pendingExt.append(t.extracts.count - 1)
                pendingHeading = e.title.isEmpty ? "Extract \(e.id)" : "Extract \(e.id). \(e.title)"
                pendingSpan = ""
                plain.append(line)
                continue
            }
            if let g = groups(timed, line), var t0 = parseTime(g[1]) {
                started = true; notesMode = false
                t0 = min(max(t0, lastT0), limit)          // a time that goes backwards, or past the end, is pulled into place
                lastT0 = t0
                for i in pendingExt where t.extracts[i].t0 < 0 { t.extracts[i].t0 = t0 }      // a heading without times starts at its first line
                pendingExt = []
                let bodyRaw = g[2]
                prefixLen = line.count - bodyRaw.count
                var num = "", spk = "", talk = ""
                let b = Array(pad(bodyRaw, 10))
                let numField = String(b[0..<4]).trimmingCharacters(in: .whitespaces)
                let spkField = String(b[4..<10]).trimmingCharacters(in: .whitespaces)
                let spkOK = spkField.isEmpty || (spkField.range(of: "^\\(?[A-Za-z?]{1,5}\\)?$", options: .regularExpression) != nil && spkField.contains(where: { $0.isUppercase || $0 == "?" }))
                let strict = b[3] == " " && (numField.isEmpty || numField.allSatisfy { $0.isNumber }) && spkOK && (b.count == 10 || b[9] == " " || spkField.count == 6)
                if strict {
                    num = numField; spk = spkField; talk = String(b[10...])
                    strictRows = true
                } else {
                    // typed by hand without the columns: an optional number, an optional speaker (capitals, or in brackets, or with a colon), then the talk
                    var rest = bodyRaw.trimmingCharacters(in: .whitespaces)
                    if let r = rest.range(of: "^\\d{1,4}[.)]?(?=\\s|$)", options: .regularExpression) {
                        num = rest[r].trimmingCharacters(in: CharacterSet(charactersIn: ".)")); rest = String(rest[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    }
                    if let sg = groups(looseSpk, rest), sg[1].count >= 2 || !sg[2].isEmpty {
                        spk = sg[1]; rest = sg[3]
                    }
                    talk = rest
                    prefixLen = line.count - line.drop(while: { $0 == " " }).count     // rows of this line are read loosely
                    strictRows = false
                }
                if num.isEmpty && spk.isEmpty && talk.trimmingCharacters(in: .whitespaces).isEmpty { continue }      // a time with nothing after it
                var l = TLine(id: t.lines.count, t0: t0, t1: t0, num: num, spk: spk, talk: talk)
                l.heading = pendingHeading; l.headingSpan = pendingSpan; pendingHeading = nil
                l.src = fileLine
                t.lines.append(l)
                plain.append(pad(num, 4) + pad(spk, 6) + talk)
                t.maxChars = max(t.maxChars, 18 + talk.count)
                continue
            }
            if !started { header.append(line); continue }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { if notesMode { notes.append("") } else { plain.append("") }; continue }
            // Text that starts at the margin is not transcript: it is the notes (title, setting, participants, conventions, limits),
            // which belong after the transcript. Everything up to the next timed line or extract heading goes with it.
            if notesMode || !line.hasPrefix(" ") || t.lines.isEmpty { notesMode = true; notes.append(line); continue }
            // a tier row of the current line: indented under it
            var who = "", txt = ""
            let body = Array(pad(String(line.dropFirst(prefixLen)), 10))
            let whoField = String(body[4..<10]).trimmingCharacters(in: .whitespaces)
            if strictRows, String(body[0..<4]).trimmingCharacters(in: .whitespaces).isEmpty, !whoField.contains(" "), whoField.count <= 5, line.count > prefixLen {
                who = whoField; txt = String(body[10...])
            } else {
                let rest = line.trimmingCharacters(in: .whitespaces)
                if let r = rest.range(of: "^[a-z]{1,5}:?(?=\\s)", options: .regularExpression) {
                    who = rest[r].trimmingCharacters(in: CharacterSet(charactersIn: ":")); txt = String(rest[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                } else { txt = rest }
            }
            if who.isEmpty && txt.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            // a translation: a row labelled tr (or tran, trans, eng), or, as in Mondada's conventions, an unlabelled row of plain words directly under the talk
            let li = t.lines.count - 1
            let words = txt.trimmingCharacters(in: .whitespaces)
            let unlabelled = who.isEmpty && t.lines[li].rows.isEmpty && (words.first.map { $0.isLetter || $0.isNumber || "\"'“‘([¿¡".contains($0) } ?? false)
            if Transcript.translationLabels.contains(who.lowercased()) || unlabelled {
                t.lines[li].translation += (t.lines[li].translation.isEmpty ? "" : " ") + words
                plain.append(String(repeating: " ", count: 10) + words)
                continue
            }
            t.lines[t.lines.count - 1].rows.append(TierRow(who: who, text: txt))
            plain.append("    " + pad(who, 6) + txt)
            t.maxChars = max(t.maxChars, 18 + txt.count)
            if who == "fig" {
                let ns = txt as NSString
                for m in figRef.matches(in: txt, range: NSRange(location: 0, length: ns.length)) {
                    if let n = Int(ns.substring(with: m.range(at: 1))) { t.lines[t.lines.count - 1].figs.append(n) }
                }
            }
        }
        // a line ends where the next one starts; the last line ends with the clip
        let end = duration > 0 ? duration : (t.lines.last.map { $0.t0 + 5 } ?? 0)
        for i in t.lines.indices {
            if i + 1 < t.lines.count { t.lines[i].t1 = max(t.lines[i].t0, t.lines[i + 1].t0) }
            else { t.lines[i].t1 = max(t.lines[i].t0 + 0.5, end) }
        }
        // extracts: a heading that no line follows and that has no time of its own is left out; times that make no sense are mended
        var fixed = t.extracts.filter { $0.t0 >= 0 }
        fixed.sort { $0.t0 < $1.t0 }
        for i in fixed.indices where fixed[i].t1 <= fixed[i].t0 { fixed[i].t1 = i + 1 < fixed.count ? max(fixed[i].t0, fixed[i + 1].t0) : max(fixed[i].t0, end) }
        t.extracts = fixed
        for i in t.lines.indices where t.lines[i].heading != nil {
            if let e = t.extracts.last(where: { $0.t0 <= t.lines[i].t0 + 0.0005 }) { t.lines[i].headingSpan = "\(clock(e.t0)) to \(clock(e.t1))" }
        }
        var seen: [String] = []
        for l in t.lines where !l.speakerID.isEmpty && !seen.contains(l.speakerID) { seen.append(l.speakerID) }
        t.speakers = seen
        // the notes: what stands before the transcript (the older order) and what stands after it
        func trim(_ a: [String]) -> [String] {
            var a = a
            while let last = a.last, last.trimmingCharacters(in: .whitespaces).isEmpty { a.removeLast() }
            while let first = a.first, first.trimmingCharacters(in: .whitespaces).isEmpty { a.removeFirst() }
            return a
        }
        let before = trim(header), after = trim(notes)
        t.header = (before + (before.isEmpty || after.isEmpty ? [] : [""]) + after).joined(separator: "\n")
        while let last = plain.last, last.isEmpty { plain.removeLast() }
        while let first = plain.first, first.isEmpty { plain.removeFirst() }
        t.plain = plain.joined(separator: "\n") + "\n" + (t.header.isEmpty ? "" : "\n\n" + t.header + "\n")
        t.finishTimeline()
        return t
    }

    func index(at time: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1, ans: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].t0 <= time + 0.0005 { ans = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return ans
    }

    /// Fills in what the file did not give: talk events from the lines, conduct events from the tier rows, and the track list.
    mutating func finishTimeline() {
        if !events.contains(where: { $0.track.hasSuffix(" talk") }) {
            for l in lines where !l.speakerID.isEmpty && !l.subtitle.isEmpty {
                events.append(TEvent(track: l.speakerID + " talk", t0: l.t0, t1: max(l.t0 + 0.1, l.t1), text: l.subtitle))
            }
        }
        if !events.contains(where: { !$0.track.hasSuffix(" talk") }) { events.append(contentsOf: conductFromRows()) }
        events.sort { $0.t0 < $1.t0 }
        var known = Set(tracks.map { $0.id })
        var extra: [Track] = []
        for sp in speakers where !known.contains(sp + " talk") && events.contains(where: { $0.track == sp + " talk" }) { extra.append(Track(id: sp + " talk", kind: "t")); known.insert(sp + " talk") }
        var k = 0
        let tints = ["g", "p", "o"]
        for e in events where !known.contains(e.track) {
            if e.track.hasSuffix(" talk") { extra.append(Track(id: e.track, kind: "t")) } else { extra.append(Track(id: e.track, kind: tints[k % 3])); k += 1 }
            known.insert(e.track)
        }
        tracks.append(contentsOf: extra)
        let talk = tracks.filter { $0.kind == "t" }, rest = tracks.filter { $0.kind != "t" }
        tracks = talk + rest
        // the talk alone: every symbol that the conduct tiers use is taken out of the talk line
        let keep = Set(" -.,>()'’:;/?!\"…")
        var symbols: Set<Character> = ["#"]
        for l in lines { for r in l.rows where r.who != "fig" && !Transcript.glossLabels.contains(r.who) { for ch in r.text where !ch.isLetter && !ch.isNumber && !keep.contains(ch) { symbols.insert(ch) } } }
        maxPlainChars = 40
        for i in lines.indices {
            var s = String(lines[i].talk.filter { !symbols.contains($0) })
            s = s.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            lines[i].plainTalk = s
            maxPlainChars = max(maxPlainChars, 18 + s.count)
        }
    }

    /// A rough reading of the tier rows when the file has no "#ev" lines: a symbol's column in the row is taken as a point in the line's time.
    func conductFromRows() -> [TEvent] {
        var out: [TEvent] = []
        var open: [String: Int] = [:]
        let marks = CharacterSet(charactersIn: "-,.>")
        for l in lines {
            let span = max(0.2, l.t1 - l.t0), width = max(1, l.talk.count)
            func at(_ c: Int) -> Double { l.t0 + span * min(1, Double(c) / Double(width)) }
            for r in l.rows where r.who != "fig" && !r.who.isEmpty && !Transcript.glossLabels.contains(r.who) {
                let chars = Array(r.text)
                var i = 0
                while i < chars.count {
                    if chars[i] == " " { i += 1; continue }
                    var j = i
                    while j < chars.count, !(chars[j] == " " && j + 1 < chars.count && chars[j + 1] == " ") { j += 1 }
                    let seg = String(chars[i..<j]).trimmingCharacters(in: .whitespaces)
                    let track = r.who.uppercased() + " conduct"
                    let words = seg.unicodeScalars.contains { CharacterSet.letters.contains($0) }
                    if !words {
                        if let k = open[r.who] { out[k].t1 = max(out[k].t0, at(j)); open[r.who] = nil }
                    } else {
                        var text = seg
                        let goesOn = text.hasSuffix("->") || text.hasSuffix("->>")
                        while let f = text.unicodeScalars.first, !CharacterSet.alphanumerics.contains(f), f != "(" { text.removeFirst() }
                        while let e = text.unicodeScalars.last, marks.contains(e) || !(CharacterSet.alphanumerics.contains(e) || e == ")" || e == "'") { text.removeLast() }
                        if let k = open[r.who] { out[k].t1 = max(out[k].t0, at(i)); open[r.who] = nil }
                        out.append(TEvent(track: track, t0: at(i), t1: goesOn ? l.t1 : max(at(i) + 0.1, at(j)), text: text))
                        if goesOn { open[r.who] = out.count - 1 }
                    }
                    i = j
                }
            }
            for (_, k) in open { out[k].t1 = max(out[k].t1, l.t1) }
        }
        return out
    }
}

func clock(_ t: Double, decimals: Int = 1) -> String {
    let tt = max(0, t)
    let m = Int(tt / 60)
    let s = tt - Double(m) * 60
    if decimals == 0 { return String(format: "%d:%02d", m, Int(s)) }
    return String(format: "%d:%0\(decimals + 3).\(decimals)f", m, s)
}

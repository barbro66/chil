import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// File > Import Transcript: takes a transcript typed elsewhere. One with times is used as it is. One without times gets
/// a time for each line of talk, by matching its words, in order, to the words the speech recognition in macOS hears.
enum TranscriptImport {
    struct Row { var who: String; var text: String; var offset: Int }
    struct Line { var num: String; var spk: String; var talk: String; var heading: String? = nil; var rows: [Row] = []; var words: [String] = []; var t0: Double? = nil; var t1: Double? = nil }

    static func norm(_ w: String) -> String { String(w.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" }) }
    /// The words of a line of talk, without the transcription symbols, pauses and comments.
    static func words(of talk: String) -> [String] {
        var s = talk
        for p in ["\\(\\(.*?\\)\\)", "\\(\\d*\\.?\\d*\\)", "#fig\\.?\\d+", "\\.h+|h+\\.", "[\\[\\]<>°↑↓=:*+•§@^~$%&∆‡†¤]"] {
            s = s.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        return s.split(whereSeparator: { $0 == " " || $0 == "-" }).map { norm(String($0)) }.filter { !$0.isEmpty && !$0.allSatisfy({ $0.isNumber }) }
    }
    static func similar(_ a: String, _ b: String) -> Int {
        if a == b { return 2 }
        if a.count >= 3, b.count >= 3, a.prefix(3) == b.prefix(3), abs(a.count - b.count) <= 2 { return 1 }
        return -1
    }

    /// Reads a transcript without times into lines of talk with their rows of conduct. Text it cannot place goes to the notes.
    static func read(_ text: String) -> (lines: [Line], notes: [String]) {
        let raw = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\t", with: "    ")
            .components(separatedBy: "\n").filter { !$0.hasPrefix("#") }
        let head = try! NSRegularExpression(pattern: "^(\\s*)(?:(\\d{1,4})[.):]?(?=\\s|$))?(\\s*)(?:(\\(?[A-Za-z?]{1,12}\\)?):(?=\\s|$)|(\\([A-Z?]{1,5}\\)|[A-Z?]{2,5}(?=\\s{2,}|$)|(?<=\\d\\s{1,6})[A-Z]{3,5}(?=\\s))(?=\\s|$))?(\\s*)")
        let tier = try! NSRegularExpression(pattern: "^\\s+([a-z]{1,6})(\\s+)(\\S.*)$")
        func parts(_ l: String) -> (num: String, spk: String, col: Int)? {
            let ns = l as NSString
            guard let m = head.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else { return nil }
            func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            let spk = g(4).isEmpty ? g(5) : g(4)
            if g(2).isEmpty && spk.isEmpty { return nil }
            return (g(2), spk, m.range.length)
        }
        let body = raw.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let marked = body.filter { parts($0) != nil }.count
        let structured = body.count > 0 && Double(marked) / Double(body.count) >= 0.25
        var lines: [Line] = [], notes: [String] = []
        var talkCol = 0, n = 0
        var pending: String? = nil
        for l in raw {
            let trimmed = l.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.range(of: "^Extract\\s+\\d+", options: .regularExpression) != nil {       // an extract heading: kept, without any old times
                pending = trimmed.replacingOccurrences(of: "\\s*\\([^)]*\\)\\s*$", with: "", options: .regularExpression); continue
            }
            let before = lines.count
            defer { if pending != nil, let k = lines.indices.last, lines[k].heading == nil, lines.count > before { lines[k].heading = pending; pending = nil } }
            if !structured {                       // plain text: every line is a line of talk
                n += 1; lines.append(Line(num: String(format: "%02d", n), spk: "", talk: trimmed, words: words(of: trimmed))); continue
            }
            if let p = parts(l) {
                let chars = Array(l)
                let talk = p.col < chars.count ? String(chars[p.col...]) : ""
                var spk = p.spk
                let inner = spk.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                if inner.count > 3 || !inner.contains(where: { $0.isUppercase || $0 == "?" }) {     // a name: its first three letters in capitals
                    let short = String(inner.prefix(3)).uppercased()
                    spk = spk.hasPrefix("(") ? "(\(short))" : short
                }
                n += 1
                lines.append(Line(num: p.num.isEmpty ? String(format: "%02d", n) : p.num, spk: spk, talk: talk, words: words(of: talk)))
                talkCol = p.col
                continue
            }
            if lines.isEmpty { notes.append(trimmed); continue }
            let ns = l as NSString
            if let m = tier.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) {
                lines[lines.count - 1].rows.append(Row(who: ns.substring(with: m.range(at: 1)), text: ns.substring(with: m.range(at: 3)), offset: max(0, m.range(at: 3).location - talkCol)))
            } else if lines[lines.count - 1].rows.isEmpty {
                lines[lines.count - 1].talk += " " + trimmed          // the talk runs on to the next line
                lines[lines.count - 1].words += words(of: trimmed)
            } else {
                n += 1; lines.append(Line(num: String(format: "%02d", n), spk: "", talk: trimmed, words: words(of: trimmed)))
            }
        }
        return (lines, notes)
    }

    /// Gives each line the time of its first matched word. Returns how many of the words were matched.
    static func align(_ lines: inout [Line], to heard: [SpokenWord], duration: Double) throws -> (matched: Int, total: Int) {
        var a: [(String, Int)] = []
        for (i, l) in lines.enumerated() { for w in l.words { a.append((w, i)) } }
        let b = heard.map { norm($0.w) }
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { throw WordsError("No words to match: the file or the sound has none.") }
        guard n * m <= 60_000_000 else { throw WordsError("This transcript is too long to match in one go. Trim the clip into sections first.") }
        var prev = [Int32](repeating: 0, count: m + 1), cur = [Int32](repeating: 0, count: m + 1)
        var trace = [UInt8](repeating: 0, count: (n + 1) * (m + 1))       // 1 both, 2 skip a file word, 3 skip a heard word
        for j in 1...m { prev[j] = Int32(-j); trace[j] = 3 }
        for i in 1...n {
            cur[0] = Int32(-i); trace[i * (m + 1)] = 2
            let w = a[i - 1].0
            for j in 1...m {
                let d = prev[j - 1] + Int32(similar(w, b[j - 1])), u = prev[j] - 1, l = cur[j - 1] - 1
                if d >= u && d >= l { cur[j] = d; trace[i * (m + 1) + j] = 1 } else if u >= l { cur[j] = u; trace[i * (m + 1) + j] = 2 } else { cur[j] = l; trace[i * (m + 1) + j] = 3 }
            }
            swap(&prev, &cur)
        }
        var i = n, j = m, matched = 0
        while i > 0 || j > 0 {
            switch trace[i * (m + 1) + j] {
            case 1:
                if similar(a[i - 1].0, b[j - 1]) > 0 {
                    matched += 1
                    let k = a[i - 1].1, h = heard[j - 1]
                    lines[k].t0 = h.t0                                  // going backwards: the last one set is the first word of the line
                    if lines[k].t1 == nil { lines[k].t1 = h.t1 }
                }
                i -= 1; j -= 1
            case 2: i -= 1
            default: j -= 1
            }
        }
        guard Double(matched) >= 0.2 * Double(n) else { throw WordsError("The words in the file do not match the sound of this video (\(matched) of \(n) matched). Check that it is the right file and the right language.") }
        // lines without a matched word: a pause starts where the line before ends; others are spread between their neighbours
        var k = 0
        while k < lines.count {
            if lines[k].t0 != nil { k += 1; continue }
            var e = k; while e < lines.count, lines[e].t0 == nil { e += 1 }
            let lo = k > 0 ? (lines[k - 1].t1 ?? lines[k - 1].t0 ?? 0) : 0
            let hi = e < lines.count ? (lines[e].t0 ?? duration) : max(lo, duration)
            for q in k..<e { let f = Double(q - k) / Double(e - k); lines[q].t0 = lo + (max(hi, lo) - lo) * f }
            k = e
        }
        var last = 0.0
        for q in lines.indices { let t = max(last, min(lines[q].t0 ?? last, duration > 0 ? duration : .greatestFiniteMagnitude)); lines[q].t0 = t; last = t }
        return (matched, n)
    }

    static func sidecar(lines: [Line], notes: [String], videoName: String, source: String, duration: Double, size: CGSize, language: String, matched: Int, total: Int) -> String {
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        let short = { (t: Double) in String(NativeWords.fm(t).dropLast()) }
        var out: [String] = lines.first?.heading == nil ? ["Extract 1  Whole clip  (\(short(0))-\(short(duration)))", ""] : []
        for l in lines {
            if let h = l.heading { out += [out.isEmpty ? "" : "", h, ""] }
            out.append(pad(NativeWords.fm(l.t0 ?? 0), 7) + "  " + pad(String(l.num.suffix(3)), 4) + pad(l.spk, 6) + l.talk)
            for r in l.rows { out.append(String(repeating: " ", count: 13) + pad(r.who, 6) + String(repeating: " ", count: r.offset) + r.text) }
        }
        out += ["", "", "Transcript of \(videoName), imported from \(source).",
                "The file had no times. Each line was given the time of its first word that the speech recognition in macOS (\(NativeWords.name(language))) also heard: \(matched) of \(total) words matched. Lines with no matched word were placed between their neighbours. The times are approximate and nothing has been checked by ear. Conduct is not timed."]
        if !notes.isEmpty { out += [""] + notes }
        out += ["", "#video \(videoName) \(Int(size.width))x\(Int(size.height))"]
        return out.joined(separator: "\n") + "\n"
    }

    static func timed(text: String, video: URL, source: String, duration: Double, size: CGSize, language: String, say: @escaping (String) -> Void) async throws -> String {
        var (lines, notes) = read(text)
        guard !lines.isEmpty else { throw WordsError("No lines of talk were found in that file.") }
        let heard = try await NativeWords.recognise(video: video, language: language, say: say)
        say("Matching the words to the sound")
        let r = try align(&lines, to: heard, duration: duration)
        return sidecar(lines: lines, notes: notes, videoName: video.lastPathComponent, source: source, duration: duration, size: size, language: language, matched: r.matched, total: r.total)
    }
}

extension AppState {
    func importTranscript() {
        if blockedReadOnly() { return }
        guard !genRunning, let video = videoURL, let side = sidecarURL else { return }
        let p = NSOpenPanel()
        p.title = "Import Transcript"; p.prompt = "Import"; p.allowedContentTypes = [.plainText, .text]; p.allowsOtherFileTypes = true
        p.directoryURL = video.deletingLastPathComponent()
        p.message = "Choose a transcript as plain text. Without times, each line is timed from the sound, in \(NativeWords.name(genLanguage)) (the language set in Generate Transcript)."
        guard p.runModal() == .OK, let src = p.url, src != side, let text = Transcript.read(src) else { return }
        if !Transcript.parse(text, duration: duration).lines.isEmpty {            // it has times already
            if let e = putSidecar(text, at: side) { genError = e } else { loadSidecar(side) }
            return
        }
        addTimes(to: text, from: src.lastPathComponent, video: video, side: side)
    }

    /// Writes the transcript beside the video; the file that was there is kept under the name ending in .previous.txt.
    func putSidecar(_ s: String, at side: URL) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: side.path) {
            let prev = side.deletingPathExtension().appendingPathExtension("previous.txt")
            try? fm.removeItem(at: prev); try? fm.moveItem(at: side, to: prev)
        }
        do { try s.write(to: side, atomically: true, encoding: .utf8); return nil } catch { return "The transcript file could not be written: \(error.localizedDescription)" }
    }

    /// Times a transcript that has none, from the sound of the video, and saves it as the transcript of the video.
    func addTimes(to text: String, from source: String, video: URL, side: URL) {
        guard !genRunning else { return }
        let lang = genLanguage, dur = duration, size = videoSize
        genBuffer = ""; genLog = []; genError = nil; genDraftShown = false; genStep = "Reading the sound"; genStepNo = 1; genSteps = 2
        genStarted = Date(); genEstimate = nativeMinutes; genVideoName = video.lastPathComponent; genRunning = true; genCancelled = false
        genTask = Task {
            let failure: String?
            do {
                let out = try await TranscriptImport.timed(text: text, video: video, source: source, duration: dur, size: size, language: lang) { t in
                    DispatchQueue.main.async { self.genStep = t; self.genLog = [t] }
                }
                failure = await MainActor.run { self.genCancelled ? nil : self.putSidecar(out, at: side) }
            } catch { failure = error.localizedDescription }
            await MainActor.run {
                self.genRunning = false; self.genTask = nil
                if self.genCancelled { self.genError = nil; self.genStep = ""; return }
                if let failure { self.genError = failure } else if self.videoURL == video { self.loadSidecar(side) }
            }
        }
    }

    /// A video was opened and the text file beside it has no times: add them, if it reads as a transcript.
    func timeSidecarIfNeeded(video: URL, side: URL) {
        guard !genRunning, transcript.lines.isEmpty, let text = Transcript.read(side), !TranscriptImport.read(text).lines.isEmpty else { return }
        message = nil
        addTimes(to: text, from: side.lastPathComponent, video: video, side: side)
    }
}

import AVFoundation
import Speech
import AppKit

/// The words of a clip from the speech recognition built into macOS. Nothing leaves the Mac, and no other program is needed.
struct SpokenWord {
    var w: String; var t0: Double; var t1: Double
    var p: Double = 1       // how sure the recogniser was (Whisper only)
    var sp: Int? = nil      // speaker number from the sound, when speakers are told apart
    var ov = false          // said while another voice was speaking
}

struct WordsError: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

enum NativeWords {
    static let languages: [(id: String, name: String)] = [
        ("en-GB", "English (UK)"), ("en-US", "English (US)"), ("da-DK", "Danish"), ("sv-SE", "Swedish"), ("nb-NO", "Norwegian"), ("fi-FI", "Finnish"),
        ("de-DE", "German"), ("nl-NL", "Dutch"), ("fr-FR", "French"), ("es-ES", "Spanish"), ("it-IT", "Italian"), ("pt-BR", "Portuguese"),
        ("ja-JP", "Japanese"), ("zh-CN", "Chinese (Mandarin)"), ("ko-KR", "Korean")]
    static func name(_ id: String) -> String { languages.first { $0.id == id }?.name ?? id }
    static var defaultLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        if let exact = languages.first(where: { $0.id == Locale.current.identifier.replacingOccurrences(of: "_", with: "-") }) { return exact.id }
        return languages.first { $0.id.hasPrefix(code + "-") }?.id ?? "en-GB"
    }

    /// The sound track alone, as a file the recogniser reads.
    static func extractAudio(from video: URL) async throws -> URL {
        let asset = AVURLAsset(url: video)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { throw WordsError("This video has no sound track.") }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("chil-\(UUID().uuidString).m4a")
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw WordsError("The sound could not be read from this video.") }
        ex.outputURL = out; ex.outputFileType = .m4a
        await ex.export()
        guard ex.status == .completed else { throw WordsError("The sound could not be read from this video. \(ex.error?.localizedDescription ?? "")") }
        return out
    }

    static func recognise(video: URL, language: String, say: @escaping (String) -> Void) async throws -> [SpokenWord] {
        // one at a time across windows: the models are shared, and two runs at once would only slow each other
        let q = RecognitionQueue.shared
        if await q.isBusy { say("Waiting for the transcript in another window") }
        await q.acquire()
        do { let r = try await recogniseNow(video: video, language: language, say: say); await q.release(); return r }
        catch { await q.release(); throw error }
    }

    private static func recogniseNow(video: URL, language: String, say: @escaping (String) -> Void) async throws -> [SpokenWord] {
        say("Reading the sound")
        let audio = try await extractAudio(from: video)
        defer { try? FileManager.default.removeItem(at: audio) }
        let words = try await plainWords(audio: audio, language: language, say: say)
        SpeakerTurns.last = []
        guard SpeakerTurns.on, !words.isEmpty else { return words }
        let turns = try await SpeakerTurns.find(audio: audio, say: say)
        SpeakerTurns.last = turns
        return SpeakerTurns.label(words, turns: turns)
    }

    static func plainWords(audio: URL, language: String, say: @escaping (String) -> Void) async throws -> [SpokenWord] {
        if Recogniser.chosen == .whisper { return try await WhisperWords.recognise(audio: audio, language: language, say: say) }
        let locale = Locale(identifier: language)
        if #available(macOS 26.0, *) {
            if let words = try await analyse(audio: audio, locale: locale, say: say) { return words }
        }
        return try await legacy(audio: audio, locale: locale, say: say)
    }

    /// macOS 26 and later: the long-form recogniser. Returns nil when it does not have this language.
    @available(macOS 26.0, *)
    static func analyse(audio: URL, locale: Locale, say: @escaping (String) -> Void) async throws -> [SpokenWord]? {
        guard SpeechTranscriber.isAvailable, let loc = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        let transcriber = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            say("Getting the speech model for \(name(locale.identifier.replacingOccurrences(of: "_", with: "-"))) from Apple (first time only)")
            try await request.downloadAndInstall()
        }
        say("Recognising the words")
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: audio)
        let collect = Task { () throws -> [SpokenWord] in
            var out: [SpokenWord] = []
            for try await result in transcriber.results {
                for run in result.text.runs {
                    guard let range = run.audioTimeRange else { continue }
                    let w = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if w.isEmpty { continue }
                    out.append(SpokenWord(w: w, t0: range.start.seconds, t1: range.end.seconds))
                }
            }
            return out
        }
        if let last = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: last) }
        else { await analyzer.cancelAndFinishNow() }
        return try await collect.value
    }

    /// Before macOS 26: the older recogniser, on this Mac only (never Apple's servers).
    static func legacy(audio: URL, locale: Locale, say: @escaping (String) -> Void) async throws -> [SpokenWord] {
        let lang = name(locale.identifier.replacingOccurrences(of: "_", with: "-"))
        guard let rec = SFSpeechRecognizer(locale: locale) else { throw WordsError("macOS has no speech recognition for \(lang).") }
        let status = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw WordsError("Speech recognition is not allowed for Chil. Allow it in System Settings, Privacy & Security, Speech Recognition.") }
        guard rec.supportsOnDeviceRecognition, rec.isAvailable else { throw WordsError("This Mac cannot recognise \(lang) without sending the sound to Apple, so no transcript was made. In System Settings, Keyboard, Dictation, add \(lang) and try again.") }
        say("Recognising the words")
        let req = SFSpeechURLRecognitionRequest(url: audio)
        req.requiresOnDeviceRecognition = true; req.shouldReportPartialResults = false; req.addsPunctuation = true
        return try await withCheckedThrowingContinuation { c in
            var done = false
            rec.recognitionTask(with: req) { result, error in
                if done { return }
                if let result, result.isFinal {
                    done = true
                    c.resume(returning: result.bestTranscription.segments.map { SpokenWord(w: $0.substring, t0: $0.timestamp, t1: $0.timestamp + $0.duration) })
                } else if let error { done = true; c.resume(throwing: WordsError("The words could not be recognised. \(error.localizedDescription)")) }
            }
        }
    }

    static func fm(_ t: Double) -> String { String(format: "%d:%05.2f", Int(t) / 60, t - Double(60 * (Int(t) / 60))) }

    /// The transcript file for the words alone: a new line at each pause or sentence end, with the longer pauses on lines of their own.
    static func sidecar(words: [SpokenWord], videoName: String, duration: Double, size: CGSize, language: String) -> String {
        var cur: [SpokenWord] = []
        let told = words.contains { $0.sp != nil }
        var lines: [(Double, Double, String, String)] = []
        func flush() {
            guard let f = cur.first, let l = cur.last else { return }
            // Brackets round the words said in overlap, as in Jefferson notation.
            var parts: [String] = []
            for (i, w) in cur.enumerated() {
                let open = w.ov && (i == 0 || !cur[i - 1].ov), close = w.ov && (i == cur.count - 1 || !cur[i + 1].ov)
                parts.append((open ? "[" : "") + w.w + (close ? "]" : ""))
            }
            lines.append((f.t0, l.t1, parts.joined(separator: " "), f.sp.map { SpeakerTurns.name($0) } ?? "S")); cur = []
        }
        for w in words {
            if let l = cur.last {
                let gap = w.t0 - l.t1, n = cur.reduce(0) { $0 + $1.w.count + 1 }
                let end = l.w.last.map { ".?!".contains($0) } ?? false
                if gap >= 0.35 || (end && n > 12) || n > 72 || (l.w.hasSuffix(",") && n > 40) || (w.sp != nil && w.sp != l.sp) { flush() }
            }
            cur.append(w)
        }
        flush()
        let short = { (t: Double) in String(fm(t).dropLast()) }
        var out = ["Extract 1  Whole clip, words only  (\(short(0))-\(short(duration)))", ""]
        var n = 0, last = 0.0
        for (t0, t1, text, who) in lines {
            if t0 - last >= 0.5 { n += 1; out.append(String(format: "%@  %02d        (%.1f)", fm(last), n, t0 - last)) }
            n += 1; out.append(String(format: "%@  %02d  %@   %@", fm(t0), n, "(" + who + ")", text)); last = max(last, t1)
        }
        out += ["", "", "Quick transcript of \(videoName) (\(short(duration)))",
                "The words alone, from \(Recogniser.chosen == .whisper ? "Whisper speech recognition on this Mac" : "the speech recognition built into macOS") (\(name(language))). No human has listened and nothing has been checked.",
                told ? "Speakers are told apart by voice alone (A, B, ...): a letter is a voice, not a person, and can be wrong. Square brackets mark words said while another voice was speaking; the words of the quieter voice are often missing. Embodied conduct and stills are not in this transcript. Pauses are measured between recognised words and are approximate."
                     : "Speakers, embodied conduct and stills are not in this transcript. Pauses are measured between recognised words and are approximate.",
                "", told ? "(A)   a voice told apart by sound, not yet named" : "(S)   speaker not yet identified", "",
                "#video \(videoName) \(Int(size.width))x\(Int(size.height))"]
        return out.joined(separator: "\n") + "\n"
    }
}

extension AppState {
    var genLanguage: String {
        get { UserDefaults.standard.string(forKey: "genLanguage") ?? NativeWords.defaultLanguage }
        set { UserDefaults.standard.set(newValue, forKey: "genLanguage"); objectWillChange.send() }
    }
    /// Minutes for the words alone with the built-in recognition.
    var nativeMinutes: Int { max(1, Int((duration / 60 / 4).rounded(.up))) }

    /// The talk-only transcript, made inside the app.
    func generateWords() {
        guard !genRunning, let video = videoURL, let side = sidecarURL else { return }
        let lang = genLanguage, dur = duration, size = videoSize
        genBuffer = ""; genLog = []; genError = nil; genDraftShown = false; genStep = "Reading the sound"; genStepNo = 1; genSteps = 2
        genStarted = Date(); genEstimate = nativeMinutes; genVideoName = video.lastPathComponent; genRunning = true; genCancelled = false
        genTask = Task {
            let failure: String?
            do {
                let words = try await NativeWords.recognise(video: video, language: lang) { text in
                    DispatchQueue.main.async { self.genStep = text; self.genLog = [text] }
                }
                if words.isEmpty { throw WordsError("No words were recognised in this clip. Check that the language (\(NativeWords.name(lang))) is right.") }
                let text = NativeWords.sidecar(words: words, videoName: video.lastPathComponent, duration: dur, size: size, language: lang)
                failure = await MainActor.run { () -> String? in
                    if self.genCancelled { return nil }
                    self.genStepNo = 2
                    let fm = FileManager.default
                    if fm.fileExists(atPath: side.path) {
                        let prev = side.deletingPathExtension().appendingPathExtension("previous.txt")
                        try? fm.removeItem(at: prev); try? fm.moveItem(at: side, to: prev)
                    }
                    do { try text.write(to: side, atomically: true, encoding: .utf8); return nil } catch { return "The transcript file could not be written: \(error.localizedDescription)" }
                }
            } catch { failure = error.localizedDescription }
            await MainActor.run {
                self.genRunning = false; self.genTask = nil
                if self.genCancelled { self.genError = nil; self.genStep = ""; return }
                if let failure { self.genError = failure } else if self.videoURL == video { self.loadSidecar(side) }
            }
        }
    }

    /// Asked before any frame leaves the Mac. Returns true to go on, false to stop; "Words Only" starts the talk-only transcript itself.
    func confirmSending() -> Bool {
        let m = maker
        let a = NSAlert()
        a.messageText = "Send frames from this video to \(m.company)?"
        a.informativeText = "To write the Mondada transcript, still frames from the whole clip and the recognised words are sent to \(m.company)\(m == .cli ? " through the claude tool" : "") (model \(model(for: m))). \(m == .openai && UserDefaults.standard.bool(forKey: "sendSound") ? "The sound of the whole clip is sent too, because that is turned on in Settings." : "The sound is not sent.")\n\nPeople can be recognised in the frames. Check that the consent given for this recording, and your data agreement, allow this.\n\nWords Only makes the talk-only transcript on this Mac and sends nothing."
        a.addButton(withTitle: "Send and Generate")
        a.addButton(withTitle: "Words Only")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertSecondButtonReturn: generateWords(); return false
        default: return false
        }
    }
}

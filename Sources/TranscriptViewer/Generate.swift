import SwiftUI
import AppKit

/// Making a transcript: the app runs Tools/generate.sh, which prepares the clip, has Claude write the transcript,
/// and saves it as the .txt file beside the video. The script reports its progress as "STEP n/5 text" lines.
extension AppState {
    var toolsURL: URL? { Self.toolsURLNow }
    static var toolsURLNow: URL? {
        if let p = ProcessInfo.processInfo.environment["TV_TOOLS"] { return URL(fileURLWithPath: p) }
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Tools"), FileManager.default.fileExists(atPath: r.appendingPathComponent("generate.sh").path) { return r }
        return nil
    }
    /// Rough time for this clip in minutes: a fixed part for the set-up and the recognition, and a part that grows with the clip.
    var estimateMinutes: Int { max(4, Int((2 + 5 * duration / 60).rounded())) }
    /// Minutes until the words alone are on screen.
    var quickMinutes: Int { max(1, Int((duration / 60 / 2).rounded(.up))) }
    var sidecarName: String { sidecarURL?.lastPathComponent ?? "the .txt file" }

    func generate() {
        if blockedReadOnly() { return }
        guard !genRunning, let video = videoURL, let side = sidecarURL else { return }
        if !genMondada { generateWords(); return }
        if let why = makerProblem { genError = why; return }
        guard confirmSending() else { return }
        guard let tools = toolsURL else { genError = "The transcript tools are missing from the app. Build it again with make_app.sh."; return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [tools.appendingPathComponent("generate.sh").path, video.path, side.path, genMondada ? "mondada" : "talk"]
        var env = makerEnvironment(); env["TV_LANGUAGE"] = genLanguage
        env.merge(ClipNotes.environment(video, description: genAdvice, noTalk: genNoTalk)) { $1 }
        if maker == .openai, UserDefaults.standard.bool(forKey: "sendSound") { env["TV_SEND_SOUND"] = "1" }
        if let exe = Bundle.main.executablePath { env["TV_APPBIN"] = exe }
        genNeedsPython = false
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        genBuffer = ""; genLog = []; genError = nil; genDraftShown = false; genStep = "Starting"; genStepNo = 0; genStarted = Date(); genEstimate = genMondada ? estimateMinutes : quickMinutes; genSteps = genMondada ? 4 : 2; genVideoName = video.lastPathComponent
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty, let text = String(data: d, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.genFeed(text) }
        }
        p.terminationHandler = { [weak self] pr in
            DispatchQueue.main.async {
                pipe.fileHandleForReading.readabilityHandler = nil
                self?.genFinished(status: pr.terminationStatus, video: video, side: side)
            }
        }
        do { try p.run(); genProcess = p; genRunning = true; genCancelled = false } catch { genError = "The transcript tools could not be started: \(error.localizedDescription)" }
    }

    private func genFeed(_ text: String) {
        genBuffer += text
        while let nl = genBuffer.firstIndex(of: "\n") {
            let line = String(genBuffer[..<nl]).trimmingCharacters(in: .whitespaces)
            genBuffer = String(genBuffer[genBuffer.index(after: nl)...])
            if line.isEmpty { continue }
            if line.hasPrefix("STEP ") {
                let rest = line.dropFirst(5)
                if let sp = rest.firstIndex(of: " ") {
                    let nm = rest[..<sp].split(separator: "/")
                    genStepNo = Int(nm.first ?? "") ?? genStepNo
                    if nm.count > 1, let m = Int(nm[1]) { genSteps = m }
                    genStep = String(rest[rest.index(after: sp)...])
                }
            } else if line.hasPrefix("DRAFT ") {
                // the words alone are ready: show them while the rest is made
                if let side = sidecarURL, side.path == String(line.dropFirst(6)) { loadSidecar(side); genDraftShown = true }
            } else if line.hasPrefix("FAILED ") {
                var e = String(line.dropFirst(7))
                if e.hasPrefix("NEED_PYTHON ") { e = String(e.dropFirst(12)) + " Install them, then try again. The talk-only transcript does not need them."; genNeedsPython = true }
                genError = e
            }
            else if !line.hasPrefix("DONE ") { genLog.append(String(line.prefix(160))); if genLog.count > 4 { genLog.removeFirst(genLog.count - 4) } }
        }
    }

    private func genFinished(status: Int32, video: URL, side: URL) {
        genRunning = false; genProcess = nil
        if genCancelled { genError = nil; genStep = ""; return }
        if status == 0, FileManager.default.fileExists(atPath: side.path) {
            if videoURL == video { loadSidecar(side) }
            NSApplication.shared.requestUserAttention(.informationalRequest)
        } else if genError == nil { genError = "The transcript was not made (the tools stopped with code \(status))." }
    }

    func cancelGenerate() {
        if let t = genTask { genCancelled = true; t.cancel(); genRunning = false; genTask = nil; genStep = ""; return }
        guard let p = genProcess else { return }
        genCancelled = true
        let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); k.arguments = ["-TERM", "-P", "\(p.processIdentifier)"]
        try? k.run(); k.waitUntilExit()
        p.terminate()
    }
}

/// Shown at the top of the transcript side: the offer to make a transcript, the progress while one is made, or what went wrong.
struct GeneratePanel: View {
    @Environment(AppState.self) var s
    func mmss(_ t: TimeInterval) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if s.genRunning {
                EmptyView()
            } else if let e = s.genError {
                Text("The transcript was not made").font(Th.ui(15, .semibold)).foregroundStyle(Th.fg)
                Text(e).font(Th.ui(13)).foregroundStyle(Th.fg).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Try again") { s.generate() }.buttonStyle(Boxed()).help("Make the transcript again with the same settings")
                    SettingsLink { Text("Settings…") }.buttonStyle(Boxed())
                    if s.genNeedsPython {
                        Button("Install Apple's Tools…") { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select"); p.arguments = ["--install"]; try? p.run() }.buttonStyle(Boxed()).help("Install Apple's command line developer tools, which bring Python 3")
                    }
                    Button("Dismiss") { s.genError = nil }.buttonStyle(Boxed()).help("Hide this message")
                }
            } else {
                Text("No transcript for this video").font(Th.ui(15, .semibold)).foregroundStyle(Th.fg)
                Text("The app looks for \(s.sidecarName) beside the video. It can make a first-pass draft.")
                    .font(Th.ui(13)).foregroundStyle(Th.fg).fixedSize(horizontal: false, vertical: true)
                GenerateChoice()
                Button("Generate transcript") { s.generate() }.buttonStyle(Boxed()).help("Make a transcript of this clip (Shift-Command-G)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4).fill(Th.panel))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Th.rule, lineWidth: 1))
        .padding(.bottom, 10)
    }
}

/// A strip that stays at the top of the transcript side while a transcript is being made.
struct GenerateBar: View {
    @Environment(AppState.self) var s
    func mmss(_ t: TimeInterval) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ProgressView().controlSize(.small)
                Text(s.genDraftShown ? "Words only for now. \(s.maker.who) is adding speakers, conduct and stills." : "Making the transcript of \(s.genVideoName)")
                    .font(Th.ui(13, .semibold)).foregroundStyle(Th.fg).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Cancel") { s.cancelGenerate() }.buttonStyle(Boxed()).help("Stop making the transcript; what is already on screen stays")
            }
            TimelineView(.periodic(from: .now, by: 1)) { c in
                Text("Step \(max(1, s.genStepNo)) of \(s.genSteps). \(mmss(c.date.timeIntervalSince(s.genStarted ?? c.date))) so far, about \(s.genEstimate) \(s.genEstimate == 1 ? "minute" : "minutes") in all. \(s.genLog.last ?? "")")
                    .font(Th.ui(12)).foregroundStyle(Th.mut).lineLimit(1)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Th.b4)
                    Rectangle().fill(Th.acc).frame(width: g.size.width * CGFloat(max(1, s.genStepNo)) / CGFloat(max(1, s.genSteps)))
                }
            }.frame(height: 3)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Th.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Th.rule).frame(height: 1) }
    }
}

/// The choice between a Mondada transcript and the talk alone, with the time each takes.
struct GenerateChoice: View {
    @Environment(AppState.self) var s
    func mins(_ n: Int) -> String { "about \(n) \(n == 1 ? "minute" : "minutes")" }
    var body: some View {
        @Bindable var b = s
        let _ = s.settingsTick     // redraw when the recogniser or speaker detection changes
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $b.genMondada) { Text("Mondada transcript: speakers, embodied conduct and stills").font(Th.ui(13)).foregroundStyle(Th.fg) }.toggleStyle(.checkbox)
                .help("On: a language model adds speakers, embodied conduct and stills. Off: the talk only, made on this Mac.")
            Text(s.genMondada
                 ? "The words appear after \(mins(s.quickMinutes)), so you can start work. \(s.maker.who) then adds speakers, conduct and stills in the background: \(mins(s.estimateMinutes)) in all for this clip."
                 : "The talk only: the words and their times from the speech recognition in macOS, without speakers. It is made on this Mac, nothing is sent anywhere, and it takes \(mins(s.nativeMinutes)) for this clip.")
                .font(Th.ui(13)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            Picker("Speech recognition", selection: Binding(get: { _ = s.settingsTick; return Recogniser.chosen }, set: { Recogniser.chosen = $0; s.settingsTick += 1 })) {
                ForEach(Recogniser.allCases) { Text($0.label).tag($0) }
            }.font(Th.ui(13)).frame(maxWidth: 520, alignment: .leading)
                .help("The speech recogniser for the words and their times: the one in macOS, or Whisper (downloaded once, then run on this Mac)")
            Toggle(isOn: Binding(get: { _ = s.settingsTick; return SpeakerTurns.on }, set: { SpeakerTurns.on = $0; s.settingsTick += 1 })) {
                Text("Tell speakers apart by voice and mark overlapping talk (on this Mac; a small download the first time)").font(Th.ui(13)).foregroundStyle(Th.fg)
            }.toggleStyle(.checkbox)
                .help("Find who speaks when from the sound alone, on this Mac; a letter is a voice, not a person")
            Picker("Language of the talk", selection: Binding(get: { s.genLanguage }, set: { s.genLanguage = $0 })) {
                ForEach(NativeWords.languages, id: \.id) { Text($0.name).tag($0.id) }
            }.font(Th.ui(13)).frame(maxWidth: 300, alignment: .leading)
                .help("The language spoken in the clip")
            if s.genMondada {
                Toggle(isOn: $b.genNoTalk) { Text("No talk in this clip: describe the conduct only").font(Th.ui(13)).foregroundStyle(Th.fg) }.toggleStyle(.checkbox)
                    .help("For a silent clip, or one with only stray sounds. A clip in which no words are recognised is treated this way anyway.")
                Text("Description of the clip and advice (optional)").font(Th.ui(13)).foregroundStyle(Th.fg).padding(.top, 4)
                TextEditor(text: $b.genAdvice)
                    .help("Advice for the model: who is who, what to watch closely, what to leave out, terms to use")
                    .font(Th.ui(13)).frame(height: 76)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Th.rule))
                    .overlay(alignment: .topLeading) {
                        if s.genAdvice.isEmpty {
                            Text("For example: the woman in blue is GUI, the man filming is COM. Follow her gaze and hands closely. Leave out the people at the next table.")
                                .font(Th.ui(13)).foregroundStyle(Th.mut).padding(.horizontal, 5).padding(.vertical, 1).allowsHitTesting(false)
                        }
                    }
                Text("Kept for this clip, and used by Batch Transcripts too. It goes to \(s.maker.who) with the request.").font(Th.ui(12)).foregroundStyle(Th.mut)
            }
            if s.genMondada, let why = s.makerProblem {
                Text(why).font(Th.ui(13)).foregroundStyle(Th.fg).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The question put when a video without a transcript is opened, or when a new transcript is asked for.
struct GenerateSheet: View {
    @Environment(AppState.self) var s
    @Environment(\.dismiss) var dismiss
    let replacing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(replacing ? "Make a new transcript?" : "No transcript for \(s.videoURL?.lastPathComponent ?? "this video")").font(Th.ui(15, .semibold))
            Text(replacing ? "The present \(s.sidecarName) is kept under the name ending in .previous.txt." : "Do you want to make one? It is saved as \(s.sidecarName) beside the video.")
                .font(Th.ui(13)).fixedSize(horizontal: false, vertical: true)
            GenerateChoice()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(replacing ? "Generate" : "OK") { dismiss(); s.generate() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 520)
    }
}

import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// Batch Transcripts: a transcript for each of a set of clips, one clip after another. Each is saved beside its clip under
// the same name, as for a single clip (clip.mov -> clip.txt). A transcript that is replaced is kept as clip.previous.txt.

@MainActor @Observable final class BatchRun {
    static let shared = BatchRun()

    enum Status: Equatable {
        case waiting, running(String), done, skipped(String), failed(String), stopped
        var finished: Bool { if case .waiting = self { return false }; if case .running = self { return false }; return true }
    }
    struct Item: Identifiable { let id = UUID(); let url: URL; var status: Status = .waiting }

    var items: [Item] = []
    var running = false
    var problem: String? = nil            // why the whole batch stopped, or could not start
    /// On: clips that have a transcript already get a new one. Off: they are left as they are.
    var replace = UserDefaults.standard.bool(forKey: "batchReplace") { didSet { UserDefaults.standard.set(replace, forKey: "batchReplace") } }
    /// On: a Chil file (clip.chil, the video with its transcript and description) is saved beside each clip that has a transcript.
    var chil = UserDefaults.standard.bool(forKey: "batchChil") { didSet { UserDefaults.standard.set(chil, forKey: "batchChil") } }
    /// Saves clip.chil beside the clip; says what went wrong, if anything. A clip already in a Chil file has its edits there.
    static func saveChil(_ clip: URL) -> String? {
        guard ChilFile.package(of: clip) == nil else { return nil }
        do { try ChilFile.make(from: clip, to: clip.deletingPathExtension().appendingPathExtension(ChilFile.ext), link: ChilLinks.keep); return nil }
        catch { return "The Chil file was not saved: \(error.localizedDescription)" }
    }
    var mondada: Bool = (UserDefaults.standard.object(forKey: "genMondada") as? Bool) ?? true { didSet { UserDefaults.standard.set(mondada, forKey: "genMondada") } }
    var language: String = UserDefaults.standard.string(forKey: "genLanguage") ?? NativeWords.defaultLanguage { didSet { UserDefaults.standard.set(language, forKey: "genLanguage") } }

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var buffer = ""
    @ObservationIgnored private var failure: String?
    @ObservationIgnored private var mondadaNow = true     // the kind of transcript this run makes (Words Only can change it at the start)

    static func sidecar(of url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("txt") }
    var waiting: Int { items.filter { $0.status == .waiting }.count }

    /// Adds clips, and the clips in folders (and the folders in them). A clip that is in the list already is not added again.
    func add(_ urls: [URL]) {
        let fm = FileManager.default
        var found: [URL] = []
        func isVideo(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType.map { $0.conforms(to: .movie) } ?? false }
        for u in urls {
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if ChilFile.isChil(u) { let v = ChilFile.video(in: u); if v != u { found.append(v) }; continue }
            if dir.boolValue {
                let e = fm.enumerator(at: u, includingPropertiesForKeys: [.contentTypeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
                var inside: [URL] = []
                while let f = e?.nextObject() as? URL {
                    if ChilFile.isChil(f) { let v = ChilFile.video(in: f); if v != f { inside.append(v) } } else if isVideo(f) { inside.append(f) }
                }
                found += inside.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            } else if isVideo(u) { found.append(u) }
        }
        for f in found.map({ $0.standardizedFileURL }) where !items.contains(where: { $0.url == f }) { items.append(Item(url: f)) }
    }
    /// Changes a clip's description or no-talk setting, here and in its window if it is open.
    func describe(_ clip: URL, _ text: String) {
        ClipNotes.setDescription(text, for: clip)
        for w in AppPrefs.shared.windows where w.videoURL?.standardizedFileURL == clip && w.genAdvice != text { w.genAdvice = text }
        tick += 1
    }
    func setNoTalk(_ clip: URL, _ on: Bool) {
        ClipNotes.setNoTalk(on, for: clip)
        for w in AppPrefs.shared.windows where w.videoURL?.standardizedFileURL == clip && w.genNoTalk != on { w.genNoTalk = on }
        tick += 1
    }
    var tick = 0      // goes up when a clip's notes change, so the rows redraw

    func remove(_ ids: Set<UUID>) { items.removeAll { ids.contains($0.id) && !isRunning($0) } }
    func clearFinished() { items.removeAll { $0.status.finished } }
    private func isRunning(_ i: Item) -> Bool { if case .running = i.status { return true }; return false }

    func start() {
        guard !running, waiting > 0 else { return }
        problem = nil
        mondadaNow = mondada
        if mondada {
            if let why = AppState.makerProblemNow { problem = why; return }
            guard AppState.toolsURLNow != nil else { problem = "The transcript tools are missing from the app. Build it again with make_app.sh."; return }
            switch askSending() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: mondadaNow = false
            default: return
            }
        }
        running = true; stopping = false
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Making transcripts")
        next()
    }

    /// Stops the clip that is being made, and the rest. A transcript already written stays.
    func stop() {
        guard running else { return }
        stopping = true
        task?.cancel()
        if let p = process {
            let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); k.arguments = ["-TERM", "-P", "\(p.processIdentifier)"]
            try? k.run(); k.waitUntilExit()
            p.terminate()
        }
        if process == nil && task == nil { finish() }
    }

    private func finish() {
        running = false; process = nil; task = nil
        if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        NSApplication.shared.requestUserAttention(.informationalRequest)
    }

    private func set(_ id: UUID, _ s: Status) { if let i = items.firstIndex(where: { $0.id == id }) { items[i].status = s } }

    private func next() {
        guard !stopping, let item = items.first(where: { $0.status == .waiting }) else { finish(); return }
        let side = Self.sidecar(of: item.url)
        if !FileManager.default.fileExists(atPath: item.url.path) { set(item.id, .failed("The clip is no longer there.")); next(); return }
        if AppPrefs.shared.windows.contains(where: { $0.videoURL?.standardizedFileURL == item.url && ($0.genRunning || $0.editing != nil) }) {
            set(item.id, .skipped("Its window is making or editing its transcript.")); next(); return
        }
        if !replace, FileManager.default.fileExists(atPath: side.path) {
            let bad = chil ? Self.saveChil(item.url) : nil
            set(item.id, bad.map { .failed($0) } ?? .skipped("It has a transcript already." + (chil && ChilFile.package(of: item.url) == nil ? " Chil file saved." : "")))
            next(); return
        }
        set(item.id, .running("Starting"))
        if mondadaNow { runMondada(item, side) } else { runWords(item, side) }
    }

    /// One clip is finished: say how it went, then go on. A fault of the account or the set-up would be the same for every clip, so it stops the batch.
    private func ended(_ item: Item, ok: Bool, _ why: String?) {
        process = nil; task = nil
        if stopping { set(item.id, .stopped); finish(); return }
        if ok {
            if chil, let bad = Self.saveChil(item.url) { set(item.id, .failed(bad)) } else { set(item.id, .done) }
            for w in AppPrefs.shared.windows where w.videoURL?.standardizedFileURL == item.url && w.editing == nil { w.reloadTranscript() }
        } else {
            let text = why ?? "The transcript was not made."
            set(item.id, .failed(text))
            let l = text.lowercased()
            if ["not signed in", "credit", "api key", "no api key", "python 3 is not", "tools are missing", "was not found on this mac", "not allowed for chil"].contains(where: { l.contains($0) }) {
                problem = "The batch stopped: \(text)"; finish(); return
            }
        }
        next()
    }

    // the talk only, made inside the app
    private func runWords(_ item: Item, _ side: URL) {
        let lang = language
        task = Task {
            var why: String? = nil
            do {
                let asset = AVURLAsset(url: item.url)
                let dur = try await asset.load(.duration).seconds
                var size = CGSize(width: 16, height: 9)
                if let tr = try await asset.loadTracks(withMediaType: .video).first {
                    let r = CGRect(origin: .zero, size: try await tr.load(.naturalSize)).applying(try await tr.load(.preferredTransform))
                    size = CGSize(width: abs(r.width), height: abs(r.height))
                }
                let id = item.id
                let words = try await NativeWords.recognise(video: item.url, language: lang) { t in DispatchQueue.main.async { self.set(id, .running(t)) } }
                try Task.checkCancellation()
                if words.isEmpty { throw WordsError("No words were recognised. Check that the language (\(NativeWords.name(lang))) is right. For a clip without talk, make a Mondada transcript: it describes the conduct.") }
                why = Self.write(NativeWords.sidecar(words: words, videoName: item.url.lastPathComponent, duration: dur, size: size, language: lang), to: side)
            } catch { why = error.localizedDescription }
            await MainActor.run { self.ended(item, ok: why == nil, why) }
        }
    }

    /// Writes the transcript beside the clip; the one that was there is kept as clip.previous.txt.
    static func write(_ text: String, to side: URL) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: side.path) {
            let prev = side.deletingPathExtension().appendingPathExtension("previous.txt")
            try? fm.removeItem(at: prev); try? fm.moveItem(at: side, to: prev)
        }
        do { try text.write(to: side, atomically: true, encoding: .utf8); return nil } catch { return "The transcript file could not be written: \(error.localizedDescription)" }
    }

    // the Mondada transcript, made by Tools/generate.sh as for a single clip
    private func runMondada(_ item: Item, _ side: URL) {
        guard let tools = AppState.toolsURLNow else { ended(item, ok: false, "The transcript tools are missing from the app. Build it again with make_app.sh."); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [tools.appendingPathComponent("generate.sh").path, item.url.path, side.path, "mondada"]
        var env = AppState.makerEnvironmentNow(); env["TV_LANGUAGE"] = language
        env.merge(ClipNotes.environment(item.url)) { $1 }      // this clip's description and no-talk setting
        if AppState.makerNow == .openai, UserDefaults.standard.bool(forKey: "sendSound") { env["TV_SEND_SOUND"] = "1" }
        if let exe = Bundle.main.executablePath { env["TV_APPBIN"] = exe }
        p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        buffer = ""; failure = nil
        let id = item.id
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty, let text = String(data: d, encoding: .utf8) else { return }
            DispatchQueue.main.async { self.feed(text, id) }
        }
        p.terminationHandler = { pr in
            DispatchQueue.main.async {
                pipe.fileHandleForReading.readabilityHandler = nil
                let ok = pr.terminationStatus == 0 && self.failure == nil && FileManager.default.fileExists(atPath: side.path)
                self.ended(item, ok: ok, self.failure ?? (ok ? nil : "The transcript was not made (the tools stopped with code \(pr.terminationStatus))."))
            }
        }
        do { try p.run(); process = p } catch { ended(item, ok: false, "The transcript tools could not be started: \(error.localizedDescription)") }
    }

    private func feed(_ text: String, _ id: UUID) {
        buffer += text
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<nl]).trimmingCharacters(in: .whitespaces)
            buffer = String(buffer[buffer.index(after: nl)...])
            if line.hasPrefix("STEP ") {
                let rest = line.dropFirst(5)
                if let sp = rest.firstIndex(of: " ") { set(id, .running("Step \(rest[..<sp].replacingOccurrences(of: "/", with: " of ")): \(rest[rest.index(after: sp)...])")) }
            } else if line.hasPrefix("FAILED ") {
                var e = String(line.dropFirst(7))
                if e.hasPrefix("NEED_PYTHON ") { e = String(e.dropFirst(12)) }
                failure = e
            }
        }
    }

    /// Asked once for the whole batch, before any frame leaves the Mac.
    private func askSending() -> NSApplication.ModalResponse {
        let m = AppState.makerNow, n = waiting
        let a = NSAlert()
        a.messageText = "Send frames from \(n) \(n == 1 ? "clip" : "clips") to \(m.company)?"
        a.informativeText = "To write each Mondada transcript, still frames from the whole clip and the recognised words are sent to \(m.company)\(m == .cli ? " through the claude tool" : "") (model \(AppState.model(for: m))). \(m == .openai && UserDefaults.standard.bool(forKey: "sendSound") ? "The sound of each clip is sent too, because that is turned on in Settings." : "The sound is not sent.")\n\nPeople can be recognised in the frames. Check that the consent given for every one of these recordings, and your data agreement, allow this.\n\nWords Only makes talk-only transcripts on this Mac and sends nothing."
        a.addButton(withTitle: "Send and Generate"); a.addButton(withTitle: "Words Only"); a.addButton(withTitle: "Cancel")
        return a.runModal()
    }
}

struct BatchWindow: View {
    @Bindable private var b = BatchRun.shared
    @State private var picked = Set<UUID>()
    @State private var dropping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Make a transcript for each clip in the list, one after another. Each is saved beside its clip under the same name, ending in .txt, as for a single clip.")
                .font(Th.ui(13)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            List(selection: $picked) {
                ForEach(b.items) { item in row(item).tag(item.id) }
            }
            .overlay {
                if b.items.isEmpty {
                    Text("Drag clips or folders here, or press Add Clips.").font(Th.ui(13)).foregroundStyle(Th.mut)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(dropping ? Th.acc : Color.clear, lineWidth: 2))
            .dropDestination(for: URL.self) { urls, _ in b.add(urls); return true } isTargeted: { dropping = $0 }
            .onDeleteCommand { b.remove(picked); picked = [] }
            .frame(minHeight: 200)
            notes
            HStack(spacing: 8) {
                Button("Add Clips…") { addPanel() }
                Button("Remove") { b.remove(picked); picked = [] }.disabled(picked.isEmpty)
                Button("Clear Finished") { b.clearFinished() }.disabled(!b.items.contains { $0.status.finished })
                Spacer()
            }
            Divider()
            Toggle("Mondada transcript: speakers, embodied conduct and stills, by \(AppState.makerNow.who)", isOn: $b.mondada).disabled(b.running)
                .help("On: frames and words are sent to the service chosen in Settings, after you agree. Off: the talk only, made on this Mac.")
            Text(b.mondada ? "Each clip takes several minutes. Each clip's description goes with it, and a clip marked No talk, or in which no words are recognised, gets a transcript of its conduct alone." : "The talk only, made on this Mac. Nothing is sent anywhere. Speech recognition and speaker detection are set in a clip's Generate Transcript window.")
                .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            Picker("Language of the talk", selection: $b.language) {
                ForEach(NativeWords.languages, id: \.id) { Text($0.name).tag($0.id) }
            }.frame(maxWidth: 320).disabled(b.running)
            Toggle("Make new transcripts for clips that have one (the old one is kept, ending in .previous.txt)", isOn: $b.replace).disabled(b.running)
            Toggle("Also save a Chil file beside each clip, to send to a collaborator", isOn: $b.chil).disabled(b.running)
                .help("clip.chil holds the video, its transcript and its description in one file. Chil opens it with a double-click and saves edits inside it. It holds the whole recording.")
            if b.chil {
                Toggle("Keep each Chil file and the .txt beside its clip the same", isOn: Binding(get: { ChilLinks.keep }, set: { ChilLinks.keep = $0; b.tick += 1 }))
                    .disabled(b.running).padding(.leading, 20)
                    .help("An edit to either, in Chil or elsewhere, is copied to the other while Chil is open. Off: the Chil file is a copy made once.")
            }
            if let p = b.problem { Text(p).font(Th.ui(13)).foregroundStyle(Th.acc).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            HStack {
                Text(summary).font(Th.ui(12)).foregroundStyle(Th.mut)
                Spacer()
                if b.running { Button("Stop") { b.stop() } }
                Button("Start") { b.start() }.keyboardShortcut(.defaultAction).disabled(b.running || b.waiting == 0)
            }
        }
        .padding(20).frame(minWidth: 560, minHeight: 480)
    }

    /// The description and no-talk setting of the clip that is selected.
    @ViewBuilder var notes: some View {
        let _ = b.tick
        let one = picked.count == 1 ? b.items.first { picked.contains($0.id) } : nil
        VStack(alignment: .leading, spacing: 6) {
            if let item = one {
                HStack {
                    Text("Description of \(item.url.lastPathComponent)").font(Th.ui(13, .semibold))
                    Spacer()
                    Toggle("No talk in this clip: describe the conduct only", isOn: Binding(get: { ClipNotes.noTalk(item.url) }, set: { b.setNoTalk(item.url, $0) }))
                        .toggleStyle(.checkbox).font(Th.ui(12)).disabled(isRunning(item))
                        .help("For a silent clip, or one with only stray sounds. A clip in which no words are recognised is treated this way anyway.")
                }
                TextEditor(text: Binding(get: { ClipNotes.description(item.url) }, set: { b.describe(item.url, $0) }))
                    .font(Th.ui(13)).frame(height: 70).disabled(isRunning(item))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Th.rule))
                    .overlay(alignment: .topLeading) {
                        if ClipNotes.description(item.url).isEmpty {
                            Text("Who is who, the setting and the activity, what to watch closely, what to leave out. For example: the nurse (NUR) helps the patient (PAT) out of bed; follow their hands.")
                                .font(Th.ui(13)).foregroundStyle(Th.mut).padding(.horizontal, 5).padding(.vertical, 1).allowsHitTesting(false)
                        }
                    }
                Text("Kept for this clip, and shown in its own window too. It is sent only with a Mondada transcript.").font(Th.ui(11.5)).foregroundStyle(Th.mut)
            } else {
                Text(b.items.isEmpty ? "" : "Select a clip to describe it. A description helps with who is who and what to watch, and matters most for clips without talk.")
                    .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    func isRunning(_ i: BatchRun.Item) -> Bool { if case .running = i.status { return true }; return false }

    var summary: String {
        let done = b.items.filter { $0.status == .done }.count, left = b.waiting
        return b.items.isEmpty ? "" : "\(done) made, \(left) waiting, \(b.items.count) in all"
    }

    @ViewBuilder func row(_ item: BatchRun.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon(item.status).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.url.lastPathComponent).font(Th.ui(13)).lineLimit(1)
                Text(item.url.deletingLastPathComponent().path).font(Th.ui(11)).foregroundStyle(Th.mut).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            let _ = b.tick
            if ClipNotes.noTalk(item.url) { Text("no talk").font(Th.ui(11)).foregroundStyle(Th.mut).padding(.horizontal, 4).overlay(Capsule().stroke(Th.rule)) }
            if !ClipNotes.description(item.url).isEmpty { Image(systemName: "text.bubble").foregroundStyle(Th.mut).help(ClipNotes.description(item.url)) }
            Text(text(item)).font(Th.ui(12)).foregroundStyle(Th.mut).lineLimit(2).multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing)
            if item.status == .done { Button("Open") { AppPrefs.shared.open(item.url) }.buttonStyle(.link).font(Th.ui(12)) }
        }
        .help(text(item))
    }
    @ViewBuilder func icon(_ s: BatchRun.Status) -> some View {
        switch s {
        case .waiting: Image(systemName: "circle").foregroundStyle(Th.mut)
        case .running: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped: Image(systemName: "arrow.right.circle").foregroundStyle(Th.mut)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Th.acc)
        case .stopped: Image(systemName: "stop.circle").foregroundStyle(Th.mut)
        }
    }
    func text(_ item: BatchRun.Item) -> String {
        switch item.status {
        case .waiting: return "Waiting"
        case .running(let t): return t
        case .done: return "Saved as " + BatchRun.sidecar(of: item.url).lastPathComponent + (b.chil && ChilFile.package(of: item.url) == nil ? " and " + item.url.deletingPathExtension().lastPathComponent + ".chil" : "")
        case .skipped(let t): return "Left as it was. " + t
        case .failed(let t): return "Not made. " + t
        case .stopped: return "Stopped"
        }
    }
    func addPanel() {
        let p = NSOpenPanel()
        p.title = "Add Clips"; p.prompt = "Add"; p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.allowedContentTypes = [.movie]
        p.message = "Choose clips, or folders of clips."
        if p.runModal() == .OK { b.add(p.urls) }
    }
}

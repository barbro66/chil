import SwiftUI
import AppKit
import Security

/// Who writes the Mondada part of a transcript: the claude tool with its own sign-in, or a service reached with an API key.
enum Maker: String, CaseIterable, Identifiable {
    case cli, anthropic, openai
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cli: return "Claude sign-in on this Mac (the claude tool)"
        case .anthropic: return "Anthropic API key"
        case .openai: return "OpenAI API key"
        }
    }
    var defaultModel: String {
        switch self {
        case .cli, .anthropic: return "claude-opus-5-5"
        case .openai: return "gpt-6.3-astra"
        }
    }
    /// The name used in the progress texts.
    var who: String { self == .openai ? "The model" : "Claude" }
    var company: String { self == .openai ? "OpenAI" : "Anthropic" }
    var modelsURL: URL { URL(string: self == .openai ? "https://api.openai.com/v1/models" : "https://api.anthropic.com/v1/models?limit=1000")! }
    var keysPage: String { self == .openai ? "platform.openai.com" : "platform.claude.com" }
}

/// API keys are kept in the login keychain, never in the settings file.
enum KeyStore {
    static let service = "dk.ku.di.transcriptviewer.apikey"
    static func base(_ m: Maker) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: m.rawValue] }
    static func get(_ m: Maker) -> String? {
        var q = base(m); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult static func set(_ m: Maker, _ key: String) -> Bool {
        SecItemDelete(base(m) as CFDictionary)
        var q = base(m); q[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func remove(_ m: Maker) { SecItemDelete(base(m) as CFDictionary) }
    /// True when a key is stored. Does not read the key itself, so the keychain does not ask for leave.
    static func has(_ m: Maker) -> Bool {
        var q = base(m); q[kSecMatchLimit as String] = kSecMatchLimitOne; q[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }
}

extension AppState {
    var maker: Maker { Self.makerNow }
    static var makerNow: Maker { Maker(rawValue: UserDefaults.standard.string(forKey: "maker") ?? "") ?? .cli }
    static func model(for m: Maker) -> String {
        let v = (UserDefaults.standard.string(forKey: "model.\(m.rawValue)") ?? "").trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? m.defaultModel : v
    }
    func model(for m: Maker) -> String { AppState.model(for: m) }
    var claudeToolFound: Bool { ClaudeTool.path != nil }
    /// What stops a Mondada transcript being made with the present settings; nil when nothing does.
    var makerProblem: String? { Self.makerProblemNow }
    static var makerProblemNow: String? {
        let maker = makerNow
        switch maker {
        case .cli: return ClaudeTool.path != nil ? nil : "The Claude tool is not on this Mac. Set it up in Settings (⌘,), enter an API key there, or make the talk only."
        case .anthropic, .openai: return KeyStore.has(maker) ? nil : "No \(maker.company) API key is saved. Enter one in Settings (⌘,)."
        }
    }
    /// Settings handed to generate.sh. The key goes in the environment of that one process only.
    func makerEnvironment() -> [String: String] { Self.makerEnvironmentNow() }
    static func makerEnvironmentNow() -> [String: String] {
        var e = ProcessInfo.processInfo.environment
        let m = makerNow
        e["TV_PROVIDER"] = m.rawValue
        if m != .cli || UserDefaults.standard.string(forKey: "model.cli") != nil { e["TV_MODEL"] = model(for: m) }
        if m != .cli, let k = KeyStore.get(m) { e["TV_API_KEY"] = k }
        return e
    }
}

struct SettingsView: View {
    @Bindable private var app = AppPrefs.shared
    @AppStorage("maker") private var makerRaw = Maker.cli.rawValue
    @AppStorage("model.anthropic") private var modelAnthropic = ""
    @AppStorage("model.openai") private var modelOpenAI = ""
    @State private var entry = ""
    @State private var saved = false
    @State private var status = ""
    @State private var checking = false
    @AppStorage("sendSound") private var sendSound = false
    @State private var toolFound = ClaudeTool.path != nil
    @State private var toolStatus = ""
    @State private var signedIn = false
    @State private var busy = false
    private var maker: Maker { Maker(rawValue: makerRaw) ?? .cli }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keys").font(.headline)
            Toggle("Use J, K and L to move through the video", isOn: $app.jklKeys)
            Text("J plays backwards, K pauses and L plays forwards. Press J or L again to go faster. The loop key is then Shift+L instead of L.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Mondada transcript").font(.headline)
            Text("The words come from speech recognition on this Mac. Speakers, embodied conduct and stills are written by a language model. Choose how the app reaches one.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Made with", selection: $makerRaw) {
                ForEach(Maker.allCases) { Text($0.label).tag($0.rawValue) }
            }.pickerStyle(.radioGroup).labelsHidden()

            if maker == .cli {
                Divider()
                Text(toolFound ? (toolStatus.isEmpty ? "Checking the sign-in" : toolStatus) : "Anthropic's Claude Code tool is not on this Mac. Chil can install it, and you then sign in with your own Claude plan on Anthropic's page. The free plan does not include it.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack(spacing: 8) {
                    if !toolFound { Button("Install the Claude Tool…") { install() }.disabled(busy) }
                    else {
                        Button(signedIn ? "Sign In Again…" : "Sign In…") { signIn() }.disabled(busy)
                        Button("Check Again") { refreshTool() }.disabled(busy)
                    }
                    if busy { ProgressView().controlSize(.small) }
                }
                Text("Sign-in happens in your browser, on Anthropic's own page. Chil never sees your password. When a transcript is made, frames from the video and the recognised words are sent to Anthropic.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                HStack {
                    SecureField(saved ? "A key is saved. Type a new one to replace it." : "\(maker.company) API key", text: $entry)
                        .textFieldStyle(.roundedBorder)
                    Button("Save") { save() }.disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                HStack {
                    Text("Model").frame(width: 44, alignment: .leading)
                    TextField(maker.defaultModel, text: maker == .openai ? $modelOpenAI : $modelAnthropic).textFieldStyle(.roundedBorder)
                }
                HStack(spacing: 8) {
                    Button("Check Key") { check() }.disabled(!saved || checking)
                    Button("Remove Key") { KeyStore.remove(maker); saved = false; status = "The key was removed." }.disabled(!saved)
                    if checking { ProgressView().controlSize(.small) }
                }
                if maker == .openai {
                    Toggle("Send the sound of the clip too, so the model can listen", isOn: $sendSound)
                }
                if !status.isEmpty { Text(status).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                Text("The key is kept in your keychain. You get one at \(maker.keysPage) and pay \(maker.company) for what you use. When a transcript is made, frames from the video and the recognised words are sent to \(maker.company).")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20).frame(width: 500)
        .onAppear { refresh() }
        .onChange(of: makerRaw) { _, _ in refresh() }
    }

    private func refresh() { entry = ""; status = ""; saved = maker != .cli && KeyStore.has(maker); if maker == .cli { refreshTool() } }

    private func refreshTool() {
        toolFound = ClaudeTool.path != nil
        guard toolFound else { toolStatus = ""; signedIn = false; return }
        Task {
            let (ok, text) = await ClaudeTool.status()
            await MainActor.run { signedIn = ok; toolStatus = ok ? "The Claude tool is signed in.\n" + text : "The Claude tool is installed but not signed in." }
        }
    }

    private func install() {
        let a = NSAlert()
        a.messageText = "Install Anthropic's Claude Code tool?"
        a.informativeText = "Chil downloads it from claude.ai with Anthropic's own installer and puts it in your home folder (.local/bin). It is Anthropic's program, under Anthropic's terms, and it keeps itself up to date."
        a.addButton(withTitle: "Install"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        busy = true; toolStatus = "Installing. This can take a minute."
        Task {
            let (ok, text) = await ClaudeTool.install()
            await MainActor.run { busy = false; toolFound = ClaudeTool.path != nil; if ok && toolFound { refreshTool() } else { toolStatus = "The tool was not installed. " + text } }
        }
    }

    private func signIn() {
        busy = true; toolStatus = "Your browser opens Anthropic's sign-in page. Finish there, then come back."
        Task {
            let ok = await ClaudeTool.login()
            await MainActor.run { busy = false; if ok { refreshTool() } else { signedIn = false; toolStatus = "The sign-in was not finished. Press Sign In to try again." } }
        }
    }

    private func save() {
        let k = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        if KeyStore.set(maker, k) { entry = ""; saved = true; status = "The key was saved."; check() } else { status = "The key could not be saved in the keychain." }
    }

    /// Asks the service for its list of models: this costs nothing and shows whether the key and the model name are good.
    private func check() {
        let m = maker
        guard let key = KeyStore.get(m) else { status = "The key could not be read from the keychain."; return }
        let wanted = AppState.model(for: m)
        var req = URLRequest(url: m.modelsURL); req.timeoutInterval = 20
        if m == .openai { req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        else { req.setValue(key, forHTTPHeaderField: "x-api-key"); req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        checking = true; status = ""
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var text: String
            if let err { text = "\(m.company) could not be reached: \(err.localizedDescription)" }
            else if code == 200 {
                let ids = ((try? JSONSerialization.jsonObject(with: data ?? Data())) as? [String: Any])?["data"] as? [[String: Any]] ?? []
                let names = ids.compactMap { $0["id"] as? String }
                text = names.isEmpty || names.contains(wanted) || names.contains(where: { $0.hasPrefix(wanted) })
                    ? "\(m.company) accepted the key. The model \(wanted) is available."
                    : "\(m.company) accepted the key, but the model \(wanted) is not in its list. Check the model name."
            }
            else if code == 401 || code == 403 { text = "\(m.company) did not accept the key (\(code))." }
            else { text = "\(m.company) answered with code \(code)." }
            DispatchQueue.main.async { if maker == m { status = text }; checking = false }
        }.resume()
    }
}

/// Anthropic's own command line program, unmodified. Chil only starts it: the installer, the sign-in and the stored login are Anthropic's.
enum ClaudeTool {
    static var path: String? {
        let fm = FileManager.default
        return [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", NSHomeDirectory() + "/.claude/local/claude"].first { fm.isExecutableFile(atPath: $0) }
    }
    static func launch(_ exe: String, _ args: [String]) -> (Process, Pipe)? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NSHomeDirectory() + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        p.environment = env
        let out = Pipe(); p.standardOutput = out; p.standardError = out; p.standardInput = Pipe()
        do { try p.run() } catch { return nil }
        return (p, out)
    }
    static func run(_ exe: String, _ args: [String]) async -> (Int32, String) {
        await withCheckedContinuation { c in
            DispatchQueue.global().async {
                guard let (p, out) = launch(exe, args) else { c.resume(returning: (-1, "It could not be started.")); return }
                let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                c.resume(returning: (p.terminationStatus, String(data: d, encoding: .utf8) ?? ""))
            }
        }
    }
    /// Whether the tool is signed in, and what it says about the account.
    static func status() async -> (Bool, String) {
        guard let exe = path else { return (false, "") }
        let (code, text) = await run(exe, ["auth", "status", "--text"])
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        return (code == 0 && !t.isEmpty && !lower.contains("not logged in") && !lower.contains("not signed in"), String(t.prefix(300)))
    }
    static func install() async -> (Bool, String) {
        let (code, text) = await run("/bin/bash", ["-c", "curl -fsSL https://claude.ai/install.sh | bash"])
        return (code == 0, String(text.suffix(300)))
    }
    /// Starts the tool's own sign-in, which opens the browser, and waits until the tool reports a login (up to five minutes).
    static func login() async -> Bool {
        guard let exe = path, let (p, _) = launch(exe, ["auth", "login", "--claudeai"]) else { return false }
        let started = Date()
        while p.isRunning, Date().timeIntervalSince(started) < 300 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
        if p.isRunning { p.terminate() }
        return await status().0
    }
}

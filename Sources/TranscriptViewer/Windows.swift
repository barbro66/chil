import SwiftUI
import AppKit

/// What belongs to the app rather than to one window: the recent files, the J K L setting, and the open viewer windows.
/// Each viewer window has its own AppState (its clip, player, transcript, sharing and transcript making).
@MainActor @Observable final class AppPrefs {
    static let shared = AppPrefs()
    var recents: [String] = (UserDefaults.standard.stringArray(forKey: "recentVideos") ?? []) { didSet { UserDefaults.standard.set(recents, forKey: "recentVideos") } }   // videos opened lately, newest first
    /// On: J plays backwards, K pauses and L plays forwards, as in video editors, and Shift+L loops (Settings). Off: L loops.
    var jklKeys: Bool = UserDefaults.standard.object(forKey: "jklKeys") as? Bool ?? true { didSet { UserDefaults.standard.set(jklKeys, forKey: "jklKeys") } }

    /// The state of every open viewer window, oldest first.
    @ObservationIgnored private let live = NSHashTable<AppState>.weakObjects()
    var windows: [AppState] { live.allObjects }
    func add(_ s: AppState) { live.add(s) }
    func remove(_ s: AppState) { live.remove(s) }

    /// Opens a new viewer window for a clip; set by the first window, which has SwiftUI's openWindow.
    @ObservationIgnored var newWindow: ((URL) -> Void)?
    /// Clips asked for before any window could open them (at launch, from the Finder).
    @ObservationIgnored var pending: [URL] = []

    func remember(_ url: URL) { recents = ([url.path] + recents.filter { $0 != url.path }).prefix(12).map { $0 } }

    /// Opens a clip: brings forward the window that already has it, uses an empty window, or opens a new one.
    func open(_ url: URL, preferring here: AppState? = nil) {
        let u = ChilFile.video(in: url.standardizedFileURL).standardizedFileURL
        if let w = windows.first(where: { $0.videoURL?.standardizedFileURL == u }) { w.window?.makeKeyAndOrderFront(nil); return }
        if let h = here, h.videoURL == nil { h.open(u); return }
        if let e = windows.first(where: { $0.videoURL == nil && !$0.opening }) { e.open(u); e.window?.makeKeyAndOrderFront(nil); return }
        if let n = newWindow { n(u); return }
        // no viewer window has appeared yet (the app was started by opening this file): ask for one through File > New Window;
        // it takes the pending clip as it appears
        pending.append(u)
        askForWindow(tries: 12)
    }

    /// Opens an empty viewer window through File > New Window, which then takes the pending clips. At launch the menu
    /// may not be built yet, so this tries again a few times, until a window has appeared.
    private func askForWindow(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard self.windows.isEmpty, !self.pending.isEmpty else { return }
            for top in NSApp.mainMenu?.items ?? [] {
                if let m = top.submenu, let i = m.items.firstIndex(where: { $0.title == "New Window" }) { m.performActionForItem(at: i); break }
            }
            if tries > 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if self.windows.isEmpty { self.askForWindow(tries: tries - 1) } }
            }
        }
    }

    /// Two soundtracks at once are rarely wanted: when one window plays, the others pause.
    func playing(_ s: AppState) { for w in windows where w !== s && w.player.rate != 0 { w.player.pause() } }
}

/// One viewer window. The URL is the window's value, so SwiftUI brings an existing window forward rather than opening the same clip twice.
struct ViewerWindow: View {
    @Binding var url: URL?
    // the window creates this state and owns it; private, so that SwiftUI makes it only once
    @State private var state = AppState()
    @Environment(\.openWindow) private var openWindow
    @State private var showKeys = false
    var body: some View {
        ContentView()
            .environment(state)
            .environment(state.playClock)
            .environment(state.slowClock)
            .environment(state.filmTick)
            .frame(minWidth: 960, minHeight: 640)
            .navigationTitle(state.windowTitle)
            .toolbar { if state.videoURL != nil { ViewerToolbar(s: state, showKeys: $showKeys) } }
            .background(WindowReader { w in
                state.window = w
                // windows are not brought back at the next launch (a crash or a forced quit would otherwise reopen them all, empty)
                w?.isRestorable = false
            })
            .focusedSceneValue(\.chilState, state)
            .onAppear {
                state.start()
                AppPrefs.shared.add(state)
                // at most one empty window: a later empty one (New Window, or one brought back from before) closes and the earlier one comes forward
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    guard url == nil, state.videoURL == nil, !state.opening, AppPrefs.shared.pending.isEmpty else { return }
                    let all = AppPrefs.shared.windows
                    guard let me = all.firstIndex(where: { $0 === state }),
                          let other = all[..<me].first(where: { $0.videoURL == nil && !$0.opening }) else { return }
                    state.window?.close()
                    other.window?.makeKeyAndOrderFront(nil)
                }
                if AppPrefs.shared.newWindow == nil { AppPrefs.shared.newWindow = { openWindow(value: $0) } }
                NSApplication.shared.activate(ignoringOtherApps: true)
                if let u = url { state.open(u) }
                else if !AppPrefs.shared.pending.isEmpty {
                    let p = AppPrefs.shared.pending; AppPrefs.shared.pending = []
                    state.open(p[0]); p.dropFirst().forEach { openWindow(value: $0) }
                } else if AppPrefs.shared.windows.count == 1,
                          let p = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }) {
                    // a video path given on the command line is opened at launch
                    state.open(URL(fileURLWithPath: p))
                }
            }
            .onChange(of: state.videoURL) { _, v in if let v, url != v { url = v } }
            .onDisappear { state.close(); AppPrefs.shared.remove(state) }
    }
}

/// Tells the state which NSWindow it is in, so that its key handling answers only for that window.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { Probe(found) }
    // the closure from the first drawing can point at a state SwiftUI later replaces, so take the current one each time,
    // and tell it the window again once there is one
    func updateNSView(_ v: NSView, context: Context) {
        guard let p = v as? Probe else { return }
        p.found = found
        if let w = p.window { DispatchQueue.main.async { p.found(w) } }
    }
    final class Probe: NSView {
        var found: (NSWindow?) -> Void
        init(_ f: @escaping (NSWindow?) -> Void) { found = f; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); let w = window; DispatchQueue.main.async { self.found(w) } }
    }
}

/// The state of the viewer window in front, for the menus.
struct ChilStateKey: FocusedValueKey { typealias Value = AppState }
extension FocusedValues {
    var chilState: AppState? {
        get { self[ChilStateKey.self] }
        set { self[ChilStateKey.self] = newValue }
    }
}

/// Files opened from the Finder or with `open`: each goes to its own window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the last window quits Chil, as with a single-window app.
    func applicationDidFinishLaunching(_ n: Notification) { ChilLinks.shared.start() }
    /// Chil quits: the notes saying who has a transcript open go.
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { for w in AppPrefs.shared.windows { w.sharedClosed() } } }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func application(_ app: NSApplication, open urls: [URL]) {
        for u in urls where u.isFileURL { AppPrefs.shared.open(u) }
    }
}

/// One recognition at a time: the speech and speaker models are loaded once and shared by all windows.
actor RecognitionQueue {
    static let shared = RecognitionQueue()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var isBusy: Bool { busy }
    func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}


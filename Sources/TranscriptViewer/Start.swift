import SwiftUI
import AVFoundation
import AppKit

/// What a window shows before a clip is open: a place to drop or open a video, and the recent clips.
/// The viewer itself (video, controls, timelines, transcript) appears only once there is a clip to work on.
struct StartView: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var prefs = AppPrefs.shared
    @State private var dropping = false
    var recent: [String] { prefs.recents.filter { FileManager.default.fileExists(atPath: $0) } }
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chil").font(Th.ui(30, .semibold)).foregroundStyle(Th.fg)
                    Text("Video with a conversation analysis transcript").font(Th.ui(15)).foregroundStyle(Th.mut)
                }
                // the drop area: the whole window takes a dropped file too
                VStack(spacing: 12) {
                    Image(systemName: "film").font(.system(size: 30, weight: .light)).foregroundStyle(Th.mut)
                    Text("Drop a video here").font(Th.ui(16, .medium)).foregroundStyle(Th.fg)
                    Text("Its transcript is the .txt file of the same name beside it. If there is none, Chil offers to make one.")
                        .font(Th.ui(13)).foregroundStyle(Th.mut).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button("Open Video…") { openPanel(s) }.controlSize(.large).buttonStyle(.borderedProminent).tint(Th.acc).padding(.top, 4)
                        .help("Choose a video file (Command-O)")
                }
                .padding(.vertical, 34).padding(.horizontal, 24).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(dropping ? Th.cur : Th.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dropping ? Th.acc : Th.rule, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Recent").font(Th.ui(13, .semibold)).foregroundStyle(Th.mut)
                            Spacer()
                            Button("Clear") { prefs.recents = [] }.buttonStyle(.plain).font(Th.ui(12)).foregroundStyle(Th.mut)
                                .help("Empty the list of recent clips (the files stay where they are)")
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(recent.prefix(10).enumerated()), id: \.element) { k, p in
                                if k > 0 { Divider().padding(.leading, 104) }
                                RecentRow(path: p, among: prefs.recents)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10).fill(Th.bg))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Th.rule))
                    }
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 40).padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .background(Th.bg)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { AppPrefs.shared.open(url, preferring: s) } }
            }
            return true
        }
    }
}

/// One recent clip: a still, its name and folder, its length, and what transcript it has.
struct RecentRow: View {
    @EnvironmentObject var s: AppState
    let path: String
    let among: [String]
    @State private var info: RecentInfo? = nil
    @State private var hover = false
    var url: URL { URL(fileURLWithPath: path) }
    var body: some View {
        Button { AppPrefs.shared.open(url, preferring: s) } label: {
            HStack(spacing: 14) {
                ZStack {
                    Rectangle().fill(Color.black)
                    if let im = info?.still { Image(nsImage: im).resizable().aspectRatio(contentMode: .fill) }
                    else { Image(systemName: "film").foregroundStyle(.white.opacity(0.5)) }
                }
                .frame(width: 76, height: 44).clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 3) {
                    Text(recentLabel(path, among: among)).font(Th.ui(14, .medium)).foregroundStyle(Th.fg).lineLimit(1).truncationMode(.middle)
                    Text(folder).font(Th.ui(12)).foregroundStyle(Th.mut).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(info?.length ?? " ").font(Th.ui(12).monospacedDigit()).foregroundStyle(Th.mut)
                    Text(info?.transcript ?? " ").font(Th.ui(12)).foregroundStyle(info?.hasTranscript == true ? Th.fg : Th.mut)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(hover ? Th.cur : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open \((path as NSString).abbreviatingWithTildeInPath). Right-click for Show in Finder.")
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Recent") { AppPrefs.shared.recents.removeAll { $0 == path } }
        }
        .task(id: path) { info = await RecentInfo.load(url) }
    }
    var folder: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

/// What the start screen shows about a recent clip; worked out once per clip and kept while the app runs.
struct RecentInfo {
    var still: NSImage?
    var length: String
    var transcript: String
    var hasTranscript: Bool
    @MainActor private static var cache: [String: RecentInfo] = [:]

    @MainActor static func load(_ url: URL) async -> RecentInfo {
        if let c = cache[url.path] { return c }
        let asset = AVURLAsset(url: url)
        let secs = (try? await asset.load(.duration).seconds) ?? 0
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 200, height: 120)
        let at = CMTime(seconds: min(1, max(0, secs / 2)), preferredTimescale: 600)
        let cg = try? await gen.image(at: at).image
        let side = url.deletingPathExtension().appendingPathExtension("txt")
        var kind = "No transcript", has = false
        if let text = try? String(contentsOf: side, encoding: .utf8) {
            has = true
            // a Mondada transcript has conduct tiers (lower-case participant lines) or stills
            let mondada = text.contains("#fig") || text.range(of: #"(?m)^\s*[0-9:.]*\s*[0-9]*\s+[a-z]{2,4}\s{2,}\S"#, options: .regularExpression) != nil
            kind = mondada ? "Mondada transcript" : "Talk transcript"
        }
        let m = Int(secs) / 60, sec = Int(secs) % 60
        let r = RecentInfo(still: cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) },
                           length: secs > 0 ? String(format: "%d:%02d", m, sec) : "",
                           transcript: kind, hasTranscript: has)
        cache[url.path] = r
        return r
    }
}

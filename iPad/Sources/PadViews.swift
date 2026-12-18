import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@main
struct ChilPadApp: App {
    private let s = PadState.shared
    var body: some Scene {
        WindowGroup {
            Group {
                if s.videoURL == nil { FolderView() } else { ViewerView() }
            }
            .environment(s)
            .environment(s.clock)      // the play position, watched only by the views that show it
            .tint(Th.acc)
        }
        .commands {
            // in the iPad's menu bar (swipe down from the top, or hold Command with a keyboard)
            CommandGroup(replacing: .printItem) {
                Button("Export Transcript as PDF…") { s.showExport = true }
                    .keyboardShortcut("p", modifiers: [.command])
                    .disabled(s.videoURL == nil || s.transcript.lines.isEmpty)
            }
        }
    }
}

// MARK: the clips in the chosen folder

struct FolderView: View {
    @Environment(PadState.self) var s
    @State private var picking = false
    var body: some View {
        NavigationStack {
            List {
                if s.folder == nil {
                    Section {
                        Text("Chil shows a video beside its conversation analysis transcript. The transcript of clip.mov is clip.txt in the same folder.")
                        Text("Choose the folder that holds your clips. Chil can then read the transcripts and save your changes to them.")
                    }
                } else {
                    Section(s.folder?.lastPathComponent ?? "") {
                        if s.videos.isEmpty { Text("No videos in this folder.").foregroundStyle(Th.mut) }
                        ForEach(s.videos, id: \.self) { v in
                            Button { s.open(v) } label: {
                                HStack {
                                    Image(systemName: "film").foregroundStyle(Th.mut)
                                    Text(v.deletingPathExtension().lastPathComponent).foregroundStyle(Th.fg)
                                    Spacer()
                                    Text(s.hasTranscript(v) ? "transcript" : "no transcript").font(Th.ui(13)).foregroundStyle(Th.mut)
                                }
                            }
                        }
                    }
                }
                if let m = s.message { Text(m).foregroundStyle(Th.acc) }
            }
            .navigationTitle("Chil")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button(s.folder == nil ? "Choose Folder" : "Change Folder") { picking = true } }
                if s.folder != nil { ToolbarItem(placement: .secondaryAction) { Button("Refresh") { s.listVideos() } } }
            }
            .refreshable { s.listVideos() }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { s.useFolder(u) } }
        }
    }
}

// MARK: the viewer

struct ViewerView: View {
    @Environment(PadState.self) var s
    @State private var dragStart: CGFloat? = nil
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        @Bindable var b = s
        NavigationStack {
            GeometryReader { g in
                let wide = g.size.width > g.size.height
                if wide {
                    HStack(spacing: 0) {
                        left.frame(width: g.size.width * s.split)
                        divider(vertical: true, total: g.size.width)
                        TranscriptView()
                    }
                } else {
                    VStack(spacing: 0) {
                        left.frame(height: g.size.height * s.split)
                        divider(vertical: false, total: g.size.height)
                        TranscriptView()
                    }
                }
            }
            .background(Th.bg)
            .navigationTitle(s.videoURL?.deletingPathExtension().lastPathComponent ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button { s.close() } label: { Label("Clips", systemImage: "chevron.left") } }
                if width == .compact {
                    // a phone, or the folded iPhone Duo: everything in one menu, as there is no menu bar
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Section("Video Size") { sizeButtons }
                            Toggle("Mondada", isOn: $b.showMondada)
                            Toggle("Stills", isOn: $b.showStills)
                            Toggle("Large Stills", isOn: $b.largeStills).disabled(!s.showStills)
                            Button { s.showShare = true } label: { Label("Share Session…", systemImage: "person.2.fill") }
                                .disabled(s.transcript.lines.isEmpty)
                            Button { s.showExport = true } label: { Label("Export Transcript as PDF…", systemImage: "doc.richtext") }
                                .disabled(s.transcript.lines.isEmpty)
                        } label: { Label("More", systemImage: "ellipsis.circle").foregroundStyle(s.server != nil ? Th.acc : Th.fg) }
                    }
                } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("Standard Video") { withAnimation { s.split = 0.45 } }
                        Button("Large Video") { withAnimation { s.split = 0.72 } }
                        Button("Video Only") { withAnimation { s.split = 0.97 } }
                    } label: { Label("Video Size", systemImage: "rectangle.split.2x1") }
                    // the Mondada icon echoes a conduct line: a mark, then the arrow of a movement that goes on
                    Button { s.showMondada.toggle() } label: { OnOff(title: "Mondada", text: "*-->", on: s.showMondada) }
                    // stills: off, then small, then large, then off again
                    Button {
                        if !s.showStills { s.showStills = true; s.largeStills = false }
                        else if !s.largeStills { s.largeStills = true }
                        else { s.showStills = false; s.largeStills = false }
                    } label: {
                        OnOff(title: s.largeStills && s.showStills ? "Large Stills" : "Stills",
                              image: s.showStills && s.largeStills ? "photo.fill.on.rectangle.fill" : "photo", on: s.showStills)
                    }
                    Button { s.showShare = true } label: { Label("Share", systemImage: "person.2.fill").foregroundStyle(s.server != nil ? Th.acc : Th.fg) }
                        .disabled(s.transcript.lines.isEmpty)
                }
                }
            }
            .sheet(isPresented: Binding(get: { s.editing != nil }, set: { if !$0 { s.editing = nil } })) { EditSheet() }
            .sheet(isPresented: $b.showShare) { ShareSheet() }
            .fullScreenCover(isPresented: $b.showExport) { ExportSheet() }
            .background(KeyCommands())
        }
    }
    @ViewBuilder var sizeButtons: some View {
        Button("Standard Video") { withAnimation { s.split = 0.45 } }
        Button("Large Video") { withAnimation { s.split = 0.72 } }
        Button("Video Only") { withAnimation { s.split = 0.97 } }
    }
    /// The line between video and transcript: drag it to size the video.
    func divider(vertical: Bool, total: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Th.rule).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            Capsule().fill(Th.mut.opacity(0.6)).frame(width: vertical ? 5 : 44, height: vertical ? 44 : 5)
        }
        .frame(width: vertical ? 22 : nil, height: vertical ? nil : 22)
        .contentShape(Rectangle())
        .gesture(DragGesture(coordinateSpace: .global)
            .onChanged { v in
                if dragStart == nil { dragStart = s.split }
                let d = (vertical ? v.translation.width : v.translation.height) / max(1, total)
                s.split = min(0.97, max(0.2, (dragStart ?? s.split) + d))
            }
            .onEnded { _ in dragStart = nil })
    }
    var left: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VideoBox()
                OverviewBar().frame(height: 44)
                Controls()
                StripView().frame(height: 30 + (s.wave.isEmpty ? 0 : 40) + CGFloat(talkTracks(s).count) * 26)
                NowLine()
                if let m = s.message { Text(m).font(Th.ui(14)).foregroundStyle(Th.mut) }
                Text("Tap a line to play from it; double-tap to edit it. Tap or drag the bar under the video to move through the whole recording. Drag the line beside the video to size it; pinch the video to zoom and drag to move around. Double-tap a still to zoom on it. With a keyboard: Space plays, arrows move 1 s (Shift 5 s), up and down go by line, comma and full stop by frame, J plays backwards, K pauses and L plays forwards (again goes faster), Shift-L loops, B goes back, I and O mark, X clears, M mutes, C subtitles.")
                    .font(Th.ui(13)).foregroundStyle(Th.mut)
            }.padding(12)
        }
    }
}

@MainActor func talkTracks(_ s: PadState) -> [Track] { s.showMondada ? s.transcript.tracks : s.transcript.tracks.filter { $0.kind == "t" } }

/// Hidden buttons that carry the keyboard shortcuts.
struct KeyCommands: View {
    @Environment(PadState.self) var s
    var body: some View {
        ZStack {
            Button("") { s.toggle() }.keyboardShortcut(.space, modifiers: [])
            Button("") { s.step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { s.step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { s.step(-5) }.keyboardShortcut(.leftArrow, modifiers: [.shift])
            Button("") { s.step(5) }.keyboardShortcut(.rightArrow, modifiers: [.shift])
            Button("") { s.seekLine(max(0, (s.current ?? 0) - 1)) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { s.seekLine((s.current ?? -1) + 1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { s.frame(-1) }.keyboardShortcut(",", modifiers: [])
            Button("") { s.frame(1) }.keyboardShortcut(".", modifiers: [])
            Button("") { s.back() }.keyboardShortcut("b", modifiers: [])
            Button("") { s.loopPart() }.keyboardShortcut("l", modifiers: [.shift])
            Button("") { s.shuttle(forward: true) }.keyboardShortcut("l", modifiers: [])
            Button("") { s.markIn() }.keyboardShortcut("i", modifiers: [])
            Button("") { s.markOut() }.keyboardShortcut("o", modifiers: [])
            Button("") { s.clearMarks() }.keyboardShortcut("x", modifiers: [])
            Button("") { s.setMuted(!s.muted) }.keyboardShortcut("m", modifiers: [])
            Button("") { s.subtitles.toggle() }.keyboardShortcut("c", modifiers: [])
            Button("") { s.shuttle(forward: false) }.keyboardShortcut("j", modifiers: [])
            Button("") { s.player.pause() }.keyboardShortcut("k", modifiers: [])
        }.opacity(0).allowsHitTesting(false)
    }
}

struct PlayerView: UIViewRepresentable {
    let player: AVPlayer
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.pl.player = player; v.pl.videoGravity = .resizeAspect; v.backgroundColor = .black; return v }
    /// SwiftUI calls this whenever the view is redrawn with new values: keep the layer on the player it was given.
    func updateUIView(_ v: V, context: Context) {
        if v.pl.player !== player { v.pl.player = player }
    }
}

/// The video with its zoom, subtitles and the buttons over it, as on the Mac.
struct VideoBox: View {
    @Environment(PadState.self) var s
    @State private var pinchBase: CGFloat? = nil
    @State private var panLast: CGSize = .zero
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                PlayerView(player: s.player)
                    .scaleEffect(s.zoom)
                    .offset(x: (0.5 - s.cx) * g.size.width * s.zoom, y: (0.5 - s.cy) * g.size.height * s.zoom)
                if s.subtitles, let i = s.current, s.transcript.lines.indices.contains(i) {
                    let l = s.transcript.lines[i], t = (l.plainTalk.isEmpty ? l.talk : l.plainTalk).trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty {
                        VStack { Spacer(); Text(t).font(Th.ui(17)).foregroundStyle(.white).multilineTextAlignment(.center)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Color.black.opacity(0.72)).cornerRadius(3).padding(.bottom, g.size.height * 0.08).padding(.horizontal, 20) }
                    }
                }
                VStack {
                    HStack(spacing: 6) {
                        Spacer()
                        Button("CC") { s.subtitles.toggle() }.buttonStyle(OverlayButton(on: s.subtitles))
                        Button { s.setZoom(s.zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(OverlayButton())
                        Button("\(Int((s.zoom * 100).rounded()))%") { s.zoomReset() }.buttonStyle(OverlayButton())
                        Button { s.setZoom(s.zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(OverlayButton())
                    }.padding(8)
                    Spacer()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(MagnificationGesture()
                .onChanged { m in if pinchBase == nil { pinchBase = s.zoom }; s.setZoom((pinchBase ?? 1) * m) }
                .onEnded { _ in pinchBase = nil })
            .simultaneousGesture(DragGesture()
                .onChanged { v in
                    guard s.zoom > 1.001 else { return }
                    s.pan(dx: (v.translation.width - panLast.width) / (g.size.width * s.zoom), dy: (v.translation.height - panLast.height) / (g.size.height * s.zoom))
                    panLast = v.translation
                }
                .onEnded { _ in panLast = .zero })
            .onTapGesture(count: 2) { s.zoomReset() }
        }
        .aspectRatio(s.videoSize.width / max(1, s.videoSize.height), contentMode: .fit)
    }
}

struct OverlayButton: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Th.ui(14, .semibold)).foregroundStyle(on ? Color.yellow : Color.white)
            .padding(.horizontal, 10).frame(minWidth: 40, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(configuration.isPressed ? 0.75 : 0.5)))
    }
}

struct Controls: View {
    @Environment(PadState.self) var s
    @Environment(PadClock.self) private var pc
    // one line, as on the Mac; where the side is too narrow it scrolls sideways rather than wrapping
    var body: some View {
        // as on the Mac: with room, the play controls in the middle and sound, speed, loop and the time on the right
        // (an invisible copy of the right-hand group on the left keeps the middle centred); with less, one line that scrolls
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                right.hidden().accessibilityHidden(true)
                Spacer(minLength: 10); transport; Spacer(minLength: 10)
                right
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) { transport; Spacer(minLength: 12); right }
            }
        }
    }
    @ViewBuilder var transport: some View {
        Button("−5") { s.step(-5) }.buttonStyle(Pill())
        Button("−1") { s.step(-1) }.buttonStyle(Pill())
        Button { s.back() } label: { Image(systemName: "backward.end.fill") }.buttonStyle(Pill())
        // the button used most, so twice the size of the others
        Button { s.toggle() } label: {
            Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.system(size: 24)).foregroundStyle(Th.fg)
                .frame(width: 68, height: 48).background(RoundedRectangle(cornerRadius: 10).fill(Th.bg))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Th.rule, lineWidth: 1)).contentShape(Rectangle())
        }.buttonStyle(.plain)
        Button { s.loopPart() } label: { Image(systemName: "repeat") }.buttonStyle(Pill(on: s.loop == .part))
        Button("+1") { s.step(1) }.buttonStyle(Pill())
        Button("+5") { s.step(5) }.buttonStyle(Pill())
    }
    @ViewBuilder var right: some View {
        HStack(spacing: 4) {
            Button { s.setMuted(!s.muted) } label: { Image(systemName: s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }.buttonStyle(Pill(on: s.muted))
            Menu { ForEach([Float(0.25), 0.5, 1], id: \.self) { r in Button(rateLabel(r)) { s.setRate(r) } } } label: { Text(rateLabel(s.currentRate)) }.buttonStyle(Pill())
            Menu { ForEach(LoopMode.allCases.filter { $0 != .part || s.loop == .part }) { m in Button(m.rawValue) { s.setLoop(m) } } } label: { Text(loopLabel) }.buttonStyle(Pill(on: s.loop != .off))
            Text(clock(pc.t, decimals: 2)).font(Th.mono(14)).monospacedDigit().foregroundStyle(Th.fg).padding(.leading, 4).fixedSize()
        }
    }
    func rateLabel(_ r: Float) -> String { r == 1 ? "1x" : "\(r)x" }
    var loopLabel: String { [LoopMode.off: "No loop", .line: "Line", .s1: "1 s", .s2: "2 s", .s5: "5 s", .part: "Part"][s.loop] ?? "Loop" }
}

/// The whole recording: extracts, talk by speaker, stills, the marked section, the loop, where play started and the playhead. Tap or drag to move.
struct OverviewBar: View {
    @Environment(PadState.self) var s
    @Environment(PadClock.self) private var pc
    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in
                let d = max(0.001, s.duration)
                let x: (Double) -> CGFloat = { CGFloat($0 / d) * size.width }
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Th.bg))
                for (k, e) in s.transcript.extracts.enumerated() {
                    let r = CGRect(x: x(e.t0), y: 0, width: max(1, x(e.t1) - x(e.t0)), height: 15)
                    if k % 2 == 1 { ctx.fill(Path(r), with: .color(Th.b4)) }
                    ctx.fill(Path(CGRect(x: x(e.t0), y: 0, width: 1, height: 15)), with: .color(Th.mut))
                    ctx.draw(Text("\(e.id)").font(Th.ui(11)).foregroundColor(Th.mut), at: CGPoint(x: x(e.t0) + 4, y: 7.5), anchor: .leading)
                }
                for e in s.transcript.events where e.track.hasSuffix(" talk") {
                    let k = max(0, s.transcript.speakers.firstIndex(of: String(e.track.dropLast(5))) ?? 0)
                    let r = CGRect(x: x(e.t0), y: 18 + CGFloat(k % 3) * 6, width: max(1, x(e.t1) - x(e.t0)), height: 5)
                    ctx.fill(Path(r), with: .color(Th.speakers[k % Th.speakers.count]))
                }
                for st in s.transcript.stills.values {
                    ctx.fill(Path(CGRect(x: x(st.t), y: size.height - 7, width: 2, height: 7)), with: .color(Th.acc.opacity(0.8)))
                }
                let sel = dyn(0x3b5b8c, 0x86a6d6)
                if let a = s.inPoint, let b = s.outPoint, b > a { ctx.fill(Path(CGRect(x: x(a), y: 0, width: max(1, x(b) - x(a)), height: size.height)), with: .color(sel.opacity(0.2))) }
                for m in [s.inPoint, s.outPoint].compactMap({ $0 }) { ctx.fill(Path(CGRect(x: x(m) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(sel)) }
                if let w = s.loopWindow { ctx.fill(Path(CGRect(x: x(w.lowerBound), y: 0, width: max(1, x(w.upperBound) - x(w.lowerBound)), height: size.height)), with: .color(Th.acc.opacity(0.18))) }
                var ps = Path(); ps.move(to: CGPoint(x: x(s.playStart), y: 0)); ps.addLine(to: CGPoint(x: x(s.playStart), y: size.height))
                ctx.stroke(ps, with: .color(Th.fg.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
                ctx.fill(Path(CGRect(x: x(pc.t) - 1, y: 0, width: 2.5, height: size.height)), with: .color(Th.acc))
            }
            .overlay(Rectangle().stroke(Th.rule, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onEnded { v in s.seek(Double(min(max(0, v.location.x / max(1, g.size.width)), 1)) * s.duration) }
                .onChanged { v in
                s.scrub(Double(min(max(0, v.location.x / max(1, g.size.width)), 1)) * s.duration)
            })
        }
    }
}

struct NowLine: View {
    @Environment(PadState.self) var s
    var body: some View {
        if let i = s.current, s.transcript.lines.indices.contains(i) {
            let l = s.transcript.lines[i]
            Text("Line \(l.num)  \(l.speakerID)  \(l.plainTalk.isEmpty ? l.talk : l.plainTalk)").font(Th.ui(14)).foregroundStyle(Th.mut).lineLimit(2)
        }
    }
}

/// The strip under the video: ruler, the sound with its pauses, and a row for each speaker's talk and conduct. Drag to scrub, tap to go there.
struct StripView: View {
    @Environment(PadState.self) var s
    @Environment(PadClock.self) private var pc
    @State private var dragFrom: Double? = nil
    let px: CGFloat = 70, labW: CGFloat = 70, rowH: CGFloat = 26
    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in
                let head = labW + (size.width - labW) * 0.35, now = pc.t
                let x: (Double) -> CGFloat = { head + CGFloat($0 - now) * px }
                let t0 = now - Double(head / px) - 1, t1 = now + Double((size.width - head) / px) + 1
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Th.bg))
                var sec = max(0, Int(t0.rounded(.down)))
                while Double(sec) <= min(t1, s.duration) {
                    ctx.fill(Path(CGRect(x: x(Double(sec)), y: 0, width: 1, height: 12)), with: .color(Th.rule))
                    if sec % 2 == 0 { ctx.draw(Text(clock(Double(sec), decimals: 0)).font(Th.ui(11)).foregroundColor(Th.mut), at: CGPoint(x: x(Double(sec)) + 3, y: 20), anchor: .leading) }
                    sec += 1
                }
                var y: CGFloat = 30
                if !s.wave.isEmpty {
                    let h: CGFloat = 40, mid = y + h / 2, per = Wave.perSecond, v = s.wave
                    let a = max(0, Int(t0 * per)), b = min(v.count, Int(t1 * per))
                    if b > a {
                        var p = Path(); let step = max(1, Int(per / Double(px)))
                        var i = a
                        while i < b { var m: Float = 0; for j in i..<min(b, i + step) { m = max(m, v[j]) }
                            let hh = max(0.5, CGFloat(m) * (h / 2 - 2)); p.addRect(CGRect(x: x(Double(i) / per), y: mid - hh, width: max(1, CGFloat(step) * px / CGFloat(per)), height: hh * 2)); i += step }
                        ctx.fill(p, with: .color(Th.mut.opacity(0.55)))
                    }
                    for (pa, pb) in s.pauses where pb >= t0 && pa <= t1 {
                        let r = CGRect(x: x(pa), y: y + 2, width: x(pb) - x(pa), height: h - 4)
                        ctx.fill(Path(r), with: .color(Th.acc.opacity(0.08)))
                        if r.width > 32 { ctx.draw(Text(String(format: "(%.1f)", pb - pa)).font(Th.mono(11)).foregroundColor(Th.mut), at: CGPoint(x: r.midX, y: mid)) }
                    }
                    ctx.fill(Path(CGRect(x: 0, y: y, width: labW, height: h)), with: .color(Th.panel))
                    ctx.draw(Text("sound").font(Th.ui(12)).foregroundColor(Th.mut), at: CGPoint(x: 5, y: mid), anchor: .leading)
                    y += h
                }
                for tr in talkTracks(s) {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Th.rule))
                    for e in s.transcript.events where e.track == tr.id && e.t1 >= t0 && e.t0 <= t1 {
                        let r = CGRect(x: x(e.t0), y: y + 3, width: max(3, x(e.t1) - x(e.t0)), height: rowH - 6)
                        ctx.fill(Path(r), with: .color(Th.tint(tr.kind)))
                        if r.width > 16 { ctx.drawLayer { l in l.clip(to: Path(r)); l.draw(Text(e.text).font(Th.ui(12)).foregroundColor(Th.fg), at: CGPoint(x: r.minX + 5, y: r.midY), anchor: .leading) } }
                    }
                    ctx.fill(Path(CGRect(x: 0, y: y + 1, width: labW, height: rowH - 1)), with: .color(Th.panel))
                    ctx.drawLayer { l in l.clip(to: Path(CGRect(x: 0, y: y, width: labW - 2, height: rowH))); l.draw(Text(tr.id).font(Th.ui(12)).foregroundColor(Th.mut), at: CGPoint(x: 5, y: y + rowH / 2), anchor: .leading) }
                    y += rowH
                }
                let sel = dyn(0x3b5b8c, 0x86a6d6)
                if let a = s.inPoint, let b = s.outPoint, b > a { ctx.fill(Path(CGRect(x: x(a), y: 0, width: max(1, x(b) - x(a)), height: size.height)), with: .color(sel.opacity(0.2))) }
                for m in [s.inPoint, s.outPoint].compactMap({ $0 }) { ctx.fill(Path(CGRect(x: x(m) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(sel)) }
                if let w = s.loopWindow { ctx.fill(Path(CGRect(x: x(w.lowerBound), y: 0, width: max(1, x(w.upperBound) - x(w.lowerBound)), height: size.height)), with: .color(Th.acc.opacity(0.18))) }
                var ps = Path(); ps.move(to: CGPoint(x: x(s.playStart), y: 0)); ps.addLine(to: CGPoint(x: x(s.playStart), y: size.height))
                ctx.stroke(ps, with: .color(Th.fg.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
                ctx.fill(Path(CGRect(x: head - 1, y: 0, width: 2, height: size.height)), with: .color(Th.acc))
            }
            .overlay(Rectangle().stroke(Th.rule, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if dragFrom == nil, abs(v.translation.width) < 4 { return }
                    if dragFrom == nil { dragFrom = pc.t; s.player.pause() }
                    s.scrub((dragFrom ?? 0) - Double(v.translation.width / px))
                }
                .onEnded { v in
                    if dragFrom == nil, v.startLocation.x > labW {
                        let head = labW + (g.size.width - labW) * 0.35
                        s.seek(pc.t + Double((v.startLocation.x - head) / px))
                    } else if let from = dragFrom {
                        s.seek(from - Double(v.translation.width / px))
                    }
                    dragFrom = nil
                })
        }
    }
}

// MARK: the transcript

struct TranscriptView: View {
    @Environment(PadState.self) var s
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(s.transcript.lines.enumerated()), id: \.element.id) { i, l in
                        if let h = l.heading {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(h).font(Th.ui(16, .semibold)); Text(l.headingSpan).font(Th.ui(14)).foregroundStyle(Th.mut)
                            }.padding(.top, 18).padding(.bottom, 4)
                        }
                        // each row is told what it shows and redrawn only when that changes (see LineRow)
                        LineRow(s: s, i: i, line: l, cur: s.current == i, mondada: s.showMondada, stills: s.showStills,
                                large: s.largeStills, pictures: l.figs.compactMap { s.stills[$0] }, rev: s.transcriptRev).equatable().id(l.id)
                    }
                    if !s.transcript.header.isEmpty {
                        Text(s.transcript.header).font(Th.ui(13)).foregroundStyle(Th.mut).padding(.top, 30)
                    }
                }.padding(12)
            }
            .onChange(of: s.current) { _, c in
                guard s.follow, let c, s.transcript.lines.indices.contains(c), s.editing == nil else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(s.transcript.lines[c].id, anchor: UnitPoint(x: 0, y: 0.25)) }
            }
        }
        .background(Th.paper)
    }
}

/// One line of the transcript. It does not watch the shared state, which changes with every move of the play position and
/// would redraw every line; it is redrawn only when its own inputs change.
struct LineRow: View, Equatable {
    let s: PadState                  // for what a tap does; not watched
    let i: Int
    let line: TLine
    let cur: Bool
    let mondada: Bool
    let stills: Bool
    let large: Bool
    let pictures: [UIImage]
    let rev: Int
    static func == (a: LineRow, b: LineRow) -> Bool {
        a.i == b.i && a.rev == b.rev && a.cur == b.cur && a.mondada == b.mondada && a.stills == b.stills && a.large == b.large
            && a.pictures.count == b.pictures.count && zip(a.pictures, b.pictures).allSatisfy { $0 === $1 }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 1) {
                        (Text(clock(line.t0, decimals: 1)).foregroundColor(Th.mut) + Text("  \(line.num)  ").foregroundColor(Th.mut)
                         + Text(line.spk.padding(toLength: max(6, line.spk.count + 1), withPad: " ", startingAt: 0)).foregroundColor(s.colour(line.spk))
                         + Text(mondada ? line.talk : (line.plainTalk.isEmpty ? line.talk : line.plainTalk)).bold().foregroundColor(Th.fg))
                        if mondada {
                            ForEach(Array(line.rows.enumerated()), id: \.offset) { _, r in
                                Text(String(repeating: " ", count: 12) + r.who.padding(toLength: 6, withPad: " ", startingAt: 0) + r.text).foregroundColor(Th.tier)
                            }
                        }
                        if !line.translation.isEmpty { Text(String(repeating: " ", count: 19) + line.translation).italic().foregroundColor(Th.mut) }
                    }.font(Th.mono(13.5)).fixedSize()
                }
            }
            if stills, !line.figs.isEmpty {
                VStack(spacing: 4) {
                    ForEach(line.figs, id: \.self) { f in
                        if let img = s.stills[f] {
                            Image(uiImage: img).resizable().scaledToFit().frame(width: large ? 260 : 150)
                                .overlay(Rectangle().stroke(Th.rule))
                                .onTapGesture(count: 2) { s.player.pause(); if let st = s.transcript.stills[f] { s.zoomOn(st) } }
                                .onTapGesture { s.player.pause(); if let st = s.transcript.stills[f] { s.seek(st.t) } }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 8)
        .background(cur ? Th.cur : Color.clear)
        .overlay(alignment: .leading) { if cur { Rectangle().fill(Th.acc).frame(width: 3) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { s.beginEdit(i) }
        .onTapGesture { s.playLine(i) }
        .contextMenu {
            Button("Play from Here") { s.playLine(i) }
            Button("Edit Line") { s.beginEdit(i) }
        }
    }
}

// MARK: sheets

struct EditSheet: View {
    @Environment(PadState.self) var s
    var body: some View {
        @Bindable var b = s
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("The line as it stands in the transcript file. Keep the columns: conduct marks line up with the talk above.").font(Th.ui(14)).foregroundStyle(Th.mut)
                TextEditor(text: $b.editText)
                    .font(Th.mono(14))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden).background(Th.panel)
            }
            .padding()
            .navigationTitle("Edit line \(s.editing.flatMap { s.transcript.lines.indices.contains($0) ? s.transcript.lines[$0].num : nil } ?? "")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { s.editing = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { s.commitEdit() }.keyboardShortcut(.return, modifiers: [.command]) }
            }
        }
    }
}

struct ShareSheet: View {
    @Environment(PadState.self) var s
    @Environment(\.dismiss) var dismiss
    @State private var copied = false
    var body: some View {
        NavigationStack {
            Form {
                if s.server == nil && !s.sharePreparing {
                    Section {
                        Text("Chil gives you a link. Anyone on the same network who has it can watch the video with its sound, read the transcript, edit lines and comment in a web browser. Every change goes straight into the transcript file.")
                        Text("The recording stays on this iPad. Keep Chil open and in front while you share: the iPad stays awake until you stop.")
                        Text("Check that the consent given for this recording allows others to see it.").foregroundStyle(Th.acc)
                    }
                    Button("Share on This Network") { s.startSharing() }
                } else if s.sharePreparing {
                    HStack { ProgressView(); Text("Starting…") }
                }
                if let e = s.shareError { Text(e).foregroundStyle(Th.acc) }
                if let first = s.shareLinks.first {
                    Section("Link") {
                        Text(first).font(Th.mono(14)).textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy Link") { UIPasteboard.general.string = first; copied = true }
                        ShareLink(item: URL(string: first)!) { Label("Send Link…", systemImage: "square.and.arrow.up") }
                        if s.shareLinks.count > 1 { Text("Other addresses: " + s.shareLinks.dropFirst().joined(separator: "  ")).font(Th.mono(12)).foregroundStyle(Th.mut).textSelection(.enabled) }
                    }
                    Section { Text(s.shareViewers == 1 ? "1 browser is open on this session." : "\(s.shareViewers) browsers are open on this session.") }
                    Button("Stop Sharing", role: .destructive) { s.stopSharing() }
                }
            }
            .navigationTitle("Share Session").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A toolbar switch that plainly shows whether it is on: on, a soft accent-coloured box with the symbol in the accent colour;
/// off, a plain grey symbol. As on the Mac.
struct OnOff: View {
    let title: String
    var image: String? = nil
    var text: String? = nil
    let on: Bool
    // Not a Label: in an iPad toolbar a Label whose icon is not a picture shows its title instead, so the button read
    // "Mondada" rather than *-->. The symbol or text is drawn as the button itself, and the title is given to VoiceOver.
    var body: some View {
        Group {
            if let text { Text(text).font(.system(size: 13, weight: .bold, design: .monospaced)).fixedSize() }
            else if let image { Image(systemName: image) }
        }
        .foregroundStyle(on ? Th.acc : Th.mut)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Th.acc.opacity(0.14) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Th.acc.opacity(0.45) : Color.clear, lineWidth: 1))
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
    }
}

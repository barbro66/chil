import SwiftUI
import AVKit
import AppKit

// MARK: video

/// The picture, drawn by a player layer that this view enlarges and moves for zoom.
final class ZoomPlayerNSView: NSView {
    let pl = AVPlayerLayer()
    var zoom: CGFloat = 1 { didSet { place() } }
    var cx: CGFloat = 0.5 { didSet { place() } }
    var cy: CGFloat = 0.5 { didSet { place() } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        pl.videoGravity = .resizeAspect
        layer?.addSublayer(pl)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); place() }
    func place() {
        let W = bounds.width, H = bounds.height
        guard W > 0, H > 0 else { return }
        let w = W * zoom, h = H * zoom
        let x0 = min(0, max(W - w, W / 2 - cx * w))
        let top = min(0, max(H - h, H / 2 - cy * h))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pl.frame = CGRect(x: x0, y: H - (top + h), width: w, height: h)   // the view's origin is at the bottom left
        CATransaction.commit()
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    var zoom: CGFloat
    var cx: CGFloat
    var cy: CGFloat
    func makeNSView(context: Context) -> ZoomPlayerNSView {
        let v = ZoomPlayerNSView(frame: .zero)
        v.pl.player = player
        return v
    }
    func updateNSView(_ v: ZoomPlayerNSView, context: Context) {
        if v.pl.player !== player { v.pl.player = player }
        if v.zoom != zoom { v.zoom = zoom }
        if v.cx != cx { v.cx = cx }
        if v.cy != cy { v.cy = cy }
    }
}

struct VideoBox: View {
    @Environment(AppState.self) var s
    @Bindable private var prefs = AppPrefs.shared
    @Environment(SlowClock.self) private var slowClock      // draws this view again a few times a second as the video plays
    @State private var dragLast: CGSize? = nil
    @State private var pinchBase: CGFloat? = nil
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                if s.videoURL != nil {
                    PlayerView(player: s.player, zoom: s.zoom, cx: s.cx, cy: s.cy)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard s.zoom > 1.001 else { return }
                                let last = dragLast ?? .zero
                                s.pan(dx: (v.translation.width - last.width) / (g.size.width * s.zoom), dy: (v.translation.height - last.height) / (g.size.height * s.zoom))
                                dragLast = v.translation
                            }
                            .onEnded { v in
                                dragLast = nil
                                if abs(v.translation.width) < 3, abs(v.translation.height) < 3 { s.toggle() }   // a click plays or pauses
                            })
                        .simultaneousGesture(MagnificationGesture()
                            .onChanged { m in
                                if pinchBase == nil { pinchBase = s.zoom }
                                s.setZoom((pinchBase ?? 1) * m)
                            }
                            .onEnded { _ in pinchBase = nil })
                } else {
                    VStack(spacing: 10) {
                        Text("Open a video").font(Th.ui(19, .semibold)).foregroundStyle(.white)
                        Text("File > Open Video, or drop a video file here.\nThe transcript is the .txt file of the same name beside the video.")
                            .font(Th.ui(13)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.75))
                        Button("Open Video…") { openPanel(s) }.buttonStyle(Boxed())
                        let recent = prefs.recents.filter { FileManager.default.fileExists(atPath: $0) }.prefix(6)
                        if !recent.isEmpty {
                            Text("Recent").font(Th.ui(12)).foregroundStyle(.white.opacity(0.6)).padding(.top, 6)
                            ForEach(Array(recent), id: \.self) { p in
                                Button(recentLabel(p, among: prefs.recents)) { AppPrefs.shared.open(URL(fileURLWithPath: p), preferring: s) }
                                    .buttonStyle(.plain).font(Th.ui(13)).foregroundStyle(.white).underline()
                            }
                        }
                    }
                }
                subtitle(width: g.size.width)
                if s.zoom != 1 {
                    // the zoom is set in the toolbar; while zoomed, a small note on the picture says so and gives the way back
                    VStack { HStack { Spacer()
                        Text("\(Int((s.zoom * 100).rounded()))%").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.black.opacity(0.55)))
                            .onTapGesture { s.zoomReset() }.help("Click for the whole picture")
                    }; Spacer() }.padding(8)
                }
            }
        }
        .aspectRatio(s.videoSize.width / max(1, s.videoSize.height), contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipped()
    }

    /// The speaker and the talk, and under them the translation in italics when there is one.
    func subtitleText(_ l: TLine, colour: Color) -> Text {
        let who: Text = Text(l.speakerID + (l.uncertainSpeaker ? "?" : "") + "  ").fontWeight(.semibold).foregroundColor(colour)
        let talk: Text = Text(l.subtitle).foregroundColor(.white)
        if s.showTranslation, !l.translation.isEmpty {
            let tr: Text = Text("\n" + l.translation).italic().foregroundColor(Color.white.opacity(0.85))
            return who + talk + tr
        }
        return who + talk
    }

    @ViewBuilder func subtitle(width: CGFloat) -> some View {
        if s.subtitles, let i = s.current, s.transcript.lines.indices.contains(i) {
            let l = s.transcript.lines[i]
            if !l.speakerID.isEmpty, !l.subtitle.isEmpty, s.time < max(l.t1 + 0.5, l.t0 + 1.2) {
                let k = max(0, s.transcript.speakers.firstIndex(of: l.speakerID) ?? 0) % speakerLight.count
                VStack {
                    Spacer()
                    subtitleText(l, colour: speakerLight[k])
                        .font(Th.ui(min(19, max(12, width * 0.034))))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.74)))
                        .frame(maxWidth: width * 0.88)
                        .padding(.bottom, max(6, width * 0.04))
                }
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: left side

struct ContentView: View {
    @Environment(AppState.self) var s
    @State private var dragFrom: CGFloat? = nil
    var body: some View {
        @Bindable var b = s       // for the sheets' bindings
        Group {
        if s.videoURL == nil {
            // nothing open yet: the start screen, not an empty viewer
            StartView()
        } else {
        GeometryReader { g in
            // the video side takes the chosen share of the window, as far as both sides keep a usable width
            let W = g.size.width
            let left = min(max(480, W * s.split), max(480, W - 430))
            if !s.showTranscript {
                // the transcript is switched off: the video side has the window, with the picture kept low enough to leave the timelines in view
                LeftPane(maxVideo: max(240, g.size.height - 330)).frame(width: W)
            } else {
            HStack(spacing: 0) {
                LeftPane().frame(width: left)
                // the divider: drag it to give the video or the transcript more room; double-click for the standard 40%
                ZStack {
                    Th.bg
                    Rectangle().fill(dragFrom == nil ? Th.rule : Th.mut).frame(width: 1)
                    VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Th.mut).frame(width: 3, height: 3) } }   // a grip, to show that it moves
                        .padding(.vertical, 6).background(Th.bg)
                }
                .frame(width: 9)
                .contentShape(Rectangle())
                .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                .help("Drag to give the video or the transcript more room; double-click for the standard 40%")
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        if dragFrom == nil { dragFrom = left }
                        s.split = Double(min(max(480, (dragFrom ?? left) + v.translation.width), max(480, W - 430)) / max(1, W))
                    }
                    .onEnded { _ in dragFrom = nil })
                .simultaneousGesture(TapGesture(count: 2).onEnded { s.split = 0.4 })
                TranscriptPane().frame(maxWidth: .infinity)
            }
            }
        }
        }
        }
        .background(Th.bg)
        .sheet(isPresented: $b.askGenerate) { GenerateSheet(replacing: false).environment(s) }
        .sheet(isPresented: $b.askRegenerate) { GenerateSheet(replacing: true).environment(s) }
        .sheet(isPresented: $b.askExport) { ExportSheet().environment(s) }
        .sheet(isPresented: $b.askRename) { RenameSheet().environment(s) }
        .sheet(isPresented: $b.askShare) { ShareSheet().environment(s) }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { s.open(url) } }
            }
            return true
        }
    }
}

struct LeftPane: View {
    @Environment(AppState.self) var s
    var maxVideo: CGFloat? = nil
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                VideoBox().frame(maxWidth: .infinity, maxHeight: maxVideo ?? .infinity).frame(maxWidth: .infinity)
                OverviewBar().frame(height: 36).padding(.top, 6)
                KeyRow().padding(.top, 3)
                Controls().padding(.top, 8).padding(.bottom, 12)
                SharedNotices()
                if let m = s.message { Text(m).font(Th.ui(13)).foregroundStyle(Th.mut).padding(.bottom, 8) }
                if let m = s.trimMessage { Text(m).font(Th.ui(13)).foregroundStyle(Th.mut).padding(.bottom, 8) }
                if !s.visibleTracks.isEmpty {
                    Timeline().frame(height: 30 + Timeline.filmHeight(s) + Timeline.waveHeight(s) + CGFloat(s.visibleTracks.count) * 24)
                    NowPanel().padding(.top, 8)
                }
                Text("Keyboard shortcuts: Command-/ or the Keys button in the toolbar.").font(Th.ui(12)).foregroundStyle(Th.mut).padding(.top, 10)
            }
            .padding(.horizontal, 18).padding(.vertical, 18)
        }
        .scrollIndicators(.never)       // the side still scrolls when the window is short, without a scroll bar
        .background(Th.panel)
    }
}

struct KeyRow: View {
    @Environment(AppState.self) var s
    var body: some View {
        HStack(spacing: 12) {
          HStack(spacing: 12) {
            ForEach(Array(s.transcript.speakers.enumerated()), id: \.element) { k, sp in
                HStack(spacing: 4) {
                    Rectangle().fill(speakerColours[k % speakerColours.count]).frame(width: 10, height: 4)
                    Text(sp + " talk")
                }
            }
            if !s.transcript.stills.isEmpty { HStack(spacing: 4) { Rectangle().fill(Th.acc).frame(width: 2, height: 8); Text("still") } }
            if !s.transcript.extracts.isEmpty { Text("1 to \(s.transcript.extracts.count): extracts") }
          }
          .help("Key to the bar above: the colour of each speaker's talk, stills, and the numbered extracts")
            Spacer(minLength: 4)
            // the play position sits here, so that the controls below fit on one line
            ClockLabel()
        }
        .font(Th.ui(11.5)).foregroundStyle(Th.mut).lineLimit(1)
    }
}

struct Controls: View {
    var body: some View {
        // one line; two only where the side is too narrow for it (the play position is in the row above)
        ViewThatFits(in: .horizontal) {
            // with room to spare, the play controls sit in the middle of the row (an invisible copy of the right-hand group
            // on the left keeps them centred); the section marks, sound, speed and loop stay on the right
            HStack(spacing: 3) {
                HStack(spacing: 3) { MarkButtons(); Spacer().frame(width: 8); PlaybackOptions() }.hidden().accessibilityHidden(true)
                Spacer(minLength: 10); TransportButtons(); Spacer(minLength: 10)
                HStack(spacing: 3) { MarkButtons(); Spacer().frame(width: 8); PlaybackOptions() }
            }
            // less room: playing on the left, the rest on the right
            HStack(spacing: 3) { TransportButtons(); Spacer(minLength: 10); MarkButtons(); Spacer().frame(width: 8); PlaybackOptions() }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) { TransportButtons(); Spacer(minLength: 0) }
                HStack(spacing: 4) { Spacer(minLength: 0); MarkButtons(); Spacer().frame(width: 8); PlaybackOptions() }
            }
        }
    }
}


/// Back, play, loop and the steps: their own view, so that they redraw only when what they show changes (Apple: use View
/// types for sections, not computed properties).
struct TransportButtons: View {
    @Environment(AppState.self) var s
    var body: some View {
            Button("−5") { s.step(-5) }.buttonStyle(Pill(width: 26)).help("Back 5 seconds (Shift+Left)")
            Button("−1") { s.step(-1) }.buttonStyle(Pill(width: 26)).help("Back 1 second (Left)")
            Button { s.back() } label: { Image(systemName: "backward.end.fill").font(.system(size: 11)) }.buttonStyle(Pill(square: true)).help("Back to the start of the marked section, or without one to where play started (B)")
            Button { s.toggle() } label: {
                // the button used most, so twice the size of the others
                Image(systemName: s.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 22)).foregroundStyle(Th.fg)
                    .frame(width: 56, height: 40).background(RoundedRectangle(cornerRadius: 8).fill(Th.bg))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Th.rule, lineWidth: 1)).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 2).help("Play or pause (Space)")
            Button { s.loopPart() } label: { Image(systemName: "repeat").font(.system(size: 12, weight: .semibold)) }
                .buttonStyle(Pill(square: true, on: s.loop == .part)).help("Loop the marked section, or without one from where play started to here (\(s.loopKey))")
            Button("+1") { s.step(1) }.buttonStyle(Pill(width: 26)).help("Forward 1 second (Right)")
            Button("+5") { s.step(5) }.buttonStyle(Pill(width: 26)).help("Forward 5 seconds (Shift+Right)")
    }
}

/// Sound, speed and loop mode.
struct PlaybackOptions: View {
    @Environment(AppState.self) var s
    var body: some View {
            Button { s.setMuted(!s.muted) } label: { Image(systemName: s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 12)) }
                .buttonStyle(Pill(square: true)).help("Sound on or off (M)")
            // speed and loop are small menu buttons, so that the controls stay on one line; each menu names its choices in full
            Menu {
                Picker("Speed", selection: Binding(get: { s.rate }, set: { s.setRate($0) })) {
                    Text("0.25x").tag(Float(0.25)); Text("0.5x").tag(Float(0.5)); Text("1x").tag(Float(1))
                }.pickerStyle(.inline).labelsHidden()
            } label: { Text(s.rate == 1 ? "1x" : s.rate == 0.5 ? "0.5x" : "0.25x") }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .help("Playback speed")
            Menu {
                Picker("Loop", selection: Binding(get: { s.loop }, set: { v in
                    if v == .part { s.loopPart() } else { s.loop = v; s.loopWindow = nil; s.setLoopWindow(at: s.time) }
                })) {
                    ForEach(LoopMode.allCases.filter { $0 != .part || s.loop == .part }) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                Text(s.loop.short)
            }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .help("Play a small part again and again: the line, or the last 1, 2 or 5 seconds")
    }
}

/// The whole recording: extracts, talk by speaker, stills, the part that loops, the play start and the playhead. Click or drag to move.
struct OverviewBar: View {
    @Environment(AppState.self) var s
    @Environment(SlowClock.self) private var slowClock      // draws this view again a few times a second as the video plays
    var body: some View {
        GeometryReader { g in
            Canvas { ctx, size in
                let d = max(0.001, s.duration)
                let x: (Double) -> CGFloat = { CGFloat($0 / d) * size.width }
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Th.bg))
                for (k, e) in s.transcript.extracts.enumerated() {
                    let r = CGRect(x: x(e.t0), y: 0, width: max(1, x(e.t1) - x(e.t0)), height: 13)
                    if k % 2 == 1 { ctx.fill(Path(r), with: .color(Th.b4)) }
                    ctx.fill(Path(CGRect(x: x(e.t0), y: 0, width: 1, height: 13)), with: .color(Th.mut))
                    ctx.draw(Text("\(e.id)").font(Th.ui(9.5)).foregroundColor(Th.mut), at: CGPoint(x: x(e.t0) + 4, y: 6.5), anchor: .leading)
                }
                for e in s.transcript.events where e.track.hasSuffix(" talk") {
                    let k = max(0, s.transcript.speakers.firstIndex(of: String(e.track.dropLast(5))) ?? 0)
                    let r = CGRect(x: x(e.t0), y: 15 + CGFloat(k % 3) * 5, width: max(1, x(e.t1) - x(e.t0)), height: 4)
                    ctx.fill(Path(r), with: .color(speakerColours[k % speakerColours.count]))
                }
                for st in s.transcript.stills.values {
                    ctx.fill(Path(CGRect(x: x(st.t), y: size.height - 6, width: 2, height: 6)), with: .color(Th.acc.opacity(0.8)))
                }
                // the marked section
                let sel = dyn(0x3b5b8c, 0x86a6d6)
                if let a = s.inPoint, let b = s.outPoint, b > a { ctx.fill(Path(CGRect(x: x(a), y: 0, width: max(1, x(b) - x(a)), height: size.height)), with: .color(sel.opacity(0.2))) }
                for m in [s.inPoint, s.outPoint].compactMap({ $0 }) { ctx.fill(Path(CGRect(x: x(m) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(sel)) }
                if let w = s.loopWindow {
                    ctx.fill(Path(CGRect(x: x(w.lowerBound), y: 0, width: max(1, x(w.upperBound) - x(w.lowerBound)), height: size.height)), with: .color(Th.acc.opacity(0.18)))
                }
                var ps = Path(); ps.move(to: CGPoint(x: x(s.playStart), y: 0)); ps.addLine(to: CGPoint(x: x(s.playStart), y: size.height))
                ctx.stroke(ps, with: .color(Th.fg.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
                ctx.fill(Path(CGRect(x: x(s.time) - 1, y: 0, width: 2, height: size.height)), with: .color(Th.acc))
            }
            .overlay(Rectangle().stroke(Th.rule, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in s.scrub(Double(min(max(0, v.location.x / max(1, g.size.width)), 1)) * s.duration) }
                .onEnded { v in s.seek(Double(min(max(0, v.location.x / max(1, g.size.width)), 1)) * s.duration) })
            .help("Whole recording: extracts, talk and stills. Click or drag to move.")
        }
    }
}

/// The detailed timeline: a ruler with the stills, then one row for each speaker's talk and each tier of conduct.
/// The playhead stays in place and the strip moves under it. Drag to scrub.
struct Timeline: View {
    @Environment(AppState.self) var s
    @Environment(FilmTick.self) private var filmTick         // draws this view again as thumbnails arrive
    @Environment(PlayClock.self) private var playClock      // draws this view again as the video plays
    @State private var dragFrom: Double? = nil
    @State private var width: CGFloat = 0
    let px: CGFloat = 70, labW: CGFloat = 74, rulerH: CGFloat = 30, rowH: CGFloat = 24
    /// The height of the row of pictures: one picture a second, each as wide as a second of the timeline.
    static func filmHeight(_ s: AppState) -> CGFloat {
        guard s.showFilm, s.videoURL != nil else { return 0 }
        return min(56, (70 * s.videoSize.height / max(1, s.videoSize.width)).rounded())
    }
    static func waveHeight(_ s: AppState) -> CGFloat { s.showWave && !s.wave.isEmpty ? 34 : 0 }
    func wantFilm() {
        guard s.showFilm else { return }
        let a = Int(s.time) - 6
        s.film.want(max(0, a)...max(0, min(Int(s.duration), a + 20)))
    }
    var body: some View {
        Canvas { ctx, size in
            let filmH = Timeline.filmHeight(s)
            let _ = filmTick.version
            let head = labW + (size.width - labW) * 0.35
            let now = s.time
            let x: (Double) -> CGFloat = { head + CGFloat($0 - now) * px }
            let t0 = now - Double(head / px) - 1, t1 = now + Double((size.width - head) / px) + 1
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Th.bg))
            // ruler
            var sec = max(0, Int(t0.rounded(.down)))
            while Double(sec) <= min(t1, s.duration) {
                let xx = x(Double(sec))
                ctx.fill(Path(CGRect(x: xx, y: 0, width: 1, height: 14)), with: .color(Th.rule))
                if sec % 2 == 0 { ctx.draw(Text(clock(Double(sec), decimals: 0)).font(Th.ui(10)).foregroundColor(Th.mut), at: CGPoint(x: xx + 3, y: 8), anchor: .leading) }
                sec += 1
            }
            for st in s.transcript.stills.values where st.t >= t0 && st.t <= t1 {
                ctx.fill(Path(CGRect(x: x(st.t), y: 15, width: 2, height: 14)), with: .color(Th.acc))
                ctx.draw(Text("#\(st.id)").font(Th.ui(10)).foregroundColor(Th.acc), at: CGPoint(x: x(st.t) + 4, y: 22), anchor: .leading)
            }
            // the row of pictures
            if filmH > 0 {
                var sec = max(0, Int(t0.rounded(.down)))
                while Double(sec) <= min(t1, s.duration) {
                    let r = CGRect(x: x(Double(sec)), y: rulerH, width: px, height: filmH)
                    if let cg = s.film.images[sec] { ctx.draw(Image(decorative: cg, scale: 1), in: r) } else { ctx.fill(Path(r.insetBy(dx: 0.5, dy: 0)), with: .color(Th.b4)) }
                    sec += 1
                }
            }
            // the waveform, with the length of each pause written in it
            let waveH = Timeline.waveHeight(s)
            if waveH > 0 {
                let y0 = rulerH + filmH, mid = y0 + waveH / 2
                ctx.fill(Path(CGRect(x: 0, y: y0, width: size.width, height: waveH)), with: .color(Th.panel.opacity(0.5)))
                let v = s.wave, per = Wave.perSecond
                let a = max(0, Int((t0 * per).rounded(.down))), b = min(v.count, Int((t1 * per).rounded(.up)))
                if b > a {
                    var p = Path()
                    let step = max(1, Int(per / Double(px)))      // about one value a point
                    var i = a
                    while i < b {
                        var m: Float = 0
                        for j in i..<min(b, i + step) { m = max(m, v[j]) }
                        let h = max(0.5, CGFloat(m) * (waveH / 2 - 2))
                        p.addRect(CGRect(x: x(Double(i) / per), y: mid - h, width: max(1, CGFloat(step) * px / CGFloat(per)), height: h * 2))
                        i += step
                    }
                    ctx.fill(p, with: .color(Th.mut.opacity(0.55)))
                }
                for (pa, pb) in s.wavePauses where pb >= t0 && pa <= t1 {
                    let r = CGRect(x: x(pa), y: y0 + 2, width: x(pb) - x(pa), height: waveH - 4)
                    ctx.fill(Path(r), with: .color(Th.acc.opacity(0.08)))
                    if r.width > 30 {
                        ctx.draw(Text(String(format: "(%.1f)", pb - pa)).font(Th.mono(10.5)).foregroundColor(Th.mut), at: CGPoint(x: r.midX, y: mid), anchor: .center)
                    }
                }
            }
            // rows
            for (k, tr) in s.visibleTracks.enumerated() {
                let y = rulerH + filmH + waveH + CGFloat(k) * rowH
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Th.rule))
                for e in s.transcript.events where e.track == tr.id && e.t1 >= t0 && e.t0 <= t1 {
                    let r = CGRect(x: x(e.t0), y: y + 3, width: max(3, x(e.t1) - x(e.t0)), height: 18)
                    ctx.fill(Path(r), with: .color(Th.tint(tr.kind)))
                    ctx.fill(Path(CGRect(x: r.minX, y: r.minY, width: 2, height: r.height)), with: .color(Th.mut))
                    if r.width > 14 {
                        var room = Int((r.width - 10) / 6.1)
                        var text = e.text
                        if text.count > room { room = max(1, room - 1); text = String(text.prefix(room)) + "…" }
                        ctx.drawLayer { l in
                            l.clip(to: Path(r))
                            l.draw(Text(text).font(Th.ui(11.5)).foregroundColor(Th.fg), at: CGPoint(x: r.minX + 6, y: r.midY), anchor: .leading)
                        }
                    }
                }
            }
            // extract boundaries, the part that loops, the play start
            for e in s.transcript.extracts where e.t0 >= t0 && e.t0 <= t1 {
                var p = Path(); p.move(to: CGPoint(x: x(e.t0), y: 0)); p.addLine(to: CGPoint(x: x(e.t0), y: size.height))
                ctx.stroke(p, with: .color(Th.mut.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            // the marked section
            let sel = dyn(0x3b5b8c, 0x86a6d6)
            if let a = s.inPoint, let b = s.outPoint, b > a { ctx.fill(Path(CGRect(x: x(a), y: 0, width: max(1, x(b) - x(a)), height: size.height)), with: .color(sel.opacity(0.2))) }
            for m in [s.inPoint, s.outPoint].compactMap({ $0 }) { ctx.fill(Path(CGRect(x: x(m) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(sel)) }
            if let w = s.loopWindow {
                ctx.fill(Path(CGRect(x: x(w.lowerBound), y: 0, width: max(1, x(w.upperBound) - x(w.lowerBound)), height: size.height)), with: .color(Th.acc.opacity(0.18)))
            }
            var ps = Path(); ps.move(to: CGPoint(x: x(s.playStart), y: 0)); ps.addLine(to: CGPoint(x: x(s.playStart), y: size.height))
            ctx.stroke(ps, with: .color(Th.fg.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [2, 2]))
            // labels over the strip, then the playhead
            if waveH > 0 {
                ctx.fill(Path(CGRect(x: 0, y: rulerH + filmH, width: labW, height: waveH)), with: .color(Th.panel))
                ctx.draw(Text("sound").font(Th.ui(11.5)).foregroundColor(Th.mut), at: CGPoint(x: 5, y: rulerH + filmH + waveH / 2), anchor: .leading)
            }
            for (k, tr) in s.visibleTracks.enumerated() {
                let y = rulerH + filmH + waveH + CGFloat(k) * rowH
                ctx.fill(Path(CGRect(x: 0, y: y + 1, width: labW, height: rowH - 1)), with: .color(Th.panel))
                ctx.drawLayer { l in
                    l.clip(to: Path(CGRect(x: 0, y: y, width: labW - 2, height: rowH)))
                    l.draw(Text(tr.id).font(Th.ui(11.5)).foregroundColor(Th.mut), at: CGPoint(x: 5, y: y + rowH / 2), anchor: .leading)
                }
            }
            ctx.fill(Path(CGRect(x: labW, y: rulerH + filmH, width: 1, height: size.height - rulerH - filmH)), with: .color(Th.rule))
            if waveH > 0 { ctx.fill(Path(CGRect(x: 0, y: rulerH + filmH + waveH, width: size.width, height: 1)), with: .color(Th.rule)) }
            ctx.fill(Path(CGRect(x: head - 1, y: 0, width: 2, height: size.height)), with: .color(Th.acc))
        }
        .overlay(Rectangle().stroke(Th.rule, lineWidth: 1))
        .clipped()
        .contentShape(Rectangle())
        .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
        // a drag moves the strip under the playhead; a click goes to the time that was clicked
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                if dragFrom == nil, abs(v.translation.width) < 3 { return }
                if dragFrom == nil { dragFrom = s.time; s.player.pause() }
                s.scrub((dragFrom ?? 0) - Double(v.translation.width / px))
            }
            .onEnded { v in
                if dragFrom == nil, width > 0, v.startLocation.x > labW {
                    let head = labW + (width - labW) * 0.35
                    s.seek(min(max(0, s.time + Double((v.startLocation.x - head) / px)), s.duration))
                } else if let from = dragFrom {
                    s.seek(from - Double(v.translation.width / px))     // where the drag ended is where play starts
                }
                dragFrom = nil
            })
        .help("The timeline around the playhead: thumbnails, sound, talk and conduct. Drag to scrub; click to go to a time.")
        .onAppear { wantFilm() }
        .onChange(of: Int(s.time)) { _, _ in wantFilm() }
        .onChange(of: s.videoURL) { _, _ in wantFilm() }
        .onChange(of: s.showFilm) { _, _ in wantFilm() }
    }
}

/// What is going on at the playhead, one line for each row of the timeline.
/// The play position as text. It is a view of its own so that the buttons and menus beside it are not drawn again on every frame.
struct ClockLabel: View {
    @Environment(PlayClock.self) private var playClock
    var body: some View {
        Text(clock(playClock.time, decimals: 2)).font(Th.mono(13)).foregroundStyle(Th.fg).monospacedDigit()
            .frame(minWidth: 62, alignment: .trailing).fixedSize()
            .help("Play position (minutes:seconds)")
    }
}

struct NowPanel: View {
    @Environment(AppState.self) var s
    @Environment(SlowClock.self) private var slowClock      // draws this view again a few times a second as the video plays
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(s.visibleTracks) { tr in
                let e = s.transcript.events.last(where: { $0.track == tr.id && $0.t0 <= s.time + 0.0005 && $0.t1 > s.time })
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tr.id).font(Th.ui(13, .semibold)).foregroundStyle(Th.mut).frame(width: 92, alignment: .leading)
                    Text(e?.text ?? " ").font(Th.ui(13)).foregroundStyle(Th.fg)
                    Spacer(minLength: 0)
                }.lineLimit(1)
            }
        }
    }
}

// MARK: transcript

struct Fit: Equatable { var gutter: CGFloat; var size: CGFloat; var cols: Int; var narrow = false }   // cols: characters of talk on one row; narrow: no time column

/// Where the current line sits in the transcript's visible area.
struct CurrentRow: Equatable { var id: Int; var minY: CGFloat; var maxY: CGFloat }
final class RowBox { var row: CurrentRow? = nil }
struct CurrentRowKey: PreferenceKey {
    static var defaultValue: CurrentRow? = nil
    static func reduce(value: inout CurrentRow?, nextValue: () -> CurrentRow?) { if let n = nextValue() { value = n } }
}

struct TranscriptPane: View {
    @Environment(AppState.self) var s
    @State private var seen = RowBox()        // kept in a box, so that noting the position while scrolling does not redraw the transcript
    /// Gutter width and type size for the pane. Rows that are still too wide are wrapped, talk and conduct together (see LineRow).
    func fit(_ w: CGFloat) -> Fit {
        let r: CGFloat = 0.602 * 1.03
        let mc = CGFloat(max(40, s.showMondada ? s.transcript.maxChars : s.transcript.maxPlainChars))
        if !s.showStills {       // no pictures beside the lines: the text has the whole width
            let fs = min(12.5, max(11, (w - 39) / (mc * r))), cols = Int((w - 39) / (r * fs)) - 18
            if cols >= 44 || cols + 18 >= Int(mc) { return Fit(gutter: 0, size: fs, cols: max(16, cols)) }
            return Fit(gutter: 0, size: 10.5, cols: max(16, Int((w - 39) / (r * 10.5)) - 10), narrow: true)
        }
        if s.largeStills {       // large stills: up to 264 points wide, and never more than 45% of the pane; the text wraps beside them
            let gw = min(264, max(132, (w * 0.45).rounded()))
            let fs = min(12.5, max(11, (w - gw - 49) / (mc * r))), cols = Int((w - gw - 49) / (r * fs)) - 18
            if cols >= 40 || cols + 18 >= Int(mc) { return Fit(gutter: gw, size: fs, cols: max(16, cols)) }
            return Fit(gutter: gw, size: 10.5, cols: max(16, Int((w - gw - 49) / (r * 10.5)) - 10), narrow: true)
        }
        let f: (CGFloat) -> CGFloat = { (w - $0 - 49) / (mc * r) }
        var gw: CGFloat = 64
        if w >= 760, f(132) >= 10.5 { gw = 132 } else { for g in (w < 560 ? [CGFloat(64)] : [92, 64]) { gw = g; if f(g) >= 11.5 { break } } }
        let fs = min(12.5, max(11, f(gw)))
        let cols = Int((w - gw - 49) / (r * fs)) - 18
        if cols >= 44 || cols + 18 >= Int(mc) { return Fit(gutter: gw, size: fs, cols: max(16, cols)) }
        // a narrow pane: smaller stills, smaller type and no time column, so that more of each line fits before it wraps
        return Fit(gutter: 48, size: 10.5, cols: max(16, Int((w - 48 - 49) / (r * 10.5)) - 10), narrow: true)
    }
    var body: some View {
        GeometryReader { g in
            let ft = fit(g.size.width - 18 - 40)        // less the scroll bar strip and the side padding
            VStack(spacing: 0) {
                if s.genRunning { GenerateBar() }
                ScrollViewReader { proxy in
                    GeometryReader { port in
                        ScrollView(.vertical) {
                            content(ft).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .coordinateSpace(name: "transcript")
                        .onPreferenceChange(CurrentRowKey.self) { seen.row = $0 }
                        .onChange(of: s.current) { _, i in
                            // To keep scrolling to a minimum the highlight moves down the page. Only when the current line is not
                            // wholly in view does the transcript move, and then by a page: the current line goes to the top.
                            guard s.follow, let i else { return }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                                guard s.current == i else { return }
                                if let r = seen.row, r.id == i, r.minY >= 0, r.maxY <= port.size.height { return }
                                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(i, anchor: UnitPoint(x: 0, y: 0.03)) }
                            }
                        }
                    }
                }
            }
        }
        .background(Th.paper)
    }
    func content(_ ft: Fit) -> some View {
        // A lazy stack lays out rows only as they come into view, but with rows of very different heights (Mondada lines,
        // stills, wrapped talk) and the transcript following the video, SwiftUI's lazy layout could keep placing rows again and
        // again and hold the app at full speed (the beachball). A plain stack measures every row once; it is used up to 600 lines.
        RowStack(lazy: s.transcript.lines.count > 600) {
            if s.copied { Text("Copied.").font(Th.ui(13)).foregroundStyle(Th.mut).padding(.bottom, 4) }
            if s.videoURL != nil, !s.genRunning, s.genError != nil || s.transcript.lines.isEmpty { GeneratePanel() }
            ForEach(s.transcript.lines) { l in
                // each row is told exactly what it shows, and redrawn only when that changes (see LineRow)
                LineRow(s: s, line: l, isCurrent: s.current == l.id, fit: ft, mondada: s.showMondada, translation: s.showTranslation,
                        editing: s.editing == l.id, stills: l.figs.compactMap { s.transcript.stills[$0] }, rev: s.transcriptRev)
                    .equatable().id(l.id)
            }
            if !s.transcript.header.isEmpty {
                Rectangle().fill(Th.rule).frame(height: 1).padding(.top, 36)
                Text(s.transcript.header).font(Th.mono(min(12.5, ft.size + 1))).lineSpacing(2.5).foregroundStyle(Th.fg).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
        .padding(.top, 14).padding(.bottom, 60).padding(.horizontal, 20)
    }
}

/// The transcript's column of rows: a plain stack, or a lazy one for very long transcripts.
struct RowStack<Content: View>: View {
    let lazy: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        if lazy { LazyVStack(alignment: .leading, spacing: 0, content: content) }
        else { VStack(alignment: .leading, spacing: 0, content: content) }
    }
}

/// A transcript line cut into rows of at most `cols` characters. Talk and conduct are cut at the same column, so the symbols stay
/// under the words they belong to. A conduct description is not cut inside a word: the rest of the word moves to the next
/// row, and the talk and the other tiers are moved right by the same amount.
func wrapLine(talk srcTalk: String, rows srcRows: [TierRow], cols: Int) -> [(talk: String, rows: [TierRow])] {
    let talk = Array(srcTalk), rows = srcRows.map { Array($0.text) }
    let total = max(talk.count, rows.map { $0.count }.max() ?? 0), n = max(16, cols)
    if total <= n { return [(srcTalk, srcRows)] }
    func cut(_ a: [Character], _ i: Int, _ j: Int) -> String { i >= a.count || j <= i ? "" : String(a[i..<min(j, a.count)]) }
    func free(_ a: [Character], _ c: Int) -> Bool { c >= a.count || c <= 0 || a[c] == " " || a[c] == "-" || a[c - 1] == " " || a[c - 1] == "-" }
    func spaces(_ k: Int) -> String { String(repeating: " ", count: max(0, k)) }
    var out: [(talk: String, rows: [TierRow])] = []
    var i = 0
    var at = Array(repeating: 0, count: rows.count)        // where each tier's next row starts (at or a little before i)
    while i < total {
        let k = at.map { i - $0 }.max() ?? 0               // the shift of this row
        var j = min(total, i + max(8, n - k))
        if j < total {
            var c = j
            while c > i + (j - i) / 2 { if c >= talk.count || talk[c] == " " { j = c; break }; c -= 1 }
        }
        var rr: [TierRow] = []
        var next = at
        for (x, r) in rows.enumerated() {
            var b = j
            if j < total, !free(r, j) {
                var c = j
                while c > max(at[x], j - 14), !free(r, c) { c -= 1 }
                if c > at[x], free(r, c) { b = c }
            }
            let t = spaces(k - (i - at[x])) + cut(r, at[x], b)
            if !t.trimmingCharacters(in: .whitespaces).isEmpty { rr.append(TierRow(who: srcRows[x].who, text: t)) }
            next[x] = j >= total ? total : b
        }
        out.append((spaces(k) + cut(talk, i, j), rr))
        at = next
        i = j
    }
    return out
}

/// Plain text cut into rows of at most `cols` characters, at spaces.
func wrapWords(_ s: String, cols: Int) -> [String] {
    var out: [String] = [], cur = ""
    for w in s.split(separator: " ") {
        if !cur.isEmpty, cur.count + 1 + w.count > max(8, cols) { out.append(cur); cur = String(w) } else { cur += (cur.isEmpty ? "" : " ") + w }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

/// One line of the transcript. It does not watch the window's state: every change to that (the play position, the current
/// line, a thumbnail arriving) would otherwise redraw every line, and on a long Mondada transcript that held the app during a
/// scrub. It is redrawn when its own inputs change, as compared below.
struct LineRow: View, Equatable {
    let s: AppState                       // for what a click does; not watched
    let line: TLine
    let isCurrent: Bool
    let fit: Fit
    let mondada: Bool
    let translation: Bool
    let editing: Bool
    let stills: [Still]
    let rev: Int                          // the transcript's revision: a new one may have changed this line's text
    static func == (a: LineRow, b: LineRow) -> Bool {
        a.line.id == b.line.id && a.rev == b.rev && a.isCurrent == b.isCurrent && a.fit == b.fit && a.mondada == b.mondada
            && a.translation == b.translation && a.editing == b.editing && a.stills.map(\.id) == b.stills.map(\.id)
    }
    @State private var hover = false
    func pad(_ t: String, _ n: Int) -> String { t.count >= n ? t : t + String(repeating: " ", count: n - t.count) }
    func lead(_ t: String, _ n: Int) -> String { t.count >= n ? t : String(repeating: " ", count: n - t.count) + t }
    /// The line cut to the pane's width, each part with its gloss rows and its conduct rows. Worked out once per drawing
    /// (the row is drawn again only when its inputs change), not once for each place the body reads it.
    struct Part { var talk: String; var gloss: [TierRow]; var conduct: [TierRow] }
    var parts: [Part] {
        wrapLine(talk: mondada ? line.talk : line.plainTalk, rows: mondada ? line.rows : [], cols: fit.cols).map { p in
            Part(talk: p.talk, gloss: p.rows.filter { Transcript.glossLabels.contains($0.who) },
                 conduct: p.rows.filter { !Transcript.glossLabels.contains($0.who) })
        }
    }
    var body: some View {
        let parts = self.parts
        VStack(alignment: .leading, spacing: 0) {
            if let h = line.heading {
                (Text(h).font(Th.ui(15, .semibold)).foregroundColor(Th.fg) + Text(" " + line.headingSpan).font(Th.ui(15)).foregroundColor(Th.mut))
                    .padding(.leading, fit.gutter + 16).padding(.top, 26).padding(.bottom, 8)
            }
            if editing { LineEditor(fit: fit) } else {
            HStack(alignment: .top, spacing: 10) {
                if fit.gutter > 0 {
                    VStack(alignment: .trailing, spacing: 4) {
                        ForEach(stills) { st in ThumbView(s: s, still: st, width: fit.gutter - 4) }
                    }.frame(width: fit.gutter, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: fit.size * 0.38 - 2.5) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { k, p in
                        if k == 0 {
                            (Text(fit.narrow ? "" : lead(clock(line.t0), 6) + "  ").foregroundColor(Th.mut.opacity(0.75))
                             + Text(pad(line.num, 4) + pad(line.spk, 6) + p.talk).foregroundColor(Th.fg))
                        } else {
                            Text(String(repeating: " ", count: fit.narrow ? 10 : 18) + p.talk).foregroundColor(Th.fg)
                        }
                        // a word-by-word gloss comes first, then the translation in italics, then the conduct (the usual three-line order)
                        ForEach(Array(p.gloss.enumerated()), id: \.offset) { _, r in
                            Text(String(repeating: " ", count: fit.narrow ? 4 : 12) + pad(r.who, 6) + r.text).foregroundColor(Th.tier)
                        }
                        if k == parts.count - 1, translation, !line.translation.isEmpty {
                            ForEach(Array(wrapWords(line.translation, cols: fit.cols).enumerated()), id: \.offset) { _, row in
                                Text(String(repeating: " ", count: fit.narrow ? 10 : 18) + row).font(Font.custom("Menlo-Italic", size: fit.size)).foregroundColor(Th.fg)
                            }
                        }
                        ForEach(Array(p.conduct.enumerated()), id: \.offset) { _, r in
                            Text(String(repeating: " ", count: fit.narrow ? 4 : 12) + pad(r.who, 6) + r.text).foregroundColor(Th.tier)
                        }
                    }
                }
                .font(Th.mono(fit.size))
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3).padding(.leading, 6).padding(.trailing, 8)
            .background(isCurrent ? Th.cur : (hover ? Th.panel : Color.clear))
            .background(GeometryReader { g in
                Color.clear.preference(key: CurrentRowKey.self, value: isCurrent ? CurrentRow(id: line.id, minY: g.frame(in: .named("transcript")).minY, maxY: g.frame(in: .named("transcript")).maxY) : nil)
            })
            .overlay(alignment: .leading) { Rectangle().fill(isCurrent ? Th.acc : Color.clear).frame(width: 3) }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture { s.seekLine(line.id) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { s.beginEdit(line) })
            .help(clock(line.t0, decimals: 2) + ". Double-click to edit this line.")
            }
        }
    }
}

struct ThumbView: View {
    let s: AppState                       // for clicks and the picture cache; not watched
    let still: Still
    let width: CGFloat
    @State private var img: NSImage? = nil
    @State private var big = false
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let img {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Th.b4).frame(height: width * 0.56)
            }
            Text("#\(still.id)").font(Th.mono(10)).foregroundColor(.white)
                .padding(.horizontal, 3).background(Color.black.opacity(0.62))
        }
        .frame(width: width)
        .overlay(Rectangle().stroke(big ? Th.fg : Th.rule, lineWidth: 1))
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { s.zoomOn(still) })
        .simultaneousGesture(TapGesture().onEnded { s.seek(still.t) })
        .onHover { big = $0 }
        .popover(isPresented: $big, arrowEdge: .leading) {
            if let img {
                VStack(alignment: .leading, spacing: 6) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 520, maxHeight: 420)
                    Text("fig.\(still.id), \(clock(still.t)). \(still.caption)").font(Th.ui(12)).foregroundStyle(Th.mut).frame(maxWidth: 520, alignment: .leading)
                }.padding(10)
            }
        }
        .task(id: still.id) { img = await s.thumbs.image(for: still, sourceSize: s.transcript.sourceSize) }
    }
}

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PDFKit

// Printing the transcript, or saving it as a PDF, with the stills under the lines they belong to.
// What goes in is chosen in the export window (ExportSheet), which shows the pages before they are saved or printed.

/// What a printed or saved transcript holds.
struct ExportOptions: Hashable {
    var mondada = true, stills = true, largeStills = false, translation = true, notes = true, times = true
    var markedOnly = false                  // only the lines between the In and Out marks
    var faces = FaceCover.none
    var replaceNames = false
    var nameText = ""                       // "Anna = Person 1", one to a line
}

extension AppState {
    /// A still at print size with its number drawn in the corner, as in the viewer. It is kept as a JPEG at about 2.2 times
    /// the printed size, so that a PDF with many stills stays small.
    private func labelled(_ img: NSImage, _ n: Int, size: CGSize) -> NSImage {
        let pw = max(8, Int(size.width * 2.2)), ph = max(8, Int(size.height * 2.2))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pw, pixelsHigh: ph, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return img }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: pw, height: ph))
        let fs = max(16, CGFloat(ph) * 0.06)
        let text = NSAttributedString(string: "#\(n)", attributes: [.font: NSFont(name: "Menlo", size: fs) ?? NSFont.monospacedSystemFont(ofSize: fs, weight: .regular), .foregroundColor: NSColor.white])
        let sz = text.size()
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSRect(x: 0, y: 0, width: sz.width + fs * 0.6, height: sz.height).fill()
        text.draw(at: NSPoint(x: fs * 0.3, y: 0))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]), let out = NSImage(data: data) else { return img }
        out.size = size
        return out
    }

    /// The whole transcript as laid-out text for a page of the given width.
    @MainActor func printText(width: CGFloat, options o: ExportOptions) async -> NSAttributedString {
        let t = transcript
        let mondada = o.mondada
        let pairs = o.replaceNames ? Anonymise.pairs(o.nameText) : []
        func nm(_ x: String) -> String { pairs.isEmpty ? x : Anonymise.replace(x, pairs) }
        var lines = t.lines
        if o.markedOnly, let a = inPoint, let b = outPoint, b > a { lines = lines.filter { $0.t0 >= a - 0.001 && $0.t0 < b } }
        let mc = CGFloat(max(40, mondada ? t.maxChars : t.maxPlainChars))
        let size = min(10, max(7.5, width / (0.602 * mc)))
        let cols = max(16, Int(width / (0.602 * size)) - 18)
        let mono = NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        func ui(_ s: CGFloat, bold: Bool = false) -> NSFont { NSFont(name: bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: s) ?? NSFont.systemFont(ofSize: s, weight: bold ? .bold : .regular) }
        let ink = NSColor.black, grey = NSColor(white: 0.36, alpha: 1), faint = NSColor(white: 0.5, alpha: 1)
        func para(before: CGFloat = 0, after: CGFloat = 0, indent: CGFloat = 0) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle(); p.lineSpacing = 1.2; p.paragraphSpacingBefore = before; p.paragraphSpacing = after
            p.firstLineHeadIndent = indent; p.headIndent = indent; p.lineBreakMode = .byWordWrapping
            return p
        }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        func lead(_ s: String, _ n: Int) -> String { s.count >= n ? s : String(repeating: " ", count: n - s.count) + s }
        let out = NSMutableAttributedString()
        func add(_ s: String, _ font: NSFont, _ colour: NSColor, _ p: NSParagraphStyle) { out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: p])) }

        add((videoURL?.lastPathComponent ?? "Transcript") + "\n", ui(14, bold: true), ink, para(after: 8))
        let indent = 18 * 0.602 * size
        let stillH: CGFloat = o.largeStills ? 170 : 96
        for src in lines {
            var l = src
            if !pairs.isEmpty {
                (l.talk, l.rows) = Anonymise.replace(talk: l.talk, rows: l.rows, pairs)
                l.plainTalk = nm(l.plainTalk); l.translation = nm(l.translation)
                let inner = l.spk.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                if let hit = pairs.first(where: { $0.0.caseInsensitiveCompare(inner) == .orderedSame }) {
                    let short = String(hit.1.uppercased().filter { !$0.isWhitespace }.prefix(l.spk.hasPrefix("(") ? 3 : 4))
                    l.spk = l.spk.hasPrefix("(") ? "(\(short))" : short
                }
            }
            if let h = l.heading {
                add(nm(h), ui(11, bold: true), ink, para(before: 14, after: 5))
                add("  " + l.headingSpan + "\n", ui(11), faint, para(before: 14, after: 5))
            }
            let parts = wrapLine(talk: mondada ? l.talk : l.plainTalk, rows: mondada ? l.rows : [], cols: cols)
            for (k, p) in parts.enumerated() {
                if k == 0 {
                    add(o.times ? lead(clock(l.t0), 6) + "  " : String(repeating: " ", count: 8), mono, faint, para())
                    add(pad(l.num, 4) + pad(l.spk, 6) + p.talk + "\n", mono, ink, para())
                } else {
                    add(String(repeating: " ", count: 18) + p.talk + "\n", mono, ink, para())
                }
                for r in p.rows where Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
                if k == parts.count - 1, o.translation, !l.translation.isEmpty {
                    let italic = NSFont(name: "Menlo-Italic", size: size) ?? mono
                    for row in wrapWords(l.translation, cols: cols) { add(String(repeating: " ", count: 18) + row + "\n", italic, ink, para()) }
                }
                for r in p.rows where !Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
            }
            if o.stills {
                var captions: [String] = []
                var any = false
                for n in l.figs {
                    guard let st = t.stills[n], var img = await thumbs.image(for: st, sourceSize: t.sourceSize), img.size.height > 0 else { continue }
                    if o.faces != .none {
                        let key = "\(o.faces.rawValue)-\(n)-\(videoURL?.path ?? "")"
                        if let c = coverCache[key] { img = c } else {
                            let plain = img, mode = o.faces
                            let done = await Task.detached(priority: .userInitiated) { Anonymise.cover(plain, mode) }.value
                            coverCache[key] = done; img = done
                        }
                    }
                    let h = stillH, w = min(width - indent, h * img.size.width / img.size.height)
                    let a = NSTextAttachment()
                    let box = CGSize(width: w, height: w * img.size.height / img.size.width)
                    a.image = labelled(img, n, size: box)
                    a.bounds = CGRect(origin: .zero, size: box)
                    let s = NSMutableAttributedString(attachment: a)
                    s.addAttribute(.paragraphStyle, value: para(before: 4, after: 2, indent: indent), range: NSRange(location: 0, length: s.length))
                    out.append(s)
                    add("  ", mono, ink, para(before: 4, after: 2, indent: indent))
                    if !st.caption.isEmpty { captions.append("fig.\(n)  \(nm(st.caption))") }
                    any = true
                }
                if any {
                    add("\n", mono, ink, para(before: 4, after: 2, indent: indent))
                    for c in captions { add(c + "\n", ui(8), grey, para(after: 1, indent: indent)) }
                    add("\n", ui(4), ink, para())
                }
            }
        }
        if o.notes, !t.header.isEmpty {
            add("\nNotes and conventions\n", ui(11, bold: true), ink, para(before: 18, after: 5))
            add(nm(t.header) + "\n", NSFont(name: "Menlo", size: min(size, 8)) ?? mono, ink, para())
        }
        return out
    }

    /// Prints the transcript, or with a file address saves it there as a PDF without the print dialogue.
    /// The export choices as the window is set now.
    var viewOptions: ExportOptions {
        ExportOptions(mondada: showMondada, stills: showStills, largeStills: largeStills, translation: showTranslation)
    }

    @MainActor func printTranscript(toPDF url: URL? = nil, options: ExportOptions? = nil) async {
        guard !transcript.lines.isEmpty else { return }
        let options = options ?? viewOptions
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.leftMargin = 50; info.rightMargin = 50; info.topMargin = 50; info.bottomMargin = 54
        info.horizontalPagination = .fit; info.verticalPagination = .automatic
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let text = await printText(width: width - 10, options: options)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
        tv.appearance = NSAppearance(named: .aqua)
        tv.drawsBackground = true; tv.backgroundColor = .white
        tv.textContainerInset = NSSize(width: 0, height: 0)
        tv.textContainer?.lineFragmentPadding = 5
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.textStorage?.setAttributedString(text)
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            lm.ensureLayout(for: tc)
            tv.setFrameSize(NSSize(width: width, height: ceil(lm.usedRect(for: tc).height) + 4))
        }
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let op = NSPrintOperation(view: tv, printInfo: info)
        op.jobTitle = videoURL?.deletingPathExtension().lastPathComponent ?? "Transcript"
        op.showsPrintPanel = url == nil
        op.showsProgressPanel = url == nil
        op.run()
    }

    /// Asks where, and saves the transcript there as a PDF.
    func savePDF(options: ExportOptions) {
        guard let video = videoURL, !transcript.lines.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "Save the transcript as a PDF"
        panel.directoryURL = video.deletingLastPathComponent()
        panel.nameFieldStringValue = video.deletingPathExtension().lastPathComponent + " transcript.pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let out = panel.url else { return }
        Task { @MainActor in await self.printTranscript(toPDF: out, options: options) }
    }
}

/// A page view of a PDF file.
struct PDFPreview: NSViewRepresentable {
    let url: URL?
    let stamp: Int
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = NSColor(white: 0.55, alpha: 1)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        guard context.coordinator.stamp != stamp else { return }
        context.coordinator.stamp = stamp
        let keep = v.currentPage.flatMap { v.document?.index(for: $0) } ?? 0
        v.document = url.flatMap { PDFDocument(url: $0) }
        if let d = v.document, keep > 0, keep < d.pageCount, let pg = d.page(at: keep) { v.go(to: pg) }
    }
    final class Coordinator { var stamp = -1 }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

/// File > Export Transcript: choose what goes in, see the pages, then save a PDF or print.
struct ExportSheet: View {
    @EnvironmentObject var s: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var o = ExportOptions()
    @State private var preview: URL? = nil
    @State private var stamp = 0
    @State private var busy = false
    @State private var pages = 0
    @State private var ready = false
    private var hasMarks: Bool { if let a = s.inPoint, let b = s.outPoint { return b > a } else { return false } }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Export transcript").font(.title3.bold())
                    Group {
                        Text("What goes in").font(.headline).padding(.top, 4)
                        Toggle("Mondada conduct lines", isOn: $o.mondada)
                        Toggle("Stills", isOn: $o.stills)
                        Toggle("Large stills", isOn: $o.largeStills).disabled(!o.stills).padding(.leading, 18)
                        Toggle("Translation lines", isOn: $o.translation)
                        Toggle("Times", isOn: $o.times)
                        Toggle("Notes and conventions at the end", isOn: $o.notes)
                        Toggle("Only the lines between the In and Out marks", isOn: $o.markedOnly).disabled(!hasMarks)
                        if !hasMarks { Text("Set In and Out marks in the main window to export a part.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    Divider()
                    Group {
                        Text("Hide who it is").font(.headline)
                        Picker("People in the stills", selection: $o.faces) { ForEach(FaceCover.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.radioGroup).disabled(!o.stills)
                        Text("Worked out on this Mac. Check every still in the preview: a person who is small, turned away or partly hidden can be missed. Clothes, build and the place still show.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Toggle("Replace names in the talk, captions and notes", isOn: $o.replaceNames)
                        TextEditor(text: $o.nameText).font(.system(size: 12, design: .monospaced)).frame(height: 96)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.4))).disabled(!o.replaceNames)
                        HStack {
                            Button("Find Names") { findNames() }.disabled(!o.replaceNames)
                            Text("One to a line: Anna = Person 1").font(.callout).foregroundStyle(.secondary)
                        }
                        Text("The list is yours to check: the Mac suggests names it finds, misses some, and suggests some words that are not names. The video and the transcript file are not changed.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(18)
            }.frame(width: 330)
            Divider()
            VStack(spacing: 0) {
                ZStack {
                    PDFPreview(url: preview, stamp: stamp)
                    if busy { ProgressView(o.faces == .none ? "Making the pages" : "Making the pages and covering people in the stills").padding(14).background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial)) }
                }
                Divider()
                HStack {
                    Text(pages > 0 ? "\(pages) page\(pages == 1 ? "" : "s")" : "").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Print…") { let x = o; dismiss(); Task { @MainActor in await s.printTranscript(options: x) } }.disabled(busy)
                    Button("Save PDF…") { let x = o; dismiss(); s.savePDF(options: x) }.keyboardShortcut(.defaultAction).disabled(busy)
                }.padding(12)
            }.frame(minWidth: 560, minHeight: 640)
        }
        .frame(minWidth: 900, idealWidth: 1020, minHeight: 660, idealHeight: 760)
        .onAppear { o = s.viewOptions; o.markedOnly = false; ready = true }
        .task(id: o) {
            guard ready else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)        // wait until the choices have stopped changing
            if Task.isCancelled { return }
            busy = true
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("chil-preview-\(ProcessInfo.processInfo.processIdentifier).pdf")
            await s.printTranscript(toPDF: url, options: o)
            if Task.isCancelled { busy = false; return }
            preview = url; stamp += 1; pages = PDFDocument(url: url)?.pageCount ?? 0
            busy = false
        }
    }

    private func findNames() {
        let text = s.transcript.lines.map { $0.plainTalk.isEmpty ? $0.talk : $0.plainTalk }.joined(separator: ". ") + ". " + s.transcript.header
        let have = Set(Anonymise.pairs(o.nameText).map { $0.0.lowercased() })
        let found = Anonymise.names(in: text).filter { !have.contains($0.lowercased()) }
        var n = Anonymise.pairs(o.nameText).count
        let add = found.map { name -> String in n += 1; return "\(name) = Person \(n)" }
        if !add.isEmpty { o.nameText = (o.nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : o.nameText.trimmingCharacters(in: .whitespacesAndNewlines) + "\n") + add.joined(separator: "\n") }
    }
}

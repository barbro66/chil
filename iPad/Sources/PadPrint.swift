import SwiftUI
import UIKit
import PDFKit

// The transcript as a PDF, with the stills under the lines they belong to, as in the Mac app's export.
// The sheet shows the pages; Share sends the PDF on (Save to Files, Print, Mail, AirDrop), Save puts it beside the clip.

struct PadExportOptions: Hashable {
    var mondada = true, stills = true, largeStills = false, translation = true, notes = true, times = true
}

/// A transcript line cut into rows of at most `cols` characters (the same as the Mac app's).
func wrapLine(talk srcTalk: String, rows srcRows: [TierRow], cols: Int) -> [(talk: String, rows: [TierRow])] {
    let talk = Array(srcTalk), rows = srcRows.map { Array($0.text) }
    let total = max(talk.count, rows.map { $0.count }.max() ?? 0), n = max(16, cols)
    if total <= n { return [(srcTalk, srcRows)] }
    func cut(_ a: [Character], _ i: Int, _ j: Int) -> String { i >= a.count || j <= i ? "" : String(a[i..<min(j, a.count)]) }
    func free(_ a: [Character], _ c: Int) -> Bool { c >= a.count || c <= 0 || a[c] == " " || a[c] == "-" || a[c - 1] == " " || a[c - 1] == "-" }
    func spaces(_ k: Int) -> String { String(repeating: " ", count: max(0, k)) }
    var out: [(talk: String, rows: [TierRow])] = []
    var i = 0
    var at = Array(repeating: 0, count: rows.count)
    while i < total {
        let k = at.map { i - $0 }.max() ?? 0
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

func wrapWords(_ s: String, cols: Int) -> [String] {
    var out: [String] = [], cur = ""
    for w in s.split(separator: " ") {
        if !cur.isEmpty, cur.count + 1 + w.count > max(8, cols) { out.append(cur); cur = String(w) } else { cur += (cur.isEmpty ? "" : " ") + w }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
}

extension PadState {
    /// A still at print size with its number in the corner, kept as a JPEG at about 2.2 times the printed size.
    private func labelled(_ img: UIImage, _ n: Int, size: CGSize) -> UIImage {
        let px = CGSize(width: max(8, size.width * 2.2), height: max(8, size.height * 2.2))
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let out = UIGraphicsImageRenderer(size: px, format: f).image { _ in
            img.draw(in: CGRect(origin: .zero, size: px))
            let fs = max(16, px.height * 0.06)
            let text = NSAttributedString(string: "#\(n)", attributes: [.font: UIFont(name: "Menlo", size: fs) ?? .monospacedSystemFont(ofSize: fs, weight: .regular), .foregroundColor: UIColor.white])
            let sz = text.size()
            UIColor.black.withAlphaComponent(0.62).setFill()
            UIRectFill(CGRect(x: 0, y: px.height - sz.height, width: sz.width + fs * 0.6, height: sz.height))
            text.draw(at: CGPoint(x: fs * 0.3, y: px.height - sz.height))
        }
        guard let d = out.jpegData(compressionQuality: 0.8), let j = UIImage(data: d) else { return out }
        return j
    }

    func printText(width: CGFloat, options o: PadExportOptions) -> NSAttributedString {
        let t = transcript
        let mc = CGFloat(max(40, o.mondada ? t.maxChars : t.maxPlainChars))
        let size = min(10, max(7.5, width / (0.602 * mc)))
        let cols = max(16, Int(width / (0.602 * size)) - 18)
        let mono = UIFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        func ui(_ s: CGFloat, bold: Bool = false) -> UIFont { UIFont(name: bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: s) ?? .systemFont(ofSize: s, weight: bold ? .bold : .regular) }
        let ink = UIColor.black, grey = UIColor(white: 0.36, alpha: 1), faint = UIColor(white: 0.5, alpha: 1)
        func para(before: CGFloat = 0, after: CGFloat = 0, indent: CGFloat = 0) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle(); p.lineSpacing = 1.2; p.paragraphSpacingBefore = before; p.paragraphSpacing = after
            p.firstLineHeadIndent = indent; p.headIndent = indent; p.lineBreakMode = .byWordWrapping
            return p
        }
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        func lead(_ s: String, _ n: Int) -> String { s.count >= n ? s : String(repeating: " ", count: n - s.count) + s }
        let out = NSMutableAttributedString()
        func add(_ s: String, _ font: UIFont, _ colour: UIColor, _ p: NSParagraphStyle) { out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: p])) }

        add((videoURL?.lastPathComponent ?? "Transcript") + "\n", ui(14, bold: true), ink, para(after: 8))
        let indent = 18 * 0.602 * size
        let stillH: CGFloat = o.largeStills ? 170 : 96
        for l in t.lines {
            if let h = l.heading {
                add(h, ui(11, bold: true), ink, para(before: 14, after: 5))
                add("  " + l.headingSpan + "\n", ui(11), faint, para(before: 14, after: 5))
            }
            let parts = wrapLine(talk: o.mondada ? l.talk : l.plainTalk, rows: o.mondada ? l.rows : [], cols: cols)
            for (k, p) in parts.enumerated() {
                if k == 0 {
                    add(o.times ? lead(ChilPad.clock(l.t0), 6) + "  " : String(repeating: " ", count: 8), mono, faint, para())
                    add(pad(l.num, 4) + pad(l.spk, 6) + p.talk + "\n", mono, ink, para())
                } else {
                    add(String(repeating: " ", count: 18) + p.talk + "\n", mono, ink, para())
                }
                for r in p.rows where Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
                if k == parts.count - 1, o.translation, !l.translation.isEmpty {
                    let italic = UIFont(name: "Menlo-Italic", size: size) ?? mono
                    for row in wrapWords(l.translation, cols: cols) { add(String(repeating: " ", count: 18) + row + "\n", italic, ink, para()) }
                }
                for r in p.rows where !Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
            }
            if o.stills {
                var captions: [String] = []
                var any = false
                for n in l.figs {
                    guard let st = t.stills[n], let img = stills[n], img.size.height > 0 else { continue }
                    let w = min(width - indent, stillH * img.size.width / img.size.height)
                    let box = CGSize(width: w, height: w * img.size.height / img.size.width)
                    let a = NSTextAttachment()
                    a.image = labelled(img, n, size: box)
                    a.bounds = CGRect(origin: .zero, size: box)
                    let s = NSMutableAttributedString(attachment: a)
                    s.addAttribute(.paragraphStyle, value: para(before: 4, after: 2, indent: indent), range: NSRange(location: 0, length: s.length))
                    out.append(s)
                    add("  ", mono, ink, para(before: 4, after: 2, indent: indent))
                    if !st.caption.isEmpty { captions.append("fig.\(n)  \(st.caption)") }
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
            add(t.header + "\n", UIFont(name: "Menlo", size: min(size, 8)) ?? mono, ink, para())
        }
        return out
    }

    /// Lays the transcript out on A4 pages and writes the PDF. Returns the number of pages.
    @discardableResult
    func writePDF(to url: URL, options: PadExportOptions) throws -> Int {
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let inset = UIEdgeInsets(top: 50, left: 50, bottom: 54, right: 50)
        let body = CGSize(width: page.width - inset.left - inset.right, height: page.height - inset.top - inset.bottom)
        let storage = NSTextStorage(attributedString: printText(width: body.width - 10, options: options))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = []
        repeat {
            let c = NSTextContainer(size: body); c.lineFragmentPadding = 5
            layout.addTextContainer(c); containers.append(c)
            layout.ensureLayout(for: c)
        } while NSMaxRange(layout.glyphRange(for: containers.last!)) < layout.numberOfGlyphs && containers.count < 2000
        let meta: [String: Any] = [kCGPDFContextTitle as String: videoURL?.deletingPathExtension().lastPathComponent ?? "Transcript", kCGPDFContextCreator as String: "Chil"]
        let f = UIGraphicsPDFRendererFormat(); f.documentInfo = meta
        try UIGraphicsPDFRenderer(bounds: page, format: f).writePDF(to: url) { ctx in
            for c in containers {
                let r = layout.glyphRange(for: c)
                if r.length == 0 { continue }
                ctx.beginPage()
                let origin = CGPoint(x: inset.left, y: inset.top)
                layout.drawBackground(forGlyphRange: r, at: origin)
                layout.drawGlyphs(forGlyphRange: r, at: origin)
            }
        }
        return containers.filter { layout.glyphRange(for: $0).length > 0 }.count
    }
}

struct PDFPreview: UIViewRepresentable {
    let url: URL?
    let stamp: Int
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = UIColor(white: 0.55, alpha: 1)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {
        guard context.coordinator.stamp != stamp else { return }
        context.coordinator.stamp = stamp
        v.document = url.flatMap { PDFDocument(url: $0) }
    }
    final class Coordinator { var stamp = -1 }
    func makeCoordinator() -> Coordinator { Coordinator() }
}

/// Export PDF: choose what goes in, see the pages, then share or save.
struct ExportSheet: View {
    @EnvironmentObject var s: PadState
    @Environment(\.dismiss) private var dismiss
    @State private var o = PadExportOptions()
    @State private var url: URL? = nil
    @State private var stamp = 0
    @State private var pages = 0
    @State private var busy = false
    @State private var note: String? = nil
    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                Form {
                    Section("What goes in") {
                        Toggle("Mondada conduct lines", isOn: $o.mondada)
                        Toggle("Stills", isOn: $o.stills)
                        Toggle("Large stills", isOn: $o.largeStills).disabled(!o.stills)
                        Toggle("Translation lines", isOn: $o.translation)
                        Toggle("Times", isOn: $o.times)
                        Toggle("Notes and conventions at the end", isOn: $o.notes)
                    }
                    if s.stills.count < s.transcript.stills.count {
                        Text("Some stills are still being cut from the video; they appear once ready.").font(Th.ui(13)).foregroundStyle(Th.mut)
                    }
                    if let note { Text(note).font(Th.ui(13)).foregroundStyle(Th.mut) }
                }
                .frame(width: 320)
                Divider()
                ZStack {
                    PDFPreview(url: url, stamp: stamp)
                    if busy { ProgressView("Making the pages").padding(14).background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial)) }
                }
            }
            .navigationTitle(pages > 0 ? "Export PDF: \(pages) page\(pages == 1 ? "" : "s")" : "Export PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Save Beside Clip") { saveBeside() }.disabled(url == nil || busy)
                    if let url { ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }.disabled(busy) }
                }
            }
            .task(id: o) { await make() }
            .task(id: s.stills.count) { if s.stills.count > 0 { await make() } }
        }
    }
    private func make() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        if Task.isCancelled { return }
        busy = true
        let name = (s.videoURL?.deletingPathExtension().lastPathComponent ?? "Transcript") + " transcript.pdf"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(name)
        do { pages = try s.writePDF(to: out, options: o); url = out; stamp += 1 } catch { note = "The PDF could not be made: \(error.localizedDescription)" }
        busy = false
    }
    private func saveBeside() {
        guard let url, let v = s.videoURL else { return }
        let dest = v.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: url, to: dest)
            note = "Saved as \(dest.lastPathComponent) beside the clip."
        } catch { note = "It could not be saved there: \(error.localizedDescription)" }
    }
}

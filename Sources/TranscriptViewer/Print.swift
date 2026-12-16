import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Printing the transcript, or saving it as a PDF, with the stills under the lines they belong to.
// What is printed follows the View options: Mondada Transcript, Stills and Large Stills.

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
    @MainActor func printText(width: CGFloat) async -> NSAttributedString {
        let t = transcript
        let mondada = showMondada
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
        let stillH: CGFloat = largeStills ? 170 : 96
        for l in t.lines {
            if let h = l.heading {
                add(h, ui(11, bold: true), ink, para(before: 14, after: 5))
                add("  " + l.headingSpan + "\n", ui(11), faint, para(before: 14, after: 5))
            }
            let parts = wrapLine(talk: mondada ? l.talk : l.plainTalk, rows: mondada ? l.rows : [], cols: cols)
            for (k, p) in parts.enumerated() {
                if k == 0 {
                    add(lead(clock(l.t0), 6) + "  ", mono, faint, para())
                    add(pad(l.num, 4) + pad(l.spk, 6) + p.talk + "\n", mono, ink, para())
                } else {
                    add(String(repeating: " ", count: 18) + p.talk + "\n", mono, ink, para())
                }
                for r in p.rows where Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
                if k == parts.count - 1, showTranslation, !l.translation.isEmpty {
                    let italic = NSFont(name: "Menlo-Italic", size: size) ?? mono
                    for row in wrapWords(l.translation, cols: cols) { add(String(repeating: " ", count: 18) + row + "\n", italic, ink, para()) }
                }
                for r in p.rows where !Transcript.glossLabels.contains(r.who) { add(String(repeating: " ", count: 12) + pad(r.who, 6) + r.text + "\n", mono, grey, para()) }
            }
            if showStills {
                var captions: [String] = []
                var any = false
                for n in l.figs {
                    guard let st = t.stills[n], let img = await thumbs.image(for: st, sourceSize: t.sourceSize), img.size.height > 0 else { continue }
                    let h = stillH, w = min(width - indent, h * img.size.width / img.size.height)
                    let a = NSTextAttachment()
                    let box = CGSize(width: w, height: w * img.size.height / img.size.width)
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
        if !t.header.isEmpty {
            add("\nNotes and conventions\n", ui(11, bold: true), ink, para(before: 18, after: 5))
            add(t.header + "\n", NSFont(name: "Menlo", size: min(size, 8)) ?? mono, ink, para())
        }
        return out
    }

    /// Prints the transcript, or with a file address saves it there as a PDF without the print dialogue.
    @MainActor func printTranscript(toPDF url: URL? = nil) async {
        guard !transcript.lines.isEmpty else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.leftMargin = 50; info.rightMargin = 50; info.topMargin = 50; info.bottomMargin = 54
        info.horizontalPagination = .fit; info.verticalPagination = .automatic
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let text = await printText(width: width - 10)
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
    func savePDF() {
        guard let video = videoURL, !transcript.lines.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "Save the transcript as a PDF"
        panel.directoryURL = video.deletingLastPathComponent()
        panel.nameFieldStringValue = video.deletingPathExtension().lastPathComponent + " transcript.pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let out = panel.url else { return }
        Task { @MainActor in await self.printTranscript(toPDF: out) }
    }
}

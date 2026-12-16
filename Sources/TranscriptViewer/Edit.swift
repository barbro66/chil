import SwiftUI
import AppKit

/// Light editing in place: a double click on a line opens its lines of the file (time, number, speaker, talk and the rows of
/// conduct under it) in a small editor. Saving writes them back to the transcript file, which is then read again.
extension AppState {
    private func fileLines(_ side: URL) -> [String]? {
        guard let text = Transcript.read(side) else { return nil }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }
    /// The lines of the file that belong to one line of talk: its own line, and the rows that follow it up to the next blank line, timed line, heading or data line.
    private func span(of line: TLine, in lines: [String]) -> Range<Int>? {
        guard line.src >= 0, line.src < lines.count else { return nil }
        var end = line.src + 1
        while end < lines.count {
            let l = lines[end]
            if l.trimmingCharacters(in: .whitespaces).isEmpty || !(l.hasPrefix(" ") || l.hasPrefix("\t")) { break }
            if l.range(of: "^\\s{0,6}\\d+:\\d{1,2}", options: .regularExpression) != nil { break }
            end += 1
        }
        return line.src..<end
    }

    func beginEdit(_ line: TLine) {
        guard !genRunning, let side = sidecarURL, let lines = fileLines(side), let r = span(of: line, in: lines) else { return }
        player.pause()
        editOriginal = Array(lines[r]); editStart = r.lowerBound
        editText = editOriginal.joined(separator: "\n")
        editing = line.id
    }

    func cancelEdit() { editing = nil; editText = ""; editOriginal = [] }

    func commitEdit() {
        guard editing != nil, let side = sidecarURL else { return }
        var new = editText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ").components(separatedBy: "\n")
        while let l = new.last, l.trimmingCharacters(in: .whitespaces).isEmpty { new.removeLast() }
        if new == editOriginal { cancelEdit(); return }
        guard var lines = fileLines(side), editStart + editOriginal.count <= lines.count, Array(lines[editStart..<(editStart + editOriginal.count)]) == editOriginal else {
            message = "The transcript file was changed by another program while you were editing, so your change was not saved. Edit the line again."
            cancelEdit(); loadSidecar(side); return
        }
        lines.replaceSubrange(editStart..<(editStart + editOriginal.count), with: new)
        do {
            try lines.joined(separator: "\n").write(to: side, atomically: true, encoding: .utf8)
            let t = time
            cancelEdit(); loadSidecar(side)
            current = transcript.index(at: t)
        } catch {
            message = "The change could not be saved: \(error.localizedDescription)"
            cancelEdit()
        }
    }
}

/// A plain text editor with a fixed-width font, no wrapping and no automatic changes to quotes, dashes or spelling:
/// in a transcript every character and every column counts. Command-Return saves, Escape cancels.
struct RawEditor: NSViewRepresentable {
    @Binding var text: String
    var size: CGFloat
    var onSave: () -> Void
    var onCancel: () -> Void

    final class Field: NSTextView {
        var onSave: (() -> Void)?
        var onCancel: (() -> Void)?
        override func keyDown(with e: NSEvent) {
            if e.keyCode == 36 || e.keyCode == 76, e.modifierFlags.contains(.command) { onSave?(); return }
            if e.keyCode == 53 { onCancel?(); return }
            super.keyDown(with: e)
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RawEditor
        init(_ p: RawEditor) { parent = p }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { parent.text = v.string } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        scroll.borderType = .noBorder; scroll.drawsBackground = false
        let v = Field(frame: .zero)
        v.delegate = context.coordinator
        v.onSave = onSave; v.onCancel = onCancel
        v.isRichText = false; v.allowsUndo = true; v.usesFindBar = false
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false; v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticTextCompletionEnabled = false; v.isContinuousSpellCheckingEnabled = false; v.isGrammarCheckingEnabled = false
        v.isAutomaticLinkDetectionEnabled = false; v.isAutomaticDataDetectionEnabled = false
        v.font = NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        v.textColor = NSColor.labelColor; v.drawsBackground = false
        v.textContainerInset = NSSize(width: 2, height: 4)
        v.isHorizontallyResizable = true; v.isVerticallyResizable = true
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.autoresizingMask = []
        v.textContainer?.widthTracksTextView = false
        v.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.string = text
        scroll.documentView = v
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let v = scroll.documentView as? Field { v.onSave = onSave; v.onCancel = onCancel; if v.string != text { v.string = text } }
    }
}

/// The editor shown in place of a line of the transcript.
struct LineEditor: View {
    @EnvironmentObject var s: AppState
    let fit: Fit
    @State private var text = ""
    var body: some View {
        let rows = max(1, text.components(separatedBy: "\n").count)
        VStack(alignment: .leading, spacing: 6) {
            RawEditor(text: $text, size: max(11.5, fit.size), onSave: { s.editText = text; s.commitEdit() }, onCancel: { s.cancelEdit() })
                .frame(height: CGFloat(rows) * (max(11.5, fit.size) * 1.32) + 26)
                .background(RoundedRectangle(cornerRadius: 4).fill(Th.bg))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Th.acc, lineWidth: 1.5))
            HStack(spacing: 8) {
                Button("Save") { s.editText = text; s.commitEdit() }.buttonStyle(Boxed())
                Button("Cancel") { s.cancelEdit() }.buttonStyle(Boxed())
                Text("These are the lines as they stand in the file: the time, number and speaker, the talk, and the conduct under it. Command-Return saves, Escape cancels.")
                    .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6).padding(.leading, fit.gutter + 16).padding(.trailing, 8)
        .onAppear { text = s.editText }
    }
}

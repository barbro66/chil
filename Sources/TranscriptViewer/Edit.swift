import SwiftUI
import AppKit

/// Light editing in place: a double click on a line opens its lines of the file (time, number, speaker, talk and the rows of
/// conduct under it) in a small editor. Saving writes them back to the transcript file, which is then read again.
extension AppState {
    func fileLines(_ side: URL) -> [String]? {
        guard let text = Transcript.read(side) else { return nil }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }
    /// The lines of the file that belong to one line of talk: its own line, and the rows that follow it up to the next blank line, timed line, heading or data line.
    func span(of line: TLine, in lines: [String]) -> Range<Int>? {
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
        if blockedReadOnly() { return }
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

extension AppState {
    /// Renames a speaker throughout the transcript file. Returns a message when it could not.
    func renameSpeaker(_ old: String, to raw: String) -> String? {
        if readOnly { return "This transcript is open read-only, as someone else is editing it." }
        let new = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard !new.isEmpty, new.range(of: "^[A-Z0-9ÆØÅÄÖÜ]+$", options: .regularExpression) != nil else { return "Use letters and digits only, with no spaces." }
        if new == old { return nil }
        if transcript.speakers.contains(new) { return "\(new) is already a speaker in this transcript. Choose another name." }
        guard let side = sidecarURL, let text = Transcript.read(side) else { return "The transcript file could not be read." }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        switch SpeakerRename.rename(lines, from: old, to: new) {
        case .failure(.notFound): return "\(old) was not found in the file."
        case .failure(.tooLong(let n)): return "The columns of this transcript leave room for \(n) characters. Choose a shorter name."
        case .success(let out):
            do { try out.joined(separator: "\n").write(to: side, atomically: true, encoding: .utf8) } catch { return "The change could not be saved: \(error.localizedDescription)" }
            let t = time; loadSidecar(side); current = transcript.index(at: t)
            return nil
        }
    }
}

struct RenameSheet: View {
    @Environment(AppState.self) var s
    @Environment(\.dismiss) var dismiss
    @State private var old = ""
    @State private var new = ""
    @State private var problem: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Rename a speaker").font(Th.ui(15, .semibold))
            Text("The new name replaces the old one on every line of talk, on the rows of conduct, and in the headings and notes. The columns stay in place.")
                .font(Th.ui(13)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            Picker("Speaker", selection: $old) { ForEach(s.transcript.speakers, id: \.self) { Text($0).tag($0) } }.frame(maxWidth: 260)
            TextField("New name, for example GUI", text: $new).frame(maxWidth: 260).onSubmit(go)
            if let problem { Text(problem).font(Th.ui(13)).foregroundStyle(Th.acc).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Rename", action: go).keyboardShortcut(.defaultAction).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty) }
        }
        .padding(20).frame(width: 440)
        .onAppear { if old.isEmpty { old = s.transcript.speakers.first ?? "" } }
    }
    func go() {
        if let p = s.renameSpeaker(old, to: new) { problem = p } else { dismiss() }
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
    @Environment(AppState.self) var s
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
                Button("Save") { s.editText = text; s.commitEdit() }.buttonStyle(Boxed()).help("Save the line into the transcript file (Command-Return)")
                Button("Cancel") { s.cancelEdit() }.buttonStyle(Boxed()).help("Leave the line as it was (Escape)")
                Text("These are the lines as they stand in the file: the time, number and speaker, the talk, and the conduct under it. Command-Return saves, Escape cancels.")
                    .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6).padding(.leading, fit.gutter + 16).padding(.trailing, 8)
        .onAppear { text = s.editText }
    }
}

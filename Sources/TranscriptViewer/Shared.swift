import AppKit
import SwiftUI

/// Working on a transcript in a shared folder (Nextcloud, Dropbox, iCloud Drive, Google Drive, OneDrive).
///
/// Who has it open: while a transcript is open, Chil keeps a small note beside it, named so that it reads in the Finder:
///     clip (open in Chil by Anna Berg on Anna's MacBook).editing
/// It is refreshed every minute and removed when the window closes, so a note that has not been refreshed for three
/// minutes (Chil quit suddenly, the Mac slept) is ignored. The note is a plain file, not a hidden one: some services do not
/// sync hidden files. Someone who opens a transcript that another person is editing is told so and can open it read-only.
///
/// Conflicts: when two Macs save before the folder has synced, the service keeps both, under a name of its own
/// ("clip (conflicted copy …).txt", "clip (Anna's conflicted copy …).txt", "clip 2.txt", "clip (1).txt", "clip-Mac.txt"),
/// or, in iCloud Drive, as a version of the file. Chil looks for any .txt beside the transcript whose name starts with
/// the clip's, that belongs to the same video and has different text, and for versions in conflict.
struct Editor: Equatable {
    var name: String, mac: String, since: Date, seen: Date, editing: Bool, file: URL
    var who: String { name + (mac.isEmpty ? "" : " (\(mac))") }
}

enum SharedNote {
    static let ext = "editing"
    static var myName: String { NSFullUserName().isEmpty ? NSUserName() : NSFullUserName() }
    static var myMac: String { Host.current().localizedName ?? "" }
    static func clean(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
    /// The note for this transcript (clip.txt) by this person on this Mac.
    static func mine(_ side: URL) -> URL {
        let stem = side.deletingPathExtension().lastPathComponent
        return side.deletingLastPathComponent().appendingPathComponent(clean("\(stem) (open in Chil by \(myName) on \(myMac))") + "." + ext)
    }
    static func write(_ side: URL, since: Date, editing: Bool) {
        let j: [String: Any] = ["name": myName, "mac": myMac, "since": since.timeIntervalSince1970, "seen": Date().timeIntervalSince1970, "editing": editing,
                                "about": "Chil writes this while the transcript is open, and removes it when the window closes."]
        try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]).write(to: mine(side), options: .atomic)
    }
    static func remove(_ side: URL) { try? FileManager.default.removeItem(at: mine(side)) }
    /// The other people who have this transcript open now.
    static func others(_ side: URL) -> [Editor] {
        let stem = side.deletingPathExtension().lastPathComponent, me = mine(side).lastPathComponent
        let dir = side.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { f -> Editor? in
            let n = f.lastPathComponent
            guard f.pathExtension == ext, n != me, n.hasPrefix(clean(stem) + " (open in Chil by "),
                  let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let seen = j["seen"] as? Double, Date().timeIntervalSince1970 - seen < 180 else { return nil }
            return Editor(name: j["name"] as? String ?? "Someone", mac: j["mac"] as? String ?? "", since: Date(timeIntervalSince1970: j["since"] as? Double ?? seen),
                          seen: Date(timeIntervalSince1970: seen), editing: j["editing"] as? Bool ?? true, file: f)
        }.sorted { $0.since < $1.since }
    }
}

/// Another version of a transcript, left by a cloud folder that could not join two changes.
struct OtherVersion: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let date: Date?
    let version: NSFileVersion?      // iCloud keeps the other version out of sight
    static func == (a: OtherVersion, b: OtherVersion) -> Bool { a.url == b.url && a.date == b.date }
    var name: String { version != nil ? "a version from \(version?.localizedNameOfSavingComputer ?? "another Mac")" : url.lastPathComponent }
}

enum Conflicts {
    static func text(_ u: URL) -> String? { Transcript.read(u) }
    static func videoLine(_ s: String) -> String? { s.components(separatedBy: "\n").first { $0.hasPrefix("#video ") }.map { String($0.split(separator: " ").dropFirst().first ?? "") } }
    static func find(_ side: URL) -> [OtherVersion] {
        let fm = FileManager.default, dir = side.deletingLastPathComponent(), stem = side.deletingPathExtension().lastPathComponent
        guard let mine = text(side) else { return [] }
        let video = videoLine(mine)
        let all = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .contentTypeKey], options: [.skipsHiddenFiles])) ?? []
        let stems = Set(all.filter { u in (try? u.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .movie) ?? false }.map { $0.deletingPathExtension().lastPathComponent })
        var out: [OtherVersion] = []
        for f in all where f.pathExtension.lowercased() == "txt" && f.lastPathComponent != side.lastPathComponent && f.lastPathComponent.hasPrefix(stem) {
            let n = f.lastPathComponent
            if n.hasSuffix(".previous.txt") || n.hasSuffix(".plain.txt") { continue }
            if stems.contains(f.deletingPathExtension().lastPathComponent) { continue }      // the transcript of another clip, such as a trimmed part
            guard let t = text(f), t != mine else { continue }
            // it must be a transcript of the same video: a Chil transcript says which, other text must look like one
            if let v = video { guard videoLine(t) == v else { continue } } else if t.range(of: "^\\s*\\d+:\\d\\d", options: [.regularExpression, .anchored]) == nil { continue }
            out.append(OtherVersion(url: f, date: (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, version: nil))
        }
        for v in NSFileVersion.unresolvedConflictVersionsOfItem(at: side) ?? [] {
            out.append(OtherVersion(url: v.url, date: v.modificationDate, version: v))
        }
        return out
    }
}

extension AppState {
    /// The transcript has been opened: leave this person's note, and warn if someone else is editing it.
    func sharedOpened() {
        guard let side = sidecarURL else { return }
        noteSince = Date()
        readOnly = false
        others = SharedNote.others(side)
        if let e = others.first(where: { $0.editing }) {
            let a = NSAlert()
            a.messageText = "\(e.who) has this transcript open in Chil"
            let since = e.since.formatted(date: Calendar.current.isDateInToday(e.since) ? .omitted : .abbreviated, time: .shortened)
            a.informativeText = "They opened it at \(since). If you both edit it, the shared folder may not be able to join your changes, and keeps two versions of the file.\n\nOpen it read-only to watch and play the clip; their changes appear as they are saved and synced."
            a.addButton(withTitle: "Open Read-Only"); a.addButton(withTitle: "Edit Anyway")
            readOnly = a.runModal() == .alertFirstButtonReturn
        }
        SharedNote.write(side, since: noteSince, editing: !readOnly)
        conflicts = Conflicts.find(side)
    }
    /// Every few seconds: refresh this note (each minute), see who else is here, look for versions in conflict.
    func sharedCheck() {
        guard let side = sidecarURL, videoURL != nil else { return }
        if Date().timeIntervalSince(noteWritten) > 60 { SharedNote.write(side, since: noteSince, editing: !readOnly); noteWritten = Date() }
        let o = SharedNote.others(side); if o != others { others = o }
        let c = Conflicts.find(side).filter { v in !conflictsLater.contains(v.id + "|" + String(describing: v.date)) }
        if c != conflicts { conflicts = c }
    }
    /// The window closes or opens another clip: its note goes.
    func sharedClosed() {
        if let side = sidecarURL { SharedNote.remove(side) }
        others = []; conflicts = []; readOnly = false
    }
    func editAnyway() { readOnly = false; if let s = sidecarURL { SharedNote.write(s, since: noteSince, editing: true) } }
    /// Read-only: says so and returns true.
    func blockedReadOnly() -> Bool {
        if readOnly { message = "This transcript is open read-only, as someone else is editing it. Choose Edit Anyway to change it." }
        return readOnly
    }

    // what to do with another version
    func keepThis(_ v: OtherVersion) {
        if let ver = v.version { ver.isResolved = true; try? ver.remove() }      // iCloud: the version in conflict is settled and goes
        else { try? FileManager.default.trashItem(at: v.url, resultingItemURL: nil) }
        conflicts.removeAll { $0 == v }
    }
    func useOther(_ v: OtherVersion) {
        guard let side = sidecarURL, let t = Transcript.read(v.url) else { return }
        let old = side.deletingPathExtension().appendingPathExtension("previous.txt")
        try? FileManager.default.removeItem(at: old); try? FileManager.default.copyItem(at: side, to: old)
        do { try t.write(to: side, atomically: true, encoding: .utf8) } catch { message = "The other version could not be used: \(error.localizedDescription)"; return }
        keepThis(v)
        loadSidecar(side)
        message = "The other version is now the transcript. The one it replaced is kept as \(old.lastPathComponent)."
    }
    func laterConflict(_ v: OtherVersion) { conflictsLater.insert(v.id + "|" + String(describing: v.date)); conflicts.removeAll { $0 == v } }
}

/// The notices under the video: who else has the transcript open, read-only, and versions in conflict.
struct SharedNotices: View {
    @Environment(AppState.self) var s
    @State private var comparing: OtherVersion? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if s.readOnly {
                HStack(spacing: 8) {
                    Image(systemName: "lock").foregroundStyle(Th.acc)
                    Text("Read-only, as someone else is editing this transcript.").font(Th.ui(13))
                    Spacer()
                    Button("Edit Anyway") { s.editAnyway() }.font(Th.ui(12))
                }
            }
            ForEach(s.others, id: \.file) { e in
                HStack(spacing: 8) {
                    Image(systemName: "person.2").foregroundStyle(Th.mut)
                    Text("\(e.who) also has this open\(e.editing ? "" : ", read-only"), since \(e.since.formatted(date: .omitted, time: .shortened)).").font(Th.ui(13)).foregroundStyle(Th.mut)
                }
            }
            ForEach(s.conflicts) { v in
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Th.acc)
                    Text("Another version of this transcript is in the folder: \(v.name)\(v.date.map { ", saved \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""). Some changes may be only in it.")
                        .font(Th.ui(13)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Compare…") { comparing = v }.font(Th.ui(12))
                }
            }
        }
        .padding(.bottom, s.readOnly || !s.others.isEmpty || !s.conflicts.isEmpty ? 8 : 0)
        .sheet(item: $comparing) { v in CompareSheet(other: v).environment(s) }
    }
}

/// The two versions side by side as one list of differences, and what to keep.
struct CompareSheet: View {
    @Environment(AppState.self) var s
    @Environment(\.dismiss) var dismiss
    let other: OtherVersion
    struct Row: Identifiable { let id: Int; let text: String; let kind: Int }   // 0 both, 1 only this one, 2 only the other
    var rows: [Row] {
        let a = (s.sidecarURL.flatMap { Transcript.read($0) } ?? "").components(separatedBy: "\n"), b = (Transcript.read(other.url) ?? "").components(separatedBy: "\n")
        let d = b.difference(from: a)
        var gone = Set<Int>(), added: [Int: [String]] = [:]
        for c in d { switch c { case .remove(let o, _, _): gone.insert(o); case .insert(let o, let e, _): added[o, default: []].append(e) } }
        // walk this one; put the other's lines where they fall in it
        var out: [Row] = [], i = 0, j = 0
        func push(_ t: String, _ k: Int) { out.append(Row(id: out.count, text: t, kind: k)) }
        while i < a.count || j < b.count {
            if let x = added[j] { for t in x { push(t, 2) }; j += x.count; continue }
            if i < a.count, gone.contains(i) { push(a[i], 1); i += 1; continue }
            if i < a.count { push(a[i], 0); i += 1; j += 1 } else { j += 1 }
        }
        // only the changes, each with two lines around it
        let keep = Set(out.indices.filter { out[$0].kind != 0 }.flatMap { ($0 - 2)...($0 + 2) })
        return out.indices.filter { keep.contains($0) }.map { out[$0] }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Two versions of this transcript").font(Th.ui(17, .semibold))
            Text("The shared folder kept both because they were saved on two Macs before it could sync. Lines only in this transcript are marked −, lines only in the other version +.")
                .font(Th.ui(13)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                let r = rows
                VStack(alignment: .leading, spacing: 1) {
                    if r.isEmpty { Text("The two differ only in spaces or line ends.").font(Th.ui(13)) }
                    ForEach(r) { row in
                        Text((row.kind == 1 ? "− " : row.kind == 2 ? "+ " : "   ") + row.text)
                            .font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                            .background(row.kind == 1 ? Color.red.opacity(0.12) : row.kind == 2 ? Color.green.opacity(0.14) : .clear)
                    }
                }.textSelection(.enabled)
            }.frame(minHeight: 260).overlay(RoundedRectangle(cornerRadius: 4).stroke(Th.rule))
            Text("To keep changes from both, open both files, copy the + lines you want into this transcript, then choose Keep This One.")
                .font(Th.ui(12)).foregroundStyle(Th.mut).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Both") { if let a = s.sidecarURL { NSWorkspace.shared.open(a) }; NSWorkspace.shared.open(other.url) }
                Button("Later") { s.laterConflict(other); dismiss() }
                Spacer()
                Button("Use the Other One") { s.useOther(other); dismiss() }.help("The other version becomes the transcript; this one is kept, ending in .previous.txt")
                Button("Keep This One") { s.keepThis(other); dismiss() }.keyboardShortcut(.defaultAction).help("The other version goes to the Trash")
            }
        }
        .padding(20).frame(width: 720, height: 560)
    }
}

import AppKit
import UniformTypeIdentifiers

/// A Chil file: one clip with its transcript, to send to a collaborator. It is a folder that the Finder shows as one file
/// (a package), ending in .chil, holding
///     clip.mov        the video, under its own name
///     clip.txt        its transcript, as beside any clip
///     notes.json      the clip's description and No talk setting
/// Chil opens the video inside, so edits to the transcript and the notes are saved inside the file.
enum ChilFile {
    static let ext = "chil"
    static let type = UTType(exportedAs: "dk.ku.di.transcriptviewer.chil", conformingTo: .package)

    static func isChil(_ u: URL) -> Bool { u.pathExtension.lowercased() == ext }
    /// The Chil file has its video in it (not one being made, or a stray folder of that name).
    static func isComplete(_ pkg: URL) -> Bool { video(in: pkg) != pkg }
    /// The clip is inside a Chil file: the file itself.
    static func package(of clip: URL) -> URL? { isChil(clip.deletingLastPathComponent()) ? clip.deletingLastPathComponent() : nil }

    /// The video inside a Chil file (or the URL itself when it is not one).
    static func video(in u: URL) -> URL {
        guard isChil(u) else { return u }
        let fm = FileManager.default
        let all = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.contentTypeKey], options: [.skipsHiddenFiles])) ?? []
        let movies = all.filter { f in (try? f.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .movie) ?? false }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // the one named as the package, if there is one
        return movies.first { $0.deletingPathExtension().lastPathComponent == u.deletingPathExtension().lastPathComponent } ?? movies.first ?? u
    }

    /// Makes `dest` (a .chil) from a clip, its transcript beside it and its notes. On the same disk the video is cloned, so it
    /// takes no more room until one of them changes. It is made where it will stay: a hidden folder renamed into place is
    /// seen by cloud folders (Nextcloud, iCloud, Dropbox) as a clash of names, and they set one copy aside as "name 2".
    static func make(from clip: URL, to dest: URL, link: Bool = false) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: clip.path) else { throw WordsError("The clip \(clip.lastPathComponent) was not found.") }
        if dest.standardizedFileURL == package(of: clip)?.standardizedFileURL { return }   // already this Chil file
        let side = clip.deletingPathExtension().appendingPathExtension("txt")
        // saving over a Chil file: the old one goes to the Trash
        if fm.fileExists(atPath: dest.path) {
            ChilLinks.drop(inside: dest)
            try fm.trashItem(at: dest, resultingItemURL: nil)
        }
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)
        do {
            // the notes first, the video last: a Chil file without its video is never taken for a finished one
            try writeNotes(description: ClipNotes.description(clip), noTalk: ClipNotes.noTalk(clip), in: dest, source: clip)
            if fm.fileExists(atPath: side.path) { try fm.copyItem(at: side, to: dest.appendingPathComponent(side.lastPathComponent)) }
            try fm.copyItem(at: clip, to: dest.appendingPathComponent(clip.lastPathComponent))
            if link {
                let inner = dest.appendingPathComponent(side.lastPathComponent)
                DispatchQueue.main.async { ChilLinks.shared.link(inner: inner, plain: side) }
            }
        } catch { try? fm.removeItem(at: dest); throw error }
    }

    /// The clip the Chil file was made from, and its transcript, as they were on the Mac that made it.
    static func source(in pkg: URL) -> (clip: URL, txt: URL)? {
        guard let d = try? Data(contentsOf: pkg.appendingPathComponent("notes.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let p = j["source"] as? String else { return nil }
        let c = URL(fileURLWithPath: p); return (c, c.deletingPathExtension().appendingPathExtension("txt"))
    }

    // the notes kept inside the file
    static func notes(in pkg: URL) -> (description: String, noTalk: Bool) {
        guard let d = try? Data(contentsOf: pkg.appendingPathComponent("notes.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return ("", false) }
        return (j["description"] as? String ?? "", j["noTalk"] as? Bool ?? false)
    }
    static func writeNotes(description: String, noTalk: Bool, in pkg: URL, source: URL? = nil) throws {
        var j: [String: Any] = ["description": description, "noTalk": noTalk]
        // where the Chil file was made from, so that a copy sent back can be brought into the original
        if let s = source { j["source"] = s.path } else if let s = self.source(in: pkg) { j["source"] = s.clip.path }
        try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]).write(to: pkg.appendingPathComponent("notes.json"), options: .atomic)
    }
}

extension AppState {
    /// File > Save as Chil File: this clip, its transcript and description in one file, beside the clip unless another place is chosen.
    func saveChilFile() {
        guard let video = videoURL else { return }
        let p = NSSavePanel()
        p.title = "Save as Chil File"; p.prompt = "Save"
        p.message = "One file with the video, its transcript and its description. A collaborator with Chil opens it with a double-click, and edits are saved inside it. It holds the whole recording: send it only where the consent for the recording allows."
        p.allowedContentTypes = [ChilFile.type]
        p.nameFieldStringValue = video.deletingPathExtension().lastPathComponent + ".chil"
        p.directoryURL = (ChilFile.package(of: video) ?? video).deletingLastPathComponent(); p.canCreateDirectories = true
        let inPkg = ChilFile.package(of: video) != nil
        let box = NSButton(checkboxWithTitle: "Keep \(video.deletingPathExtension().lastPathComponent).txt beside the clip too, and keep the two the same", target: nil, action: nil)
        box.state = ChilLinks.keep && !inPkg ? .on : .off; box.isEnabled = !inPkg
        let acc = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 34)); box.frame = NSRect(x: 16, y: 8, width: 500, height: 20); acc.addSubview(box)
        p.accessoryView = acc
        guard p.runModal() == .OK, var dest = p.url else { return }
        let link = box.state == .on
        if !inPkg { ChilLinks.keep = link }
        if !ChilFile.isChil(dest) { dest.appendPathExtension(ChilFile.ext) }
        trimBusy = true; trimMessage = "Saving \(dest.lastPathComponent)."
        Task { @MainActor in
            do {
                try await Task.detached { try ChilFile.make(from: video, to: dest, link: link) }.value
                trimMessage = link ? "Saved \(dest.lastPathComponent). It and \(video.deletingPathExtension().lastPathComponent).txt are kept the same: an edit in either is copied to the other while Chil is open."
                    : "Saved \(dest.lastPathComponent). This window still shows the clip as it was; open the Chil file to work in it."
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            } catch { trimMessage = "The Chil file was not saved: \(error.localizedDescription)" }
            trimBusy = false
        }
    }
}

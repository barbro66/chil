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
    /// takes no more room until one of them changes.
    static func make(from clip: URL, to dest: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: clip.path) else { throw WordsError("The clip \(clip.lastPathComponent) was not found.") }
        if dest.standardizedFileURL == package(of: clip)?.standardizedFileURL { return }   // already this Chil file
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".\(dest.lastPathComponent).\(UUID().uuidString.prefix(6))")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        do {
            try fm.copyItem(at: clip, to: tmp.appendingPathComponent(clip.lastPathComponent))
            let side = clip.deletingPathExtension().appendingPathExtension("txt")
            if fm.fileExists(atPath: side.path) { try fm.copyItem(at: side, to: tmp.appendingPathComponent(side.lastPathComponent)) }
            try writeNotes(description: ClipNotes.description(clip), noTalk: ClipNotes.noTalk(clip), in: tmp)
            if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: dest) }
        } catch { try? fm.removeItem(at: tmp); throw error }
    }

    // the notes kept inside the file
    static func notes(in pkg: URL) -> (description: String, noTalk: Bool) {
        guard let d = try? Data(contentsOf: pkg.appendingPathComponent("notes.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return ("", false) }
        return (j["description"] as? String ?? "", j["noTalk"] as? Bool ?? false)
    }
    static func writeNotes(description: String, noTalk: Bool, in pkg: URL) throws {
        let j: [String: Any] = ["description": description, "noTalk": noTalk]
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
        guard p.runModal() == .OK, var dest = p.url else { return }
        if !ChilFile.isChil(dest) { dest.appendPathExtension(ChilFile.ext) }
        trimBusy = true; trimMessage = "Saving \(dest.lastPathComponent)."
        Task { @MainActor in
            do {
                try await Task.detached { try ChilFile.make(from: video, to: dest) }.value
                trimMessage = "Saved \(dest.lastPathComponent). This window still shows the clip as it was; open the Chil file to work in it."
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            } catch { trimMessage = "The Chil file was not saved: \(error.localizedDescription)" }
            trimBusy = false
        }
    }
}

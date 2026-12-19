import Foundation

/// What the analyst says about one clip, kept for that clip (by its path) between launches: a description and advice for
/// the Mondada transcript, and whether the clip has no talk. The clip's window and the batch read and write the same values.
enum ClipNotes {
    /// The Chil file whose notes this clip uses: the one it is in, or the one linked to its transcript.
    static func home(_ clip: URL) -> URL? { ChilFile.package(of: clip) ?? ChilLinks.package(linkedTo: clip.deletingPathExtension().appendingPathExtension("txt")) }
    static func description(_ clip: URL) -> String {
        if let p = home(clip) { return ChilFile.notes(in: p).description }
        return (UserDefaults.standard.dictionary(forKey: "genAdvice") as? [String: String])?[clip.path] ?? ""
    }
    static func setDescription(_ text: String, for clip: URL) {
        if let p = home(clip) { try? ChilFile.writeNotes(description: text, noTalk: noTalk(clip), in: p); return }
        var a = UserDefaults.standard.dictionary(forKey: "genAdvice") as? [String: String] ?? [:]
        a[clip.path] = text.isEmpty ? nil : text
        UserDefaults.standard.set(a, forKey: "genAdvice")
    }
    /// On: the clip has no talk (or only stray sounds), and the transcript describes the conduct alone.
    static func noTalk(_ clip: URL) -> Bool {
        if let p = home(clip) { return ChilFile.notes(in: p).noTalk }
        return (UserDefaults.standard.dictionary(forKey: "genNoTalk") as? [String: Bool])?[clip.path] ?? false
    }
    static func setNoTalk(_ on: Bool, for clip: URL) {
        if let p = home(clip) { try? ChilFile.writeNotes(description: description(clip), noTalk: on, in: p); return }
        var a = UserDefaults.standard.dictionary(forKey: "genNoTalk") as? [String: Bool] ?? [:]
        a[clip.path] = on ? true : nil
        UserDefaults.standard.set(a, forKey: "genNoTalk")
    }
    /// The settings handed to generate.sh for this clip.
    static func environment(_ clip: URL, description: String? = nil, noTalk: Bool? = nil) -> [String: String] {
        var e: [String: String] = [:]
        let d = (description ?? self.description(clip)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { e["TV_ADVICE"] = String(d.prefix(4000)) }
        if noTalk ?? self.noTalk(clip) { e["TV_NOTALK"] = "1" }
        return e
    }
}

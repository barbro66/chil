import Foundation

/// What the analyst says about one clip, kept for that clip (by its path) between launches: a description and advice for
/// the Mondada transcript, and whether the clip has no talk. The clip's window and the batch read and write the same values.
enum ClipNotes {
    static func description(_ clip: URL) -> String { (UserDefaults.standard.dictionary(forKey: "genAdvice") as? [String: String])?[clip.path] ?? "" }
    static func setDescription(_ text: String, for clip: URL) {
        var a = UserDefaults.standard.dictionary(forKey: "genAdvice") as? [String: String] ?? [:]
        a[clip.path] = text.isEmpty ? nil : text
        UserDefaults.standard.set(a, forKey: "genAdvice")
    }
    /// On: the clip has no talk (or only stray sounds), and the transcript describes the conduct alone.
    static func noTalk(_ clip: URL) -> Bool { (UserDefaults.standard.dictionary(forKey: "genNoTalk") as? [String: Bool])?[clip.path] ?? false }
    static func setNoTalk(_ on: Bool, for clip: URL) {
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

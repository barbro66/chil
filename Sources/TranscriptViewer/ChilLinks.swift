import AppKit

/// Keeps a Chil file and the plain transcript beside its clip the same. When a Chil file is saved with this on, the
/// transcript inside it and clip.txt beside the original clip are linked: a change to either, made in Chil, in another
/// app or by Generate, is copied to the other within a few seconds while Chil is running, and on its next launch.
/// If both were changed since they were last the same, the newer wins and the other is kept as .previous.txt.
/// The clip's description is kept in the Chil file and read from there for the original clip too.
@MainActor final class ChilLinks {
    static let shared = ChilLinks()
    /// On: a Chil file that is saved is linked to the .txt beside its clip.
    static var keep: Bool {
        get { UserDefaults.standard.object(forKey: "chilKeepTxt") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "chilKeepTxt") }
    }

    // the links: the transcript inside a Chil file -> the .txt beside the original clip
    nonisolated static var all: [String: String] { UserDefaults.standard.dictionary(forKey: "chilLinks") as? [String: String] ?? [:] }
    nonisolated static func set(_ inner: URL, _ plain: URL?) {
        var a = all; a[inner.path] = plain?.path; UserDefaults.standard.set(a, forKey: "chilLinks")
    }
    /// Removes the links of a Chil file that is about to be replaced.
    nonisolated static func drop(inside pkg: URL) {
        var a = all; for k in a.keys where URL(fileURLWithPath: k).deletingLastPathComponent().path == pkg.path { a[k] = nil }
        UserDefaults.standard.set(a, forKey: "chilLinks")
    }
    /// The Chil file linked to this plain transcript, if any.
    nonisolated static func package(linkedTo plain: URL) -> URL? {
        all.first { $0.value == plain.path }.map { URL(fileURLWithPath: $0.key).deletingLastPathComponent() }
    }

    private var seen: [String: Date] = [:]      // when each file was last seen the same as its partner
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        sync()
        let t = Timer(timeInterval: 2.0, repeats: true) { _ in MainActor.assumeIsolated { ChilLinks.shared.sync() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    func link(inner: URL, plain: URL) {
        Self.set(inner, plain)
        seen[inner.path] = stamp(inner); seen[plain.path] = stamp(plain)
        start()
    }

    func stamp(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date }

    /// Copies whichever side changed to the other.
    func sync() {
        let fm = FileManager.default
        for (ip, pp) in Self.all {
            let inner = URL(fileURLWithPath: ip), plain = URL(fileURLWithPath: pp)
            // the Chil file or the clip's folder is gone: the link goes too
            guard fm.fileExists(atPath: inner.deletingLastPathComponent().path), fm.fileExists(atPath: plain.deletingLastPathComponent().path) else { Self.set(inner, nil); continue }
            if busy(inner) || busy(plain) { continue }      // a transcript is being made: wait until it is done
            // only a Chil file with its video in it is written to: never a folder that a cloud folder or a copy left half made
            if !ChilFile.isComplete(inner.deletingLastPathComponent()) { continue }
            let a = try? Data(contentsOf: inner), b = try? Data(contentsOf: plain)
            let sa = stamp(inner), sb = stamp(plain)
            if a == b { seen[ip] = sa; seen[pp] = sb; continue }
            // one side has no transcript (yet): it gets the other's
            if a == nil, b != nil { copy(plain, to: inner); continue }
            if b == nil, a != nil { copy(inner, to: plain); continue }
            let changedA = sa != seen[ip], changedB = sb != seen[pp]
            let newerA = (sa ?? .distantPast) >= (sb ?? .distantPast)
            // both changed (or never seen in step): the newer wins and the other is kept
            let fromInner = changedA && !changedB ? true : changedB && !changedA ? false : newerA
            if changedA && changedB { keepOld(fromInner ? plain : inner) }
            copy(fromInner ? inner : plain, to: fromInner ? plain : inner)
        }
    }
    /// A transcript is being made for the clip of this .txt, in a window or in the batch.
    private func busy(_ txt: URL) -> Bool {
        let side = { (v: URL?) in v?.deletingPathExtension().appendingPathExtension("txt").path }
        if AppPrefs.shared.windows.contains(where: { $0.genRunning && side($0.videoURL) == txt.path }) { return true }
        return BatchRun.shared.items.contains { i in if case .running = i.status { return side(i.url) == txt.path }; return false }
    }
    private func copy(_ from: URL, to: URL) {
        guard let d = try? Data(contentsOf: from) else { return }
        // a file that is still being written by Generate is left until it is complete
        if let s = String(data: d, encoding: .utf8), s.isEmpty { return }
        do {
            try d.write(to: to, options: .atomic)
            seen[from.path] = stamp(from); seen[to.path] = stamp(to)
        } catch {}
    }
    private func keepOld(_ u: URL) {
        let old = u.deletingPathExtension().appendingPathExtension("previous.txt")
        try? FileManager.default.removeItem(at: old); try? FileManager.default.copyItem(at: u, to: old)
    }

    /// A Chil file made on this Mac and sent back: offers to bring its transcript and description into the original clip's
    /// .txt (and so into the Chil file linked to it). Asks once for each version of the file.
    func offerReturn(_ video: URL) {
        guard let pkg = ChilFile.package(of: video), let src = ChilFile.source(in: pkg) else { return }
        let inner = video.deletingPathExtension().appendingPathExtension("txt")
        let fm = FileManager.default
        guard Self.all[inner.path] == nil, src.clip.path != video.path, fm.fileExists(atPath: src.clip.path),
              let mine = try? Data(contentsOf: inner), mine != (try? Data(contentsOf: src.txt)) else { return }
        let key = "chilReturnAsked", tag = inner.path + "|" + String(mine.hashValue)
        var asked = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !asked.contains(tag) else { return }
        asked = Array((asked + [tag]).suffix(50)); UserDefaults.standard.set(asked, forKey: key)
        let a = NSAlert()
        a.messageText = "Copy this transcript to \(src.txt.lastPathComponent) beside the original clip?"
        a.informativeText = "This Chil file was made from \(src.clip.lastPathComponent) in \(src.clip.deletingLastPathComponent().path) on this Mac, and its transcript is not the same as the one there. Copying replaces that transcript with this one; the one there now is kept, ending in .previous.txt. The clip's description is copied too."
        a.addButton(withTitle: "Copy Transcript"); a.addButton(withTitle: "Not Now")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if fm.fileExists(atPath: src.txt.path) { keepOld(src.txt) }
        try? mine.write(to: src.txt, options: .atomic)
        let n = ChilFile.notes(in: pkg)
        ClipNotes.setDescription(n.description, for: src.clip); ClipNotes.setNoTalk(n.noTalk, for: src.clip)
        sync()
    }
}

import Foundation
import WhisperKit
import SpeakerKit

/// Who spoke when, from the sound alone (SpeakerKit, Pyannote models on this Mac).
/// Turns may overlap: that is where two people talk at once.
struct SpeakerTurn { var speaker: Int; var t0: Double; var t1: Double }

enum SpeakerTurns {
    /// Turned on in the generate dialog.
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "speakers") }
        set { UserDefaults.standard.set(newValue, forKey: "speakers") }
    }
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Chil/speakers", isDirectory: true)
    }
    static var kept: SpeakerKit?

    /// The turns of the last clip, for the helper to write out.
    static var last: [SpeakerTurn] = []

    static func find(audio: URL, say: @escaping (String) -> Void) async throws -> [SpeakerTurn] {
        let kit: SpeakerKit
        if let k = kept { kit = k } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            say("Getting the speaker model (small, first time only)")
            let dl = ModelDownloadConfig(downloadBase: folder.path, modelRepo: "argmaxinc/speakerkit-coreml")
            do { kit = try await SpeakerKit(PyannoteConfig(modelDownloadConfig: dl, download: true, load: true, verbose: false)) }
            catch { throw WordsError("The speaker model could not be downloaded or loaded. Check the network, or turn off telling speakers apart. \(error.localizedDescription)") }
            kept = kit
        }
        say("Telling the speakers apart")
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audio.path)
        // Not exclusive: a moment may belong to two speakers, which is how overlap is found.
        let options = PyannoteDiarizationOptions(useExclusiveReconciliation: false)
        let result = try await kit.diarize(audioArray: samples, options: options)
        var turns: [SpeakerTurn] = []
        for seg in result.segments {
            for id in seg.speaker.speakerIds where seg.endTime > seg.startTime {
                turns.append(SpeakerTurn(speaker: id, t0: Double(seg.startTime), t1: Double(seg.endTime)))
            }
        }
        turns.sort { $0.t0 < $1.t0 }
        // Number the speakers in the order they first speak.
        var order: [Int: Int] = [:]
        for t in turns where order[t.speaker] == nil { order[t.speaker] = order.count }
        return turns.map { SpeakerTurn(speaker: order[$0.speaker] ?? 0, t0: $0.t0, t1: $0.t1) }
    }

    /// Stretches where two or more speakers are active at once.
    static func overlaps(_ turns: [SpeakerTurn]) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for i in turns.indices {
            for j in turns.indices where j > i && turns[j].speaker != turns[i].speaker {
                let a = max(turns[i].t0, turns[j].t0), b = min(turns[i].t1, turns[j].t1)
                if b - a >= 0.15 { out.append((a, b)) }
            }
        }
        out.sort { $0.0 < $1.0 }
        var merged: [(Double, Double)] = []
        for o in out {
            if let l = merged.last, o.0 <= l.1 { merged[merged.count - 1].1 = max(l.1, o.1) } else { merged.append(o) }
        }
        return merged
    }

    /// Gives each word the speaker most active during it, and marks words said in overlap.
    static func label(_ words: [SpokenWord], turns: [SpeakerTurn]) -> [SpokenWord] {
        if turns.isEmpty { return words }
        let ov = overlaps(turns)
        return words.map { w in
            var w = w
            var best = -1, bestLen = 0.0
            var share: [Int: Double] = [:]
            for t in turns {
                let len = min(w.t1, t.t1) - max(w.t0, t.t0)
                if len > 0 { share[t.speaker, default: 0] += len }
            }
            for (k, v) in share where v > bestLen { best = k; bestLen = v }
            if best < 0 {   // between turns: the nearest one
                let mid = (w.t0 + w.t1) / 2
                best = turns.min { abs(($0.t0 + $0.t1) / 2 - mid) < abs(($1.t0 + $1.t1) / 2 - mid) }?.speaker ?? -1
            }
            w.sp = best >= 0 ? best : nil
            let mid = (w.t0 + w.t1) / 2
            w.ov = ov.contains { mid >= $0.0 && mid <= $0.1 }
            return w
        }
    }

    /// A, B, C ... for speaker numbers.
    static func name(_ n: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return n < letters.count ? String(letters[n]) : "S\(n + 1)"
    }

    /// The turns as text for the model: one line per turn, and the overlaps.
    static func text(_ turns: [SpeakerTurn]) -> String {
        var s = "== Speaker turns from the sound alone (SpeakerKit). Letters are voices, not people: two voices may be one person and one voice may be two. ==\n"
        for t in turns { s += String(format: "%@  %8.2f %8.2f\n", name(t.speaker), t.t0, t.t1) }
        let ov = overlaps(turns)
        s += "\n== Overlap: two or more voices at once (start, end). The words of the quieter voice are often missing or wrong in asr.txt. ==\n"
        for o in ov { s += String(format: "%8.2f %8.2f\n", o.0, o.1) }
        if ov.isEmpty { s += "(none found)\n" }
        return s
    }
}

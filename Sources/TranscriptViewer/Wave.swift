import Foundation
import AVFoundation

/// The sound level of the whole clip, 100 values a second, for the waveform under the timeline.
/// Each value is the peak of 10 ms mapped from -50 dB (0) to 0 dB (1).
enum Wave {
    static let perSecond = 100.0
    /// The level, on the same scale, under which a stretch counts as quiet (-35 dB, as for silences.txt).
    static let quiet: Float = 0.3

    static func levels(video: URL) async -> [Float] {
        let asset = AVURLAsset(url: video)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let rate = 16000.0, block = 160
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(o); guard reader.startReading() else { return [] }
        var out: [Float] = [], peak: Int16 = 0, inBlock = 0
        func level(_ p: Int16) -> Float {
            if p <= 0 { return 0 }
            let db = 20 * log10(Float(p) / 32768)
            return min(1, max(0, (db + 50) / 50))
        }
        while let buf = o.copyNextSampleBuffer(), let bb = CMSampleBufferGetDataBuffer(buf) {
            if Task.isCancelled { return [] }
            var len = 0; var ptr: UnsafeMutablePointer<Int8>? = nil
            guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let p = ptr else { continue }
            p.withMemoryRebound(to: Int16.self, capacity: len / 2) { s in
                for i in 0..<(len / 2) {
                    let v = s[i] == Int16.min ? Int16.max : abs(s[i]); if v > peak { peak = v }
                    inBlock += 1
                    if inBlock == block { out.append(level(peak)); peak = 0; inBlock = 0 }
                }
            }
        }
        return out
    }

    /// Quiet stretches of at least `min` seconds: the pauses a transcript would time.
    static func pauses(_ v: [Float], min: Double = 0.2) -> [(Double, Double)] {
        var out: [(Double, Double)] = [], from: Int? = nil
        for (i, x) in v.enumerated() {
            if x < quiet { if from == nil { from = i } }
            else if let f = from { if Double(i - f) / perSecond >= min { out.append((Double(f) / perSecond, Double(i) / perSecond)) }; from = nil }
        }
        if let f = from, Double(v.count - f) / perSecond >= min { out.append((Double(f) / perSecond, Double(v.count) / perSecond)) }
        return out
    }
}

/// Renaming a speaker everywhere in a transcript file, keeping every column in place.
enum SpeakerRename {
    enum Failure: Error { case tooLong(Int), notFound }

    static func rename(_ lines: [String], from old: String, to new: String) -> Result<[String], Failure> {
        let o = NSRegularExpression.escapedPattern(for: old), ol = NSRegularExpression.escapedPattern(for: old.lowercased())
        guard let talk = try? NSRegularExpression(pattern: "^(\\s{0,6}\\d+:\\d{1,2}(?:\\.\\d+)?\\s+\\d+\\s+)(\\(?)\(o)(\\)?)( +)"),
              let tier = try? NSRegularExpression(pattern: "^(\\s+)\(ol)( +)"),
              let timed = try? NSRegularExpression(pattern: "^\\s{0,6}\\d+:\\d{1,2}"),
              let word = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9])\(o)(?![A-Za-z0-9])") else { return .failure(.notFound) }
        var out: [String] = [], found = false, room = Int.max
        for l in lines {
            let ns = l as NSString, all = NSRange(location: 0, length: ns.length)
            if let m = talk.firstMatch(in: l, range: all) {
                let pre = ns.substring(with: m.range(at: 1)), a = ns.substring(with: m.range(at: 2)), b = ns.substring(with: m.range(at: 3))
                let gap = m.range(at: 4).length, oldW = a.count + old.count + b.count + gap
                let tok = a + new + b
                room = min(room, oldW - 1 - a.count - b.count)
                let pad = oldW - tok.count
                out.append(pre + tok + String(repeating: " ", count: max(1, pad)) + ns.substring(from: m.range.location + m.range.length))
                found = true
            } else if timed.firstMatch(in: l, range: all) == nil, let m = tier.firstMatch(in: l, range: all) {
                let lead = ns.substring(with: m.range(at: 1)), gap = m.range(at: 2).length
                let oldW = old.count + gap
                room = min(room, oldW - 1)
                out.append(lead + new.lowercased() + String(repeating: " ", count: max(1, oldW - new.count)) + ns.substring(from: m.range.location + m.range.length))
                found = true
            } else if !l.hasPrefix(" "), !l.hasPrefix("\t"), timed.firstMatch(in: l, range: all) == nil {
                // headings, data lines and notes: the speaker's id as a whole word
                let r = word.stringByReplacingMatches(in: l, range: all, withTemplate: NSRegularExpression.escapedTemplate(for: new))
                if r != l { found = true }
                out.append(r)
            } else { out.append(l) }
        }
        if !found { return .failure(.notFound) }
        if new.count > room { return .failure(.tooLong(room)) }
        return .success(out)
    }
}

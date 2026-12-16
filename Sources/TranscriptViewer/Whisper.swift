import Foundation
import WhisperKit

/// Which speech recognition makes the words.
enum Recogniser: String, CaseIterable, Identifiable {
    case mac, whisper
    var id: String { rawValue }
    var label: String { self == .mac ? "macOS (fast, nothing to download)" : "Whisper (slower, often better; one download of about 630 MB)" }
    static var chosen: Recogniser {
        get { Recogniser(rawValue: UserDefaults.standard.string(forKey: "recogniser") ?? "") ?? .mac }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "recogniser") }
    }
}

/// Whisper on this Mac, through WhisperKit. The model is fetched once from Hugging Face and kept in the app's own folder;
/// after that nothing is sent or fetched.
enum WhisperWords {
    static let model = "large-v3-v20240930_626MB"
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Chil/whisper", isDirectory: true)
    }
    static var kept: WhisperKit?        // the loaded model, for the next clip

    static func recognise(audio: URL, language: String, say: @escaping (String) -> Void) async throws -> [SpokenWord] {
        let pipe: WhisperKit
        if let k = kept { pipe = k } else {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            say("Getting the Whisper model (about 630 MB, first time only)")
            var last = -1
            let modelFolder: URL
            do {
                modelFolder = try await WhisperKit.download(variant: model, downloadBase: folder) { p in
                    let pc = Int(p.fractionCompleted * 100)
                    if pc >= last + 5 { last = pc; say("Getting the Whisper model: \(pc)%") }
                }
            } catch { throw WordsError("The Whisper model could not be downloaded. Check the network, or choose the macOS recognition. \(error.localizedDescription)") }
            say("Loading the Whisper model (slow the first time)")
            do { pipe = try await WhisperKit(WhisperKitConfig(model: model, modelFolder: modelFolder.path, download: false)) }
            catch { throw WordsError("The Whisper model could not be loaded. \(error.localizedDescription)") }
            kept = pipe
        }
        say("Recognising the words with Whisper")
        var o = DecodingOptions()
        o.language = String(language.prefix(2)).lowercased()
        o.wordTimestamps = true
        o.skipSpecialTokens = true
        let results: [TranscriptionResult] = try await pipe.transcribe(audioPath: audio.path, decodeOptions: o)
        var out: [SpokenWord] = []
        for r in results {
            for seg in r.segments {
                for w in seg.words ?? [] {
                    let text = w.word.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { continue }
                    out.append(SpokenWord(w: text, t0: Double(w.start), t1: Double(w.end), p: Double(w.probability)))
                }
            }
        }
        return out
    }
}

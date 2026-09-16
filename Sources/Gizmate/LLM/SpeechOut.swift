import AVFoundation
import Foundation
import NaturalLanguage

/// Reads a gizmo's answer out loud — the `.speak` result mode.
///
/// macOS's own synthesizer by default, with a voice picked for the language
/// the text is written in; OpenAI's `/v1/audio/speech` only when the person
/// turned that on in Settings › General and a key is on file. It used to be
/// the other way round, OpenAI whenever a key existed and the system's
/// default voice otherwise, and an install without the key read Korean with
/// an English voice while the run's reply said delivered (tester1 round 8,
/// N7). Every install has the macOS voices; the choice is the person's.
@MainActor
enum SpeechOut {
    /// OpenAI's ceiling for one request. Past it the call 400s, so a long
    /// answer is spoken up to here rather than not at all.
    private static let inputLimit = 4096

    /// Held, not local: `AVAudioPlayer` stops the moment it deallocates, so a
    /// player that only lives inside `play` never makes a sound.
    private static var player: AVAudioPlayer?
    private static let synthesizer = AVSpeechSynthesizer()

    /// Settings › General, "Speak with OpenAI's voice". Off by default.
    static let usesOpenAIKey = "speechUsesOpenAI"
    static var usesOpenAI: Bool { UserDefaults.standard.bool(forKey: usesOpenAIKey) }

    /// One of the voices in OpenAI's TTS guide (alloy, ash, ballad, coral,
    /// echo, fable, nova, onyx, sage, shimmer, verse, marin, cedar). A defaults
    /// key rather than a settings row until someone asks to change it.
    private static var voice: String {
        UserDefaults.standard.string(forKey: "gizmoSpeechVoice") ?? "alloy"
    }

    static func speak(_ text: String) {
        let spoken = String(text.prefix(inputLimit))
        guard !spoken.isEmpty else { return }
        // Two answers talking over each other is worse than either alone.
        stop()
        guard usesOpenAI, let key = KeychainStore.apiKey(for: .openAI) else {
            speakLocally(spoken)
            return
        }
        Task { @MainActor in
            guard let data = try? await synthesize(spoken, key: key), play(data) else {
                speakLocally(spoken)
                return
            }
        }
    }

    static func stop() {
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    // MARK: The language, and a voice for it

    /// The language the text is written in, as NaturalLanguage sees it:
    /// "ko", "en", "zh-Hans". nil when it cannot tell (a number, a URL).
    static func languageCode(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }

    /// A system voice as the choice sees it, so the choice can be tested
    /// without the voices this Mac happens to have installed.
    struct VoiceCandidate: Equatable {
        var identifier: String
        /// BCP 47 as AVSpeechSynthesisVoice reports it: "ko-KR", "zh-CN".
        var language: String
        /// `AVSpeechSynthesisVoiceQuality.rawValue`: default 1, enhanced 2, premium 3.
        var quality: Int
    }

    /// The best voice for a language code: an exact match first, then the
    /// region NaturalLanguage's script implies (zh-Hans is zh-CN, zh-Hant is
    /// zh-TW), then any voice of that language, the highest quality of them.
    /// nil leaves the synthesizer to its default voice.
    static func chooseVoice(forLanguage code: String?, among voices: [VoiceCandidate]) -> VoiceCandidate? {
        guard let code else { return nil }
        let base = String(code.split(separator: "-").first ?? Substring(code))
        let preferredRegions = ["zh-Hans": ["zh-CN"], "zh-Hant": ["zh-TW", "zh-HK"]][code] ?? []
        let tiers: [(VoiceCandidate) -> Bool] = [
            { $0.language == code },
            { preferredRegions.contains($0.language) },
            { $0.language == base || $0.language.hasPrefix(base + "-") || $0.language.hasPrefix(base + "_") },
        ]
        for tier in tiers {
            if let best = voices.filter(tier).max(by: { $0.quality < $1.quality }) { return best }
        }
        return nil
    }

    private static func speakLocally(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        let installed = AVSpeechSynthesisVoice.speechVoices().map {
            VoiceCandidate(identifier: $0.identifier, language: $0.language, quality: $0.quality.rawValue)
        }
        if let chosen = chooseVoice(forLanguage: languageCode(of: text), among: installed) {
            utterance.voice = AVSpeechSynthesisVoice(identifier: chosen.identifier)
        }
        synthesizer.speak(utterance)
    }

    private static func synthesize(_ text: String, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "gpt-4o-mini-tts",
            "voice": voice,
            "input": text,
            "response_format": "mp3"
        ])
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func play(_ data: Data) -> Bool {
        guard let made = try? AVAudioPlayer(data: data) else { return false }
        player = made
        return made.play()
    }
}

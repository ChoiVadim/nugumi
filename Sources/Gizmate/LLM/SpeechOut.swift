import AVFoundation
import Foundation
import NaturalLanguage
import GizmateToolAgentCore

/// How fast `delivery.speak` reads: the three words the guide gives, or the
/// synthesizer's own number. tester1 round 10, request 8: "read the selected
/// Korean aloud slowly" left Gizmate's speech, and the voice the person
/// chose, for `say -r 110` in a script, because speak had no speed.
struct GizmoSpeechRate: Equatable, Sendable {
    /// `AVSpeechUtterance.rate`: 0 to 1, with the system default in the middle.
    let utteranceRate: Float

    static let defaultUtteranceRate = AVSpeechUtteranceDefaultSpeechRate
    static let slow = GizmoSpeechRate(utteranceRate: defaultUtteranceRate * 0.75)
    static let normal = GizmoSpeechRate(utteranceRate: defaultUtteranceRate)
    static let fast = GizmoSpeechRate(utteranceRate: defaultUtteranceRate * 1.25)
    static let words: [String: GizmoSpeechRate] = ["slow": .slow, "normal": .normal, "fast": .fast]

    /// What the catalog says `config.rate` takes.
    static let contract = "How fast to read: slow, normal or fast, or a number on the synthesizer's scale, 0 to 1 (0.5 is normal)."

    init(utteranceRate: Float) { self.utteranceRate = utteranceRate }

    /// From `execution.config.rate`; nil is normal. Anything else is refused
    /// with what the key takes, at staging and again at the run.
    init(config value: GizmoValueV2?) throws {
        guard let value else { self = .normal; return }
        if let word = value.stringValue, let rate = Self.words[word] { self = rate; return }
        if let number = value.numberValue, (0...1).contains(number) { self.init(utteranceRate: Float(number)); return }
        throw GizmoPlatformError.execution("config.rate is \(value.platformPreview); delivery.speak takes rate slow, normal or fast, or a number from 0 to 1 on the synthesizer's scale (0.5 is normal).")
    }

    /// OpenAI's `speed`: 1 is normal, and its 0.25 to 4 covers the scale above.
    var openAISpeed: Double { Double(utteranceRate / Self.defaultUtteranceRate) }
}

/// The language `delivery.speak` reads in when the gizmo knows it, as
/// `config.language`: a BCP 47 code. Without it the language is read off
/// the text, and a short text the detector is unsure of is read in the
/// person's own language (tester1 round 18, D1: "OK" was Polish).
enum GizmoSpeechLanguage {
    /// What the catalog says `config.language` takes.
    static let contract = "The language to read in, as a BCP 47 code (ko, en-GB, zh-Hans), when the gizmo knows it; without it the language is read off the text, and a short text the detector is unsure of (OK, a name) is read in the person's own language."

    /// From `execution.config.language`; nil when absent. Anything but a
    /// language tag is refused with what the key takes, at staging and at
    /// the run.
    static func code(config value: GizmoValueV2?) throws -> String? {
        guard let value else { return nil }
        if let code = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), isTag(code) { return code }
        throw GizmoPlatformError.execution("config.language is \(value.platformPreview); delivery.speak takes language as a BCP 47 code (ko, en-GB, zh-Hans), or no language to read the text's own.")
    }

    /// A language subtag of two or three letters, then optional script and
    /// region subtags: what a voice's language looks like.
    private static func isTag(_ code: String) -> Bool {
        code.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z]{4})?(-([A-Za-z]{2}|[0-9]{3}))?$"#, options: .regularExpression) != nil
    }
}

/// What a speech is read with, for a run's reply. An agent that cannot hear
/// the Mac (a locked screen, a remote session, the eval) confirms from this
/// that Korean got a Korean voice and slow was slow, as it confirms a copy by
/// its bytes (tester1 round 11, N4). It is what the speech started with: an
/// OpenAI request that fails afterwards falls back to a macOS voice.
struct SpeechReceipt: Equatable {
    /// macOS or OpenAI.
    var engine: String
    /// The voice's name: "Yuna", or OpenAI's "alloy"; nil when nothing was read.
    var voice: String?
    /// The voice's own language, "ko-KR"; nil for OpenAI's, which reads any.
    var voiceLanguage: String?
    /// The language read off the text, "ko"; nil when it could not tell.
    var language: String?
    /// On the scale config.rate takes, 0.5 being normal.
    var rate: Float
    /// Why nothing was read: no installed voice speaks `language`, and
    /// Gizmate never reads a text in another language's voice. nil when it
    /// was read.
    var notRead: String? = nil

    var detail: [String: GizmoValueV2] {
        var detail: [String: GizmoValueV2] = ["engine": .string(engine), "rate": .number(Double(rate))]
        if let voice { detail["voice"] = .string(voice) }
        if let voiceLanguage { detail["voiceLanguage"] = .string(voiceLanguage) }
        if let language { detail["language"] = .string(language) }
        return detail
    }
}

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

    /// Starts reading and says what with; nil when there is nothing to read,
    /// and a receipt whose `notRead` says why when no installed voice speaks
    /// the text's language. `language` is the gizmo's own word on the
    /// language, from config.language; nil reads the text's.
    @discardableResult
    static func speak(_ text: String, rate: GizmoSpeechRate = .normal, language: String? = nil) -> SpeechReceipt? {
        let spoken = String(text.prefix(inputLimit))
        guard !spoken.isEmpty else { return nil }
        guard usesOpenAI, let key = KeychainStore.apiKey(for: .openAI) else {
            return speakLocally(spoken, rate: rate, language: language)
        }
        // Two answers talking over each other is worse than either alone.
        stop()
        Task { @MainActor in
            guard let data = try? await synthesize(spoken, key: key, speed: rate.openAISpeed), play(data) else {
                speakLocally(spoken, rate: rate, language: language)
                return
            }
        }
        return SpeechReceipt(engine: "OpenAI", voice: voice, voiceLanguage: nil, language: language ?? self.language(of: spoken), rate: rate.utteranceRate)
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

    /// Below this the detector is guessing: "OK" was Polish at 0.29, "Hi"
    /// Catalan at 0.80 and "No" Portuguese at 0.26, while a sentence in
    /// any language is 0.96 and up. (tester1 round 18, D1.)
    static let sureLanguageConfidence = 0.9

    /// The language to read the text in: the one the detector is sure of,
    /// or, when it is guessing (a short text), the person's own: whichever
    /// of their languages the detector rates highest, else their first.
    /// nil when the text has no language at all (a number). Not the
    /// recognizer's hints, which turn a French sentence English outright.
    static func language(of text: String, preferredLanguages: [String] = Locale.preferredLanguages) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 10).filter { $0.key != .undetermined }
        guard let top = hypotheses.max(by: { $0.value < $1.value }) else { return nil }
        if top.value >= sureLanguageConfidence { return top.key.rawValue }
        let own = preferredLanguages.map(baseLanguage)
        let rated = own.compactMap { code in hypotheses.first { baseLanguage($0.key.rawValue) == code }.map { (code, $0.value) } }
        if let best = rated.max(by: { $0.1 < $1.1 }) { return best.0 }
        return own.first ?? top.key.rawValue
    }

    /// "en" of "en-KR", "zh" of "zh-Hans".
    static func baseLanguage(_ code: String) -> String {
        String(code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(code))
    }

    /// The region a language is spoken in by default, from CLDR's likely
    /// subtags: fr is fr-FR, pt is pt-BR, zh-Hans is zh-CN, zh-Hant is zh-TW.
    /// (tester1 round 18, D2: French got Amélie, fr-CA, on a Mac with
    /// French (France) voices installed.)
    static func likelyRegionCode(_ code: String) -> String? {
        guard let region = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).region?.identifier else { return nil }
        return baseLanguage(code) + "-" + region
    }

    /// The script a language code implies: Hans for zh-CN, Hant for zh-TW and zh-HK.
    private static func likelyScript(_ code: String) -> String? {
        Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).script?.identifier
    }

    /// A system voice as the choice sees it, so the choice can be tested
    /// without the voices this Mac happens to have installed.
    struct VoiceCandidate: Equatable {
        var identifier: String
        /// BCP 47 as AVSpeechSynthesisVoice reports it: "ko-KR", "zh-CN".
        var language: String
        /// `AVSpeechSynthesisVoiceQuality.rawValue`: default 1, enhanced 2, premium 3.
        var quality: Int
        /// What a person calls it: "Yuna".
        var name = ""
    }

    /// The best voice for a language code: an exact match first, then the
    /// region the person's own languages name for it (en-GB when they list
    /// en-GB; en-KR names no voice's region and falls through), then the
    /// language's default region (fr-FR before fr-CA, ko-KR, en-US; the
    /// region a script implies, zh-Hans being zh-CN), then a voice of the
    /// same script (zh-HK for zh-Hant), then any voice of that language,
    /// the highest quality of them. nil when no installed voice speaks it.
    static func chooseVoice(forLanguage code: String?, among voices: [VoiceCandidate],
                            preferredLanguages: [String] = Locale.preferredLanguages) -> VoiceCandidate? {
        guard let code else { return nil }
        let base = baseLanguage(code)
        let own = Set(preferredLanguages.filter { baseLanguage($0) == base })
        let likely = likelyRegionCode(code)
        let script = likelyScript(code)
        let tiers: [(VoiceCandidate) -> Bool] = [
            { $0.language == code },
            { own.contains($0.language) },
            { $0.language == likely },
            { baseLanguage($0.language) == base && likelyScript($0.language) == script },
            { baseLanguage($0.language) == base },
        ]
        for tier in tiers {
            if let best = voices.filter(tier).max(by: { $0.quality < $1.quality }) { return best }
        }
        return nil
    }

    /// Why a text in `code` was not read: no installed voice speaks it, and
    /// Gizmate never reads a text in another language's voice. It used to,
    /// and an Icelandic sentence came out as Samantha's English phonemes with
    /// the reply saying delivered (tester1 round 19 N3). The first sentence
    /// is the Ring's line; the rest tells the agent where a voice comes from.
    nonisolated static func noVoiceReason(_ code: String) -> String {
        let name = Locale(identifier: "en").localizedString(forIdentifier: code)
        let language = name == nil || name == code ? code : "\(name!) (\(code))"
        return "no voice installed for \(language), so the text was not read. Gizmate never reads a text in another language's voice; add one under System Settings › Accessibility › Spoken Content › System Voice › Manage Voices, or, on a delivery.speak operation, set config.language to a language a voice speaks."
    }

    /// The voice the macOS synthesizer reads a text with, and the receipt
    /// for it. A text with a language no installed voice speaks is not read:
    /// the voice is nil and the receipt's `notRead` says why. A text with no
    /// language at all (a number) is read in the default voice.
    static func localReading(of text: String, rate: GizmoSpeechRate, language configured: String? = nil, among voices: [VoiceCandidate],
                             defaultVoice: VoiceCandidate?, preferredLanguages: [String] = Locale.preferredLanguages) -> (voice: VoiceCandidate?, receipt: SpeechReceipt) {
        let language = configured ?? self.language(of: text, preferredLanguages: preferredLanguages)
        let chosen = chooseVoice(forLanguage: language, among: voices, preferredLanguages: preferredLanguages)
        if chosen == nil, let language {
            return (nil, SpeechReceipt(engine: "macOS", voice: nil, voiceLanguage: nil, language: language, rate: rate.utteranceRate, notRead: noVoiceReason(language)))
        }
        let reading = chosen ?? defaultVoice
        return (chosen, SpeechReceipt(engine: "macOS", voice: reading.map { $0.name.isEmpty ? $0.identifier : $0.name } ?? "default",
                                      voiceLanguage: reading?.language, language: language, rate: rate.utteranceRate))
    }

    @discardableResult
    private static func speakLocally(_ text: String, rate: GizmoSpeechRate, language: String?) -> SpeechReceipt {
        let candidate = { (voice: AVSpeechSynthesisVoice) in
            VoiceCandidate(identifier: voice.identifier, language: voice.language, quality: voice.quality.rawValue, name: voice.name)
        }
        let reading = localReading(of: text, rate: rate, language: language, among: AVSpeechSynthesisVoice.speechVoices().map(candidate),
                                   defaultVoice: AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode()).map(candidate))
        // Nothing to read it with: nothing is read, and whatever is playing goes on.
        guard reading.receipt.notRead == nil else { return reading.receipt }
        // Two answers talking over each other is worse than either alone.
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate.utteranceRate
        if let chosen = reading.voice {
            utterance.voice = AVSpeechSynthesisVoice(identifier: chosen.identifier)
        }
        synthesizer.speak(utterance)
        return reading.receipt
    }

    private static func synthesize(_ text: String, key: String, speed: Double) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "gpt-4o-mini-tts",
            "voice": voice,
            "input": text,
            "speed": speed,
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

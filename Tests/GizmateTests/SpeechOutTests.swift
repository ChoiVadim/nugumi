import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 8, N7: "read my clipboard aloud, in whatever language it
/// is in" read Korean with an English voice on an install without an
/// OpenAI key. The local path picks a voice for the language the text is
/// in, and OpenAI's voice is the person's choice in Settings, not a
/// consequence of a key being on file.
@MainActor
final class SpeechOutTests: XCTestCase {
    private let voices: [SpeechOut.VoiceCandidate] = [
        .init(identifier: "com.apple.voice.compact.en-US.Samantha", language: "en-US", quality: 1, name: "Samantha"),
        .init(identifier: "com.apple.voice.premium.en-US.Zoe", language: "en-US", quality: 3),
        .init(identifier: "com.apple.voice.compact.en-GB.Daniel", language: "en-GB", quality: 1),
        .init(identifier: "com.apple.voice.compact.ko-KR.Yuna", language: "ko-KR", quality: 1),
        .init(identifier: "com.apple.voice.enhanced.ko-KR.Yuna", language: "ko-KR", quality: 2, name: "Yuna"),
        .init(identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN", quality: 1),
        .init(identifier: "com.apple.voice.compact.zh-TW.Meijia", language: "zh-TW", quality: 1),
        .init(identifier: "com.apple.voice.compact.ja-JP.Kyoko", language: "ja-JP", quality: 1),
        .init(identifier: "com.apple.voice.compact.fr-CA.Amelie", language: "fr-CA", quality: 1, name: "Amélie"),
        .init(identifier: "com.apple.voice.compact.fr-FR.Thomas", language: "fr-FR", quality: 1, name: "Thomas"),
        .init(identifier: "com.apple.voice.compact.zh-HK.Sinji", language: "zh-HK", quality: 1),
    ]

    /// The tester's Mac: English, Korean and Russian, all in the Korean region.
    private let korea = ["en-KR", "ko-KR", "ru-KR"]

    /// tester1 round 18, D1: "OK" was read by Zosia, pl-PL. When the detector
    /// is guessing, the person's own languages settle it; a sentence in any
    /// language is still read in that language.
    func testAShortTextTheDetectorIsUnsureOfIsReadInThePersonsOwnLanguage() {
        XCTAssertEqual(SpeechOut.languageCode(of: "OK"), "pl", "the raw detector's guess, the fixture")
        XCTAssertEqual(SpeechOut.language(of: "OK", preferredLanguages: korea), "en")
        XCTAssertEqual(SpeechOut.language(of: "Hi", preferredLanguages: korea), "en")
        XCTAssertEqual(SpeechOut.language(of: "Thanks", preferredLanguages: korea), "en")
        XCTAssertEqual(SpeechOut.language(of: "Привет", preferredLanguages: korea), "ru", "the likeliest of the person's languages, not their first")
        XCTAssertEqual(SpeechOut.language(of: "OK", preferredLanguages: ["ko-KR"]), "ko", "none of theirs among the guesses: their first")
        XCTAssertEqual(SpeechOut.language(of: "Bonjour, la réunion commence à trois heures.", preferredLanguages: korea), "fr", "sure: the text's own language")
        XCTAssertEqual(SpeechOut.language(of: "오늘 회의는 세 시에 시작합니다.", preferredLanguages: ["en-US"]), "ko")
        XCTAssertEqual(SpeechOut.language(of: "Meeting moved to 3pm.", preferredLanguages: ["ko-KR"]), "en")
        XCTAssertNil(SpeechOut.language(of: "12345", preferredLanguages: korea), "no language at all")
        XCTAssertEqual(SpeechOut.sureLanguageConfidence, 0.9)
        let reading = SpeechOut.localReading(of: "OK", rate: .normal, among: voices, defaultVoice: voices[0], preferredLanguages: korea)
        XCTAssertEqual(reading.voice?.language, "en-US")
        XCTAssertEqual(reading.receipt.language, "en")
        XCTAssertEqual(reading.voice?.identifier, "com.apple.voice.premium.en-US.Zoe", "the best English voice, so the reply names it and an agent can check without hearing it")
        XCTAssertEqual(reading.receipt.voiceLanguage, "en-US")
    }

    /// tester1 round 18, D2: French got Amélie (fr-CA) with French (France)
    /// voices installed. A language's default region's voice, unless the
    /// person's languages name a region for it.
    func testTheVoiceIsTheLanguagesDefaultRegionUnlessThePersonNamesOne() {
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "fr", among: voices, preferredLanguages: korea)?.name, "Thomas")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "fr", among: voices, preferredLanguages: ["en-CA", "fr-CA"])?.name, "Amélie", "the person's own region")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "en", among: voices, preferredLanguages: ["en-GB"])?.language, "en-GB", "over a better voice of another region")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "en", among: voices, preferredLanguages: korea)?.identifier, "com.apple.voice.premium.en-US.Zoe", "en-KR names no voice's region")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "en-GB", among: voices, preferredLanguages: korea)?.language, "en-GB", "a code with a region is exact")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "zh-Hant", among: voices.filter { $0.language != "zh-TW" }, preferredLanguages: korea)?.language, "zh-HK", "the same script before the other")
        XCTAssertEqual(SpeechOut.likelyRegionCode("fr"), "fr-FR")
        XCTAssertEqual(SpeechOut.likelyRegionCode("pt"), "pt-BR")
        XCTAssertEqual(SpeechOut.likelyRegionCode("zh-Hans"), "zh-CN")
        XCTAssertEqual(SpeechOut.likelyRegionCode("ko"), "ko-KR")
        let french = SpeechOut.localReading(of: "Bonjour, la réunion commence à trois heures.", rate: .normal, among: voices, defaultVoice: voices[0], preferredLanguages: korea)
        XCTAssertEqual(french.receipt.detail["voice"], .string("Thomas"))
        XCTAssertEqual(french.receipt.detail["voiceLanguage"], .string("fr-FR"))
        XCTAssertEqual(french.receipt.detail["language"], .string("fr"))
    }

    /// config.language is the gizmo's own word: no detection, and the
    /// receipt names it.
    func testAConfiguredLanguageIsReadWithoutDetection() throws {
        let reading = SpeechOut.localReading(of: "OK", rate: .normal, language: "ko", among: voices, defaultVoice: voices[0], preferredLanguages: korea)
        XCTAssertEqual(reading.voice?.identifier, "com.apple.voice.enhanced.ko-KR.Yuna")
        XCTAssertEqual(reading.receipt.language, "ko")
        XCTAssertEqual(try GizmoSpeechLanguage.code(config: .string("en-GB")), "en-GB")
        XCTAssertEqual(try GizmoSpeechLanguage.code(config: .string(" zh-Hans ")), "zh-Hans")
        XCTAssertNil(try GizmoSpeechLanguage.code(config: nil))
        for bad: GizmoValueV2 in [.string("Korean"), .string(""), .number(3), .bool(true), .string("en_US")] {
            XCTAssertThrowsError(try GizmoSpeechLanguage.code(config: bad), "\(bad)") { error in
                XCTAssertTrue(error.localizedDescription.contains("delivery.speak takes language as a BCP 47 code (ko, en-GB, zh-Hans)"), error.localizedDescription)
            }
        }
    }

    func testTheLanguageIsReadOffTheText() {
        XCTAssertEqual(SpeechOut.languageCode(of: "안녕하세요, 오늘 회의는 세 시에 시작합니다."), "ko")
        XCTAssertEqual(SpeechOut.languageCode(of: "The expert tool chosen for the job at hand."), "en")
        XCTAssertEqual(SpeechOut.languageCode(of: "今日の会議は三時に始まります。"), "ja")
    }

    func testTheBestVoiceOfTheTextsLanguageIsChosen() {
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "ko", among: voices)?.identifier, "com.apple.voice.enhanced.ko-KR.Yuna",
                       "the enhanced Korean voice over the compact one")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "en", among: voices)?.identifier, "com.apple.voice.premium.en-US.Zoe")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "ja", among: voices)?.language, "ja-JP")
    }

    func testChineseScriptsPickTheirRegion() {
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "zh-Hans", among: voices)?.language, "zh-CN")
        XCTAssertEqual(SpeechOut.chooseVoice(forLanguage: "zh-Hant", among: voices)?.language, "zh-TW")
    }

    func testNoLanguageOrNoVoiceLeavesTheDefault() {
        XCTAssertNil(SpeechOut.chooseVoice(forLanguage: nil, among: voices))
        XCTAssertNil(SpeechOut.chooseVoice(forLanguage: "sw", among: voices), "no Swahili voice installed: nothing to read it with")
    }

    /// tester1 round 11, N4: a speak delivery's reply said only delivered,
    /// and an agent that cannot hear the Mac could not tell that Korean got a
    /// Korean voice or that slow was slow. The receipt names both.
    func testTheReceiptNamesTheVoiceTheLanguageAndTheRate() throws {
        let slow = try GizmoSpeechRate(config: .string("slow"))
        let reading = SpeechOut.localReading(of: "안녕하세요, 오늘 회의는 세 시에 시작합니다.", rate: slow, among: voices, defaultVoice: voices[0])
        XCTAssertEqual(reading.voice?.identifier, "com.apple.voice.enhanced.ko-KR.Yuna")
        XCTAssertEqual(reading.receipt.detail, ["engine": .string("macOS"), "voice": .string("Yuna"), "voiceLanguage": .string("ko-KR"),
                                                "language": .string("ko"), "rate": .number(Double(slow.utteranceRate))])
    }

    /// tester1 round 19 N3: an Icelandic sentence was read by Samantha,
    /// en-US, and the reply said delivered, language is, voiceLanguage
    /// en-US. A text whose language no installed voice speaks is not read,
    /// never in another language's voice, and the receipt says why and
    /// where a voice comes from.
    func testWithNoVoiceForTheLanguageNothingIsReadAndTheReceiptSaysWhy() {
        let reading = SpeechOut.localReading(of: "สวัสดีครับ วันนี้ประชุมเริ่มบ่ายสามโมง", rate: .normal, among: voices, defaultVoice: voices[0])
        XCTAssertNil(reading.voice, "no Thai voice installed: nothing is read, not the default voice either")
        XCTAssertEqual(reading.receipt.language, "th")
        XCTAssertNil(reading.receipt.voice)
        XCTAssertNil(reading.receipt.voiceLanguage)
        XCTAssertEqual(reading.receipt.notRead, SpeechOut.noVoiceReason("th"))
        let reason = SpeechOut.noVoiceReason("th")
        XCTAssertTrue(reason.hasPrefix("no voice installed for Thai (th), so the text was not read. "), reason)
        XCTAssertTrue(reason.contains("System Settings › Accessibility › Spoken Content › System Voice › Manage Voices"), reason)
        XCTAssertEqual(GizmoDeliveryReceipt.headline(of: reason), "no voice installed for Thai (th), so the text was not read")
        XCTAssertEqual(reading.receipt.detail, ["engine": .string("macOS"), "language": .string("th"), "rate": .number(0.5)], "no voice to name")

        // A configured language nobody speaks is the same, by its code.
        let configured = SpeechOut.localReading(of: "Meeting moved to 3pm.", rate: .normal, language: "xx", among: voices, defaultVoice: voices[0])
        XCTAssertNil(configured.voice)
        XCTAssertTrue(configured.receipt.notRead?.hasPrefix("no voice installed for xx, so the text was not read.") == true, configured.receipt.notRead ?? "")

        // A text with no language at all is read in the default voice.
        let number = SpeechOut.localReading(of: "12345", rate: .normal, among: voices, defaultVoice: voices[0])
        XCTAssertNil(number.receipt.language)
        XCTAssertNil(number.receipt.notRead)
        XCTAssertEqual(number.receipt.voice, "Samantha")
    }

    func testTheGuideAndGizmosRunSayWhatASpeakReceiptHolds() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("engine, voice, voiceLanguage, language and rate for speak"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("a text in a language no installed voice speaks is not read at all, never in another language's voice, and the deliveries entry says delivered false with reason no voice installed for that language and where to add one"))
        let run = MCPToolCatalog.tools.first { $0.method == "gizmos.run" }
        XCTAssertTrue(run?.description.contains("voice, language and rate for speak") == true, run?.description ?? "")
    }

    func testOpenAIIsOffUntilThePersonTurnsItOn() {
        let key = SpeechOut.usesOpenAIKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { saved.map { UserDefaults.standard.set($0, forKey: key) } ?? UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(SpeechOut.usesOpenAI)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(SpeechOut.usesOpenAI)
    }
}

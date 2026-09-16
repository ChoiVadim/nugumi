import XCTest
@testable import Gizmate

/// tester1 round 8, N7: "read my clipboard aloud, in whatever language it
/// is in" read Korean with an English voice on an install without an
/// OpenAI key. The local path picks a voice for the language the text is
/// in, and OpenAI's voice is the person's choice in Settings, not a
/// consequence of a key being on file.
@MainActor
final class SpeechOutTests: XCTestCase {
    private let voices: [SpeechOut.VoiceCandidate] = [
        .init(identifier: "com.apple.voice.compact.en-US.Samantha", language: "en-US", quality: 1),
        .init(identifier: "com.apple.voice.premium.en-US.Zoe", language: "en-US", quality: 3),
        .init(identifier: "com.apple.voice.compact.en-GB.Daniel", language: "en-GB", quality: 1),
        .init(identifier: "com.apple.voice.compact.ko-KR.Yuna", language: "ko-KR", quality: 1),
        .init(identifier: "com.apple.voice.enhanced.ko-KR.Yuna", language: "ko-KR", quality: 2),
        .init(identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN", quality: 1),
        .init(identifier: "com.apple.voice.compact.zh-TW.Meijia", language: "zh-TW", quality: 1),
        .init(identifier: "com.apple.voice.compact.ja-JP.Kyoko", language: "ja-JP", quality: 1),
    ]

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
        XCTAssertNil(SpeechOut.chooseVoice(forLanguage: "sw", among: voices), "no Swahili voice installed: the synthesizer's default")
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

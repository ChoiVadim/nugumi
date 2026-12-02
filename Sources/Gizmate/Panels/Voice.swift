import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

/// User-authored "About you" background appended to every system prompt so the
/// model picks meanings relevant to this user (e.g. "RLS" → Row-Level Security
/// for a developer, not Restless Legs Syndrome). Deliberately manual and
/// transparent — the user writes it in Settings; nothing is auto-learned.
enum UserAboutContext {
    static let maxLength = 1000
    static let defaultsKey = "aboutUserContext"

    static var text: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// Appends the background section to a system prompt. Returns the prompt
    /// unchanged when the user wrote nothing, so empty stays zero-cost.
    static func appending(to prompt: String, about: String? = nil) -> String {
        let trimmed = (about ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return prompt }
        return prompt + """


        Background about the user, in their own words:
        \(String(trimmed.prefix(maxLength)))

        Use this background only to disambiguate terms and choose the meaning most relevant to this user. Do not change the output's tone, style, language, or format because of it unless it explicitly says to. Never mention this background in the output.
        """
    }
}

/// The person's dictionary and snippets as one prompt block, for `gizmate.context()`.
enum Voice {
    static func glossarySection(for snippets: [Snippet], includeSnippets: Bool) -> String {
        let usable = snippets.filter(\.isUsable)
        guard !usable.isEmpty else { return "" }

        let expansions = includeSnippets ? usable.filter { $0.kind == .snippet } : []
        let dictionaryTerms = usable.filter { $0.kind == .dictionaryTerm }
        guard !expansions.isEmpty || !dictionaryTerms.isEmpty else { return "" }

        var sections: [String] = []
        sections.append(#"Glossary — apply these user-saved rules exactly when relevant."#)

        if !expansions.isEmpty {
            let lines = expansions.map { snippet -> String in
                let trigger = promptLine(snippet.trigger)
                let value = promptLine(snippet.value)
                return "- \"\(trigger)\" → \(value)"
            }
            sections.append("Snippets — expand BEFORE rewriting for tone/style. After expansion, treat the expanded text as canonical and do not paraphrase it:\n" + lines.joined(separator: "\n"))
        }

        if !dictionaryTerms.isEmpty {
            let lines = dictionaryTerms.map { "- \(promptLine($0.trigger))" }
            sections.append("Dictionary — preserve these terms verbatim. Never translate, paraphrase, or alter spelling/capitalization:\n" + lines.joined(separator: "\n"))
        }

        return "\n\n" + sections.joined(separator: "\n\n")
    }


    private static func promptLine(_ text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

enum AppCategory: String, CaseIterable, Codable {
    case personalMessages
    case workMessages
    case email
    case other

    /// A raw value this build no longer knows decodes as `.other` rather than
    /// throwing. `CustomAppAssignment` is decoded as one array, so a single
    /// unknown category would otherwise take *every* per-app assignment down
    /// with it — which is exactly what retiring the `custom` category would
    /// have done to anyone who had used it.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AppCategory(rawValue: raw) ?? .other
    }

    var displayName: String {
        switch self {
        case .personalMessages: return "Personal messages"
        case .workMessages: return "Work messages"
        case .email: return "Email"
        case .other: return "Other"
        }
    }

}

enum WritingStyle: String, CaseIterable, Codable {
    case formal
    case polite
    case casual

    var displayName: String {
        switch self {
        case .formal: return "Formal"
        case .polite: return "Polite"
        case .casual: return "Casual"
        }
    }

    /// Language-neutral description of the register. The per-language
    /// grammatical realization is appended by `promptDescription(for:)`.
    private var registerSummary: String {
        switch self {
        case .formal:
            return "highest formal register — the way you'd write to a senior client, superior, or in a business letter. No exclamation marks unless the source had them. This register overrides any informality implied by the app context."
        case .polite:
            return "polite, friendly register, the way you'd write to a colleague, acquaintance, or in a warm but professional message. This register overrides any informality implied by the app context. Never use the em dash (—), and don't substitute an en dash in its place; the long dash reads as AI writing and is out of place in a warm, conversational message. Use a comma, a period and a new sentence, or parentheses instead."
        case .casual:
            return "casual register, the way you'd write to a close friend. Lighter punctuation; periods optional at the ends of short messages. Conversational rhythm. Never use the em dash (—), and don't substitute an en dash in its place; the long dash reads as AI writing and clashes with a casual message. Use a comma, a period and a new sentence, or parentheses instead."
        }
    }

    /// Per-language grammatical realization of each register, keyed by
    /// `TranslationLanguage.id`. The output language is always known at
    /// prompt-build time, so only the matching language's rule is injected —
    /// keeping the prompt lean. Add a language = add one line per style; a
    /// language absent here falls back to `registerSummary` alone.
    private static let languageRules: [WritingStyle: [String: String]] = [
        .formal: [
            "en": "In English: NO contractions — write 'I am', 'cannot', 'I would', 'do not' in full. Complete, well-structured sentences. Open deferentially when it fits ('I hope you are well', 'Thank you for your message') and close formally ('Kind regards', 'Best regards', 'Sincerely'). Precise, slightly formal vocabulary (request, regarding, assistance, apologise, kindly, at your earliest convenience); soften requests fully ('Could you kindly...', 'I would be grateful if you could...', 'Would it be possible to...'). No slang, no abbreviations, no emoji, no exclamation marks. Professional and modern, never pompous or archaic. Example: 'can you send me the report?' → 'Could you kindly send me the report at your earliest convenience? I would be most grateful.'",
            "ko": "In Korean: use 합쇼체 (-습니다 / -십시오), never 해요체 and never 반말.",
            "ja": "In Japanese: use です/ます with deferential phrasing.",
            "ru": "In Russian: use Вы with full formal constructions.",
            "de": "In German: use Siezen (Sie/Ihnen) with formal salutations and closings; full sentences, no slangy contractions.",
            "fr": "In French: use vouvoiement (vous) with formal phrasing and closings (e.g. « Je vous prie d'agréer »).",
            "es": "In Spanish: use usted with deferential phrasing and complete sentences.",
            "zh-Hans": "In Chinese: use 您 with respectful set phrases (请, 麻烦您, 敬请) and no slang.",
        ],
        .polite: [
            "en": "In English: contractions are welcome (I'd, you're, can't, won't) — this is the warm, everyday professional register of a friendly email to a colleague. Complete but relaxed sentences. A light greeting ('Hi', 'Hope you're well') and a friendly sign-off ('Thanks so much', 'Best', 'Cheers') fit naturally. Plain, direct words (ask, about, help, sorry, sure) with lightly softened requests ('Could you...', 'Would you mind...', 'When you get a chance...'). At most one exclamation mark; the warmth comes from word choice, not punctuation. No slang and no texting abbreviations (no lmk/btw/tmrw). Example: 'can you send me the report?' → 'Hi! Could you send me the report when you get a chance? Thanks so much.'",
            "ko": "In Korean: use 해요체 (-아요 / -어요 / -해요), not 합쇼체 and not 반말.",
            "ja": "In Japanese: use です/ます in their everyday softer form.",
            "ru": "In Russian: use Вы with conversational warmth.",
            "de": "In German: use Sie in a warm, friendly tone — still Siezen, but conversational, not stiff.",
            "fr": "In French: use vous in a warm, friendly tone — polite but approachable.",
            "es": "In Spanish: use usted in a warm, friendly tone (or tú where the context is clearly informal).",
            "zh-Hans": "In Chinese: use 您 or 你 with a warm, polite tone and 请 where natural.",
        ],
        .casual: [
            "en": "In English: how you'd actually text a close friend. Heavy contractions and reductions (gonna, wanna, kinda, lemme, dunno, 'cause), short fragments and the odd run-on, blunt and direct ('sure', 'my bad', 'no worries', 'sounds good'). Everyday texting abbreviations are fine (lmk, btw, idk, tbh, rn, tmrw) but NOT loud Gen-Z slang — that's a separate mode. Keep natural casual capitalization (still capitalize names and sentence starts), light punctuation: periods optional on short messages, '...' and a single '!' fine. Drop formal greetings and sign-offs — 'hey' or nothing. Example: 'I will be unable to attend the meeting tomorrow, I apologize' → 'Hey, can't make the meeting tmrw, my bad'",
            "ko": "In Korean: use 반말 (-해, -야, -지), never 해요체 and never 합쇼체.",
            "ja": "In Japanese: use plain form (だ/する).",
            "ru": "In Russian: use ты-forms.",
            "de": "In German: use Duzen (du/dir) with relaxed phrasing and everyday contractions (geht's, hab's).",
            "fr": "In French: use tutoiement (tu) with relaxed everyday phrasing and common contractions (t'as, j'sais).",
            "es": "In Spanish: use tú (or vos where regionally natural), relaxed and conversational.",
            "zh-Hans": "In Chinese: use 你 with relaxed, conversational phrasing and everyday particles (啊, 吧, 呢).",
        ],
    ]

    /// Register description tailored to one target language: the neutral
    /// summary plus that language's specific rule when one exists.
    func promptDescription(for languageID: String) -> String {
        guard let rule = WritingStyle.languageRules[self]?[languageID] else {
            return registerSummary
        }
        return "\(registerSummary) \(rule)"
    }

    /// The style currently in effect for `category`, honoring the user's saved
    /// per-category choice and falling back to the category default.
    static func resolved(for category: AppCategory) -> WritingStyle {
        let key = "writingStyle.\(category.rawValue)"
        if let raw = UserDefaults.standard.string(forKey: key),
           let style = WritingStyle(rawValue: raw) {
            return style
        }
        return category.defaultWritingStyle
    }
}

extension AppCategory {
    /// Default register when the user hasn't picked one for this category.
    var defaultWritingStyle: WritingStyle {
        switch self {
        case .personalMessages: return .casual
        case .workMessages, .other: return .polite
        case .email: return .formal
        }
    }
}


enum AppCategoryClassifier {
    static let bundleIDMap: [String: AppCategory] = [
        "com.apple.mail": .email,
        "com.microsoft.Outlook": .email,
        "com.readdle.smartemail-Mac": .email,
        "com.superhuman.electron": .email,
        "com.tinyspeck.slackmacgap": .workMessages,
        "com.microsoft.teams2": .workMessages,
        "com.microsoft.teams": .workMessages,
        "com.linkedin.LinkedIn": .workMessages,
        "com.apple.MobileSMS": .personalMessages,
        "com.apple.iChat": .personalMessages,
        "ru.keepcoder.Telegram": .personalMessages,
        "org.telegram.desktop": .personalMessages,
        "net.whatsapp.WhatsApp": .personalMessages,
        // KakaoTalk is deliberately NOT mapped: in Korea it is as much a work
        // channel as a personal one, and personalMessages defaults to casual
        // (반말) — too risky to assume. Unmapped → .other → polite (해요체),
        // safe in both directions. Users can assign it via custom app rules.
        "com.hnc.Discord": .personalMessages,
    ]

    /// User-added app→category assignments. Take precedence over `bundleIDMap`.
    /// Kept in sync by `GizmateApp` from persisted `CustomAppAssignment`s.
    static var userOverrides: [String: AppCategory] = [:]
    /// Built-in `bundleIDMap` apps the user removed — treated as unclassified.
    static var suppressedBuiltIns: Set<String> = []

    static func category(for bundleID: String?) -> AppCategory {
        guard let id = bundleID else { return .other }
        if let override = userOverrides[id] { return override }
        if suppressedBuiltIns.contains(id) { return .other }
        if let mapped = bundleIDMap[id] { return mapped }
        let lower = id.lowercased()
        if lower.contains("mail") || lower.contains("outlook") { return .email }
        if lower.contains("slack") || lower.contains("teams") { return .workMessages }
        return .other
    }

    /// Category of the current frontmost app, by bundle ID.
    static func frontmostCategory() -> AppCategory {
        category(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }
}

/// A user-added app→category assignment, persisted in UserDefaults.
struct CustomAppAssignment: Codable, Equatable {
    let bundleID: String
    let name: String
    let category: AppCategory
}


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

enum TextNormalizer {
    /// The selection as a gizmo receives it, from the Ring, a shortcut or an
    /// acquisition: exactly as selected, with only its line endings made
    /// `\n`, the same text an agent's preview passes inline. The prose
    /// cleaner below joined every line and stripped indentation, so code and
    /// Markdown reached a gizmo as one line while its preview passed
    /// (tester1 round 12, N1).
    static func selectedText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The translation-era cleaner, for the shipped prose actions and the
    /// translation flows: it joins a PDF's wrapped lines and tidies spacing.
    /// Text whose lines carry meaning (`looksStructured`) is left as
    /// selected, only its blank edges trimmed.
    static func cleanedSelection(_ text: String) -> String {
        var cleaned = normalizedBaseText(text)
        if looksStructured(cleaned) {
            var lines = cleaned.components(separatedBy: "\n")
            while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
            while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
            return lines.joined(separator: "\n")
        }

        cleaned = cleaned.replacingOccurrences(
            of: #"(?<=\p{L})-\n(?=\p{L})"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"(?<=[.!?。！？])\s*(?=[▶•●▪▸])"#,
            with: "\n",
            options: .regularExpression
        )
        return cleanedStructuredSource(cleaned)
    }

    /// Fenced code (``` … ```) is the model's own whitespace: an answer that
    /// echoes code lost every line's indentation here (tester1 round 12 N2),
    /// so a fenced block passes through untouched and only the prose around
    /// it is cleaned. An unterminated fence runs to the end.
    static func cleanedTranslation(_ text: String) -> String {
        var segments: [(code: Bool, lines: [String])] = [(false, [])]
        for line in normalizedBaseText(text).components(separatedBy: "\n") {
            let fence = line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
            if fence, !segments[segments.count - 1].code {
                segments.append((true, [line]))
            } else if fence {
                segments[segments.count - 1].lines.append(line)
                segments.append((false, []))
            } else {
                segments[segments.count - 1].lines.append(line)
            }
        }
        return segments.map { $0.code ? $0.lines.joined(separator: "\n") : cleanedProse($0.lines.joined(separator: "\n")) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static func cleanedProse(_ text: String) -> String {
        var cleaned = text

        // Rule #1: the em dash (—) is banned everywhere, unconditionally — every
        // style, every mode, every backend, gen-z on or off. This is the single
        // chokepoint all output flows through, so stripping here covers all paths.
        cleaned = removingEmDashes(cleaned)

        cleaned = cleaned.replacingOccurrences(
            of: #"[ \t]+\n"#,
            with: "\n",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\n{3,}"#,
            with: "\n\n",
            options: .regularExpression
        )
        // A line's leading whitespace stays: code the model quoted without a
        // fence, and a nested list's depth, are that whitespace (tester1
        // round 12 N2, still flat in round 13 when the model did not fence).
        // Only runs inside a line collapse.
        cleaned = cleaned.replacingOccurrences(
            of: #"(?<=\S)[ \t]{2,}"#,
            with: " ",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"(?<=\S)[ \t]+([,.;:!?…])"#,
            with: "$1",
            options: .regularExpression
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Code or Markdown: a fenced block, a heading, a table, a nested list,
    /// a line that opens a block (`{`, `(`, `[`, `:`) with an indented line
    /// under it, or indentation on at least half of its lines. The opener
    /// rule is for code whose bodies are short and whose closers are not
    /// indented: `if (ready) {`, one indented call, `}` and a call after it
    /// were one line before the model saw them (tester1 round 12 N2).
    static func looksStructured(_ text: String) -> Bool {
        let lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return false }
        var indented = 0
        var tableRows = 0
        var previousOpened = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { return true }
            if trimmed.range(of: #"^#{1,6} "#, options: .regularExpression) != nil { return true }
            if trimmed.hasPrefix("|") { tableRows += 1 }
            let opened = previousOpened
            previousOpened = trimmed.last.map { "{([:".contains($0) } ?? false
            guard line.hasPrefix(" ") || line.hasPrefix("\t") else { continue }
            if opened { return true }
            indented += 1
            if trimmed.range(of: #"^(?:[-*+•]|\d+[.)]) "#, options: .regularExpression) != nil { return true }
        }
        return tableRows >= 2 || indented * 2 >= lines.count
    }

    static func looksMeaningful(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var letterCount = 0
        var hasIdeographOrKana = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                letterCount += 1
            }
            switch scalar.value {
            case 0x3040...0x30FF,     // Hiragana + Katakana
                 0x3400...0x4DBF,     // CJK Unified Ideographs Extension A
                 0x4E00...0x9FFF,     // CJK Unified Ideographs
                 0xAC00...0xD7AF,     // Hangul Syllables
                 0xF900...0xFAFF:     // CJK Compatibility Ideographs
                hasIdeographOrKana = true
            default:
                break
            }
        }

        if hasIdeographOrKana { return true }
        return letterCount >= 2
    }

    static func cleanedDraftMessage(_ text: String) -> String {
        var cleaned = normalizedBaseText(text)

        cleaned = cleaned.replacingOccurrences(
            of: #"[ \t]+\n"#,
            with: "\n",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\n[ \t]+"#,
            with: "\n",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"[ \t]{2,}"#,
            with: " ",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\n{4,}"#,
            with: "\n\n\n",
            options: .regularExpression
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedBaseText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
    }

    /// Deterministic backstop for the universal em-dash ban (rule #1). Replaces
    /// the em dash (—) / horizontal bar (―), and a space-padded en dash (–) used
    /// as a clause separator, with a comma. An unspaced en dash inside a numeric
    /// range (2020–2021) is left untouched. Runs on every `cleanedTranslation`
    /// call, so it applies to all styles, modes, and backends without exception.
    private static func removingEmDashes(_ text: String) -> String {
        var result = text.replacingOccurrences(
            of: #"\s*[\x{2014}\x{2015}]\s*"#,
            with: ", ",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"\s\x{2013}\s"#,
            with: ", ",
            options: .regularExpression
        )
        // Heal artifacts: a comma the source already had adjacent to the dash,
        // and a dash that sat at the end of a line or the whole message.
        result = result.replacingOccurrences(
            of: #",\s*,"#,
            with: ",",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #",(\s*(?:\n|$))"#,
            with: "$1",
            options: .regularExpression
        )
        return result
    }

    private static func cleanedStructuredSource(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var resultLines: [String] = []
        var currentLine = ""

        func flushCurrentLine() {
            guard !currentLine.isEmpty else { return }
            resultLines.append(currentLine)
            currentLine = ""
        }

        for rawLine in lines {
            let line = cleanedInlineText(rawLine)
            if line.isEmpty {
                flushCurrentLine()
                if resultLines.last != "" {
                    resultLines.append("")
                }
                continue
            }

            if isStructuralLine(line) {
                flushCurrentLine()
                currentLine = line
                continue
            }

            if currentLine.isEmpty {
                currentLine = line
            } else {
                currentLine += joiningTextBetween(currentLine, and: line) + line
            }
        }

        flushCurrentLine()

        while resultLines.last == "" {
            resultLines.removeLast()
        }

        return resultLines
            .joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanedInlineText(_ text: String) -> String {
        var cleaned = text
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        cleaned = cleaned.replacingOccurrences(
            of: #"\s+([,.;:!?…])"#,
            with: "$1",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"([(])\s+"#,
            with: "$1",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\s+([)])"#,
            with: "$1",
            options: .regularExpression
        )
        return cleaned
    }

    private static func isStructuralLine(_ text: String) -> Bool {
        text.range(
            of: #"^\s*(?:[▶•●▪▸◆◇○◦\-–—*]|\d+[.)]|[A-Za-z][.)])\s*"#,
            options: .regularExpression
        ) != nil
    }

    private static func joiningTextBetween(_ left: String, and right: String) -> String {
        guard let last = left.unicodeScalars.last, let first = right.unicodeScalars.first else {
            return " "
        }

        let noSpaceBefore = CharacterSet(charactersIn: ",.;:!?…)]}）】」』")
        let noSpaceAfter = CharacterSet(charactersIn: "([{（【「『")
        if noSpaceBefore.contains(first) || noSpaceAfter.contains(last) {
            return ""
        }

        return " "
    }
}

struct CompositionSettings: Equatable {
    let style: WritingStyle
    let snippets: [Snippet]

    /// The writing-style directive injected into compose prompts.
    func writingStyleDirective(for languageID: String) -> String {
        style.promptDescription(for: languageID)
    }
}

final class TranslationCache {
    private let maxEntries: Int
    private var entries: [String: String] = [:]
    private var keysByRecentUse: [String] = []

    init(maxEntries: Int = 200) {
        self.maxEntries = maxEntries
    }

    func translation(for text: String, targetLanguage: TranslationLanguage, thinkingLevel: ThinkingLevel) -> String? {
        let key = cacheKey(for: text, targetLanguage: targetLanguage, thinkingLevel: thinkingLevel)
        guard let translation = entries[key] else {
            return nil
        }

        markRecentlyUsed(key)
        return translation
    }

    func store(_ translation: String, for text: String, targetLanguage: TranslationLanguage, thinkingLevel: ThinkingLevel) {
        let key = cacheKey(for: text, targetLanguage: targetLanguage, thinkingLevel: thinkingLevel)
        guard !key.isEmpty, !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        entries[key] = translation
        markRecentlyUsed(key)
        trimIfNeeded()
    }

    private func cacheKey(for text: String, targetLanguage: TranslationLanguage, thinkingLevel: ThinkingLevel) -> String {
        "\(targetLanguage.id):\(thinkingLevel.rawValue):\(TextNormalizer.cleanedSelection(text))"
    }

    private func markRecentlyUsed(_ key: String) {
        keysByRecentUse.removeAll { $0 == key }
        keysByRecentUse.append(key)
    }

    private func trimIfNeeded() {
        while keysByRecentUse.count > maxEntries, let oldestKey = keysByRecentUse.first {
            keysByRecentUse.removeFirst()
            entries.removeValue(forKey: oldestKey)
        }
    }
}


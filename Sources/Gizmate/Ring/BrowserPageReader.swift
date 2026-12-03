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

/// Contextual ring entry that reveals the chat-summary time-range layer. Non-nil
/// only when the frontmost app is a supported messenger — see
/// `GizmateApp.makeSummarizeOption`. `run` is coordinator-owned: it opens the
/// chat archive, matches the frontmost chat, fetches messages in the chosen
/// range, and panels the summary through the existing `translate(...)` path.
/// Reads the text of the web page open in a browser window straight off the
/// Accessibility tree. No Apple Events entitlement, no per-browser TCC
/// Automation prompt, no "Allow JavaScript from Apple Events" toggle — it
/// rides on the Accessibility permission Gizmate already holds.
enum BrowserPageReader {
    /// Frontmost apps that get the ring's summarize-page button. WebKit
    /// builds its AX tree eagerly; Chromium-based browsers build it lazily
    /// (see the attribute pokes in `webArea`).
    private static let browserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "company.thebrowser.Browser",   // Arc
        "com.naver.whale",
        "org.mozilla.firefox",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "at.studio.AsideBrowser",       // Aside
        "app.zen-browser.zen",          // Zen
    ]

    static func isBrowser(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return browserBundleIDs.contains(bundleID)
    }

    enum PageError: Error, CustomStringConvertible {
        case noWebArea
        case emptyPage
        var description: String {
            switch self {
            case .noWebArea: return "Couldn't find a readable web page in the browser window."
            case .emptyPage: return "The page has no readable text."
            }
        }
    }

    /// Matches the chat transcript's ~12k-token budget.
    private static let characterBudget = 48_000
    /// What the frontWindow record carries of a page (tester1 round 18,
    /// request 1: "summarise the page I am reading" had the address and the
    /// title and nothing to read). Well under the protocol's 1 MiB string.
    static let recordCharacterLimit = 200_000
    static var recordCharacterLimitText: String { recordCharacterLimit.formatted(.number.locale(Locale(identifier: "en_US"))) }
    // ponytail: hard node cap bounds the AX IPC walk on pathological pages;
    // raise if real pages come back truncated.
    static let nodeBudget = 20_000

    /// The page of `pid`'s focused browser window, for the frontWindow
    /// record: its address and its readable text off the biggest web area,
    /// found once for both, since waiting for the browser to build its
    /// tree is the slow part. Blocking AX round-trips: call off the main
    /// thread. A window with no web area has neither, and says so.
    static func page(pid: pid_t) -> BrowserPage {
        guard let webArea = webArea(pid: pid) else { return BrowserPage(textNote: PageError.noWebArea.description) }
        let reading = text(of: webArea, in: live, characters: recordCharacterLimit)
        return BrowserPage(url: url(of: webArea), text: reading.text, textNote: reading.note)
    }

    /// Collects the page text of `pid`'s focused browser window for the
    /// ring's page summary, top to bottom. Every AX call is a blocking mach
    /// IPC round-trip — call off the main thread.
    static func pageText(pid: pid_t) throws -> String {
        try pageTextAndURL(pid: pid).text
    }

    /// `pageText`, with the page's address read off the same web area.
    static func pageTextAndURL(pid: pid_t) throws -> (text: String, url: String?) {
        guard let webArea = webArea(pid: pid) else { throw PageError.noWebArea }
        guard let text = text(of: webArea, in: live, characters: characterBudget).text, text.count >= 40 else { throw PageError.emptyPage }
        return (text, url(of: webArea))
    }

    /// What a walk made of a web area: its text, and a note when the text
    /// was cut at the budget or when there is none.
    struct Reading: Equatable, Sendable {
        var text: String? = nil
        var note: String? = nil
    }

    /// How the walk sees a tree, so a test can hand it one with no browser
    /// in front. `live` reads `AXUIElement`s.
    struct Tree<Element> {
        let role: (Element) -> String?
        let value: (Element) -> String?
        let children: (Element) -> [Element]
    }

    static let live = Tree<AXUIElement>(role: role(of:), value: stringValue(of:), children: children(of:))

    /// The readable text of a web area: the area's own value when the
    /// browser exposes the page as one, otherwise its static text joined
    /// top to bottom, and in either case at most `limit` characters, the
    /// note saying so when the rest was cut.
    static func text<Element>(of webArea: Element, in tree: Tree<Element>, characters limit: Int, nodes: Int = nodeBudget) -> Reading {
        var cut = false
        let joined: String
        if let value = tree.value(webArea)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            joined = value
        } else {
            var parts: [String] = []
            var characters = limit
            var nodes = nodes
            collectText(webArea, in: tree, into: &parts, characters: &characters, nodes: &nodes, depth: 0, cut: &cut)
            joined = parts.joined(separator: "\n")
        }
        guard !joined.isEmpty else { return Reading(note: PageError.emptyPage.description) }
        if joined.count > limit { cut = true }
        return Reading(text: String(joined.prefix(limit)), note: cut ? cutNote(limit) : nil)
    }

    static func cutNote(_ limit: Int) -> String {
        "text is the first \(limit.formatted(.number.locale(Locale(identifier: "en_US")))) characters of the page; the rest was cut."
    }

    /// The focused window's page: the biggest web area, once the browser
    /// has built its tree. Up to two seconds of polling for one that has
    /// not (Chromium, on a page just opened).
    private static func webArea(pid: pid_t) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(pid)
        // Chromium only builds its renderer AX tree once an assistive client
        // shows up. AXManualAccessibility is its "an app wants the tree, not
        // VoiceOver" switch; a harmless no-op on Safari/WebKit.
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        for attempt in 0..<10 {
            if attempt > 0 { usleep(200_000) }
            // Older Chromium ignores AXManualAccessibility — fall back to the
            // VoiceOver flag, but only after the polite switch produced
            // nothing (it has known window-manager side effects).
            if attempt == 4 {
                AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
            guard let window = focusedWindow(of: appEl) else { continue }
            var areas: [AXUIElement] = []
            collectWebAreas(in: window, depth: 0, into: &areas)
            // A window can hold several web areas (sidebars, extension
            // popovers) — the page is the biggest one.
            if let biggest = areas.max(by: { area($0) < area($1) }), area(biggest) > 10_000 { return biggest }
        }
        return nil
    }

    private static func url(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXURLAttribute as CFString, &v) == .success, let value = v else { return nil }
        if let url = value as? URL { return url.absoluteString }
        return value as? String
    }

    private static func focusedWindow(of appEl: AXUIElement) -> AXUIElement? {
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &win) == .success,
              let winEl = win, CFGetTypeID(winEl) == AXUIElementGetTypeID() else { return nil }
        return (winEl as! AXUIElement)
    }

    private static func children(of el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success,
              let arr = v as? [AXUIElement] else { return [] }
        return arr
    }

    private static func role(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    private static func stringValue(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    private static func area(_ el: AXUIElement) -> CGFloat {
        var v: CFTypeRef?
        var size = CGSize.zero
        guard AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &v) == .success,
              let val = v, CFGetTypeID(val) == AXValueGetTypeID(),
              AXValueGetValue((val as! AXValue), .cgSize, &size) else { return 0 }
        return size.width * size.height
    }

    private static func collectWebAreas(in el: AXUIElement, depth: Int, into out: inout [AXUIElement]) {
        if depth > 24 || out.count >= 8 { return }
        if role(of: el) == "AXWebArea" { out.append(el); return }
        for child in children(of: el) { collectWebAreas(in: child, depth: depth + 1, into: &out) }
    }

    /// Depth-first, matching the page's visual top-to-bottom reading order.
    /// Buttons/links/headings all bottom out in AXStaticText leaves, so one
    /// role check covers the whole page (nav noise is the prompt's job).
    /// `cut` turns true the moment a node goes unvisited for the budget.
    private static func collectText<Element>(
        _ el: Element,
        in tree: Tree<Element>,
        into parts: inout [String],
        characters: inout Int,
        nodes: inout Int,
        depth: Int,
        cut: inout Bool
    ) {
        guard depth <= 64 else { return }
        nodes -= 1
        if tree.role(el) == kAXStaticTextRole {
            if let s = tree.value(el) {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    parts.append(trimmed)
                    characters -= trimmed.count + 1
                }
            }
            return
        }
        for child in tree.children(el) {
            guard characters > 0, nodes > 0 else { cut = true; return }
            collectText(child, in: tree, into: &parts, characters: &characters, nodes: &nodes, depth: depth + 1, cut: &cut)
        }
    }
}

/// What a browser's front window shows, for the frontWindow record: the page
/// address, its readable text, and a note when the text was cut or why there
/// is none.
struct BrowserPage: Equatable, Sendable {
    var url: String? = nil
    var text: String? = nil
    var textNote: String? = nil
}

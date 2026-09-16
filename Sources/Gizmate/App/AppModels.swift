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

enum MenuItemTag: Int {
    case permissionNotice = 100
    case accessibilitySettings = 101
    case permissionSeparator = 102
    case targetLanguage = 103
    case quit = 104
    case bootstrapNotice = 105
    case bootstrapAction = 106
    case bootstrapSeparator = 107
    case screenshotArea = 108
    case translateSelection = 109
    case draftTargetLanguage = 110
    case floatingDefaultMode = 111
    case thinkingLevel = 112
    case selectedModel = 113
    case checkForUpdates = 114
    case selectionDisplayMode = 115
    case usageStatsSummary = 116
    case writingStyle = 117
    case snippets = 119
    case keyboardShortcuts = 121
    case translateOrReplySelection = 122
    case resetSettings = 123
    case invisibilityMode = 124
    case contactSupport = 125
    case permissionsOnboarding = 126
    case mainWindow = 127
    case liveTranslation = 128
}

enum InvisibilityState {
    static let defaultsKey = "invisibilityModeEnabled"
    static let firstRunShownKey = "invisibilityModeFirstRunShown"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    static var currentSharingType: NSWindow.SharingType {
        isEnabled ? .none : .readOnly
    }

    static func apply(to window: NSWindow) {
        window.sharingType = currentSharingType
    }

    @MainActor
    static func applyToAllOpenWindows() {
        let type = currentSharingType
        for window in NSApp.windows {
            window.sharingType = type
        }
    }
}

enum BackendKind: Equatable {
    case ollama(requiresAccount: Bool)
    case cloud(CloudProvider)

    /// The context, in tokens, a request to a model of this backend can
    /// fill when the catalog does not say. Ollama loads a model with its own
    /// default context, 32K on a current install (`ollama ps` shows it),
    /// whatever the model's trained maximum; every cloud model on offer
    /// takes 128K or more. A prompt's input is cut to this before it is
    /// sent (`GizmoPromptExecutor.fit`), so the number errs low.
    var defaultContextTokens: Int {
        switch self {
        case .ollama: 32_768
        case .cloud: 128_000
        }
    }
}

struct LLMModel: Equatable {
    let id: String
    let apiModelID: String
    let shortName: String
    let displayName: String
    let backend: BackendKind
    let supportsImages: Bool
    /// The model's context window, in tokens, when the catalog knows it;
    /// nil for the backend's default.
    let contextTokens: Int?

    init(
        id: String,
        apiModelID: String? = nil,
        shortName: String,
        displayName: String,
        backend: BackendKind,
        supportsImages: Bool,
        contextTokens: Int? = nil
    ) {
        self.id = id
        self.apiModelID = apiModelID ?? id
        self.shortName = shortName
        self.displayName = displayName
        self.backend = backend
        self.supportsImages = supportsImages
        self.contextTokens = contextTokens
    }

    /// The context a request to this model is budgeted on, in tokens: the
    /// catalog's number or the backend's default. tester1 round 19 N1: a
    /// 151,037-character page went whole to a 32K slot, and one slot failed
    /// with the model's raw text while the other answered from the fragment
    /// Ollama kept, the instruction gone.
    var contextWindow: Int { contextTokens ?? backend.defaultContextTokens }

    var isCloud: Bool {
        if case .ollama(let requiresAccount) = backend { return requiresAccount }
        return false
    }

    var isOllama: Bool {
        if case .ollama = backend { return true }
        return false
    }

    var cloudProvider: CloudProvider? {
        if case .cloud(let provider) = backend { return provider }
        return nil
    }

    // Models are grouped by provider in the picker, so display names omit the
    // provider (it's the section header) and keep only the speed/tier hint.
    static let all: [LLMModel] = [
        // Ollama — curated defaults shown under their real model names, matching
        // whatever `/api/tags` discovers (see makeOllamaModel).
        .init(id: "gpt-oss:120b-cloud", shortName: "gpt-oss:120b", displayName: "gpt-oss:120b", backend: .ollama(requiresAccount: true),  supportsImages: false),
        .init(id: "gpt-oss:20b",        shortName: "gpt-oss:20b",  displayName: "gpt-oss:20b",  backend: .ollama(requiresAccount: false), supportsImages: false),
        // The one curated local vision model, so Ask Gizmate works on a
        // pure-Ollama setup (gpt-oss has no vision). Bare tag on purpose:
        // `ollama pull gemma4` registers as "gemma4:latest", and the two
        // spellings are unified via canonicalOllamaID.
        .init(id: "gemma4",             shortName: "Gemma 4",      displayName: "Gemma 4 (vision)", backend: .ollama(requiresAccount: false), supportsImages: true),
        // Cloud API-key providers (OpenAI, Anthropic, Gemini, OpenRouter) carry
        // NO hardcoded models — their catalogs come entirely from each provider's
        // /models call (see cloudModels(for:) / CloudModelCache). Until a key is
        // added and discovery runs, these picker sections are simply empty.
        // Subscription engines with no /models endpoint keep curated entries:
        // Claude Code below, and ChatGPT via CodexModelCache.fallbackSlugs.
        // Claude Code (Pro/Max subscription via OAuth — native /v1/messages).
        // Curated only: the OAuth scope is inference-only, so /models isn't
        // fetched for this provider (excluded from discovery).
        // Distinct ids (mirrors the codex/ prefix) so these never collide with
        // the .anthropic API-key Claude entries above — same model, different
        // backend. apiModelID keeps the real name sent to /v1/messages.
        .init(id: "claude-code/claude-haiku-4-5-20251001", apiModelID: "claude-haiku-4-5-20251001", shortName: "Claude Haiku 4.5",  displayName: "Claude Haiku 4.5 (fast)", backend: .cloud(.anthropicClaudeCode), supportsImages: true, contextTokens: 200_000),
        .init(id: "claude-code/claude-sonnet-4-6",         apiModelID: "claude-sonnet-4-6",         shortName: "Claude Sonnet 4.6", displayName: "Claude Sonnet 4.6",       backend: .cloud(.anthropicClaudeCode), supportsImages: true, contextTokens: 200_000),
        .init(id: "claude-code/claude-opus-4-8",           apiModelID: "claude-opus-4-8",           shortName: "Claude Opus 4.8",   displayName: "Claude Opus 4.8 (top)",   backend: .cloud(.anthropicClaudeCode), supportsImages: true, contextTokens: 200_000),
    ]

    /// Curated Ollama defaults (gpt-oss cloud + local). Always shown, even
    /// before the server reports anything, so users know the baseline.
    static let curatedOllamaModels = all.filter(\.isOllama)
    static let apiKeyModels = all.filter { $0.cloudProvider != nil }

    /// Models for one cloud provider, in `all` order. The picker headers use
    /// `CloudProvider.displayName`, so the section names match Cloud access.
    static func models(for provider: CloudProvider) -> [LLMModel] {
        apiKeyModels.filter { $0.cloudProvider == provider }
    }

    /// Picker list for one cloud provider: once /models discovery has run,
    /// exactly the models it returned (deduped, in response order). Before the
    /// first successful fetch, the curated floor from LLMModel.all.
    static func cloudModels(for provider: CloudProvider) -> [LLMModel] {
        mergedCloudModels(
            provider: provider,
            curated: models(for: provider),
            discovered: CloudModelCache.discovered(for: provider)
        )
    }

    /// Pure resolver (testable without UserDefaults). When discovery has run,
    /// returns ONLY the discovered models — no curated merge — in response
    /// order, deduped by canonical id (a dated + undated alias collapse to
    /// one). Claude Code shares model ids with the .anthropic provider, so its
    /// ids get a `claude-code/` prefix while apiModelID stays the bare id sent
    /// to /v1/messages. Defaults to supportsImages (the backend rejects images
    /// for text-only models; hiding usable models is worse). `discovered == nil`
    /// (never fetched) → curated floor unchanged.
    static func mergedCloudModels(
        provider: CloudProvider,
        curated: [LLMModel],
        discovered: [CloudModelDiscovery.DiscoveredModel]?
    ) -> [LLMModel] {
        guard let discovered, !discovered.isEmpty else { return curated }
        var seen = Set<String>()
        var out: [LLMModel] = []
        for model in discovered {
            guard seen.insert(CloudModelDiscovery.canonicalID(model.id)).inserted else { continue }
            let name = model.displayName
                ?? CloudModelDiscovery.prettyName(provider: provider, id: model.id)
            let id = provider == .anthropicClaudeCode ? "claude-code/\(model.id)" : model.id
            out.append(LLMModel(
                id: id,
                apiModelID: model.id,
                shortName: name,
                displayName: name,
                backend: .cloud(provider),
                supportsImages: true
            ))
        }
        return out
    }

    /// All Ollama models to offer: the curated Online/Offline defaults, then
    /// whatever the running server reported via `/api/tags` (see
    /// OllamaModelCache). When signed in, the server already lists the cloud
    /// catalog, so there's no hand-maintained cloud list to drift or collide
    /// with the curated entries. Deduped by id, curated entries win.
    static var ollamaModels: [LLMModel] {
        var seen = Set<String>()
        var out: [LLMModel] = []
        func add(_ model: LLMModel) {
            if seen.insert(canonicalOllamaID(model.id)).inserted { out.append(model) }
        }
        curatedOllamaModels.forEach(add)
        OllamaModelCache.discovered.map(makeOllamaModel).forEach(add)
        return out
    }

    static var localOllamaModels: [LLMModel] {
        ollamaModels.filter { !$0.isCloud }
    }

    static var ollamaCloudModels: [LLMModel] {
        ollamaModels.filter(\.isCloud)
    }

    /// Ollama cloud models served on the free tier (with usage limits), keyed by
    /// `shortName` so it matches both the curated entry and a discovered
    /// `-cloud`/`:cloud` tag (the suffix is stripped from shortName). Every other
    /// Ollama cloud model needs a paid Ollama plan.
    /// ponytail: hardcoded allowlist of one; widen if Ollama frees more models.
    static let freeOllamaCloudShortNames: Set<String> = ["gpt-oss:120b"]

    /// True for an Ollama cloud model that needs a *paid* Ollama plan — a free
    /// account isn't enough. Local models and free-tier cloud models are false.
    var requiresPaidOllamaPlan: Bool {
        guard isOllama, isCloud else { return false }
        return !LLMModel.freeOllamaCloudShortNames.contains(shortName)
    }

    /// Ollama treats a bare tag and ":latest" as the same model — "gemma4"
    /// pulls and lists as "gemma4:latest". Compare ids in this canonical form
    /// so curated entries match what `/api/tags` reports.
    static func canonicalOllamaID(_ id: String) -> String {
        id.hasSuffix(":latest") ? String(id.dropLast(":latest".count)) : id
    }

    /// Build an LLMModel for a raw Ollama model name (as it appears in
    /// `ollama list` / `/api/tags`). Cloud models carry either a `-cloud` or a
    /// `:cloud` suffix (e.g. `gpt-oss:120b-cloud`, `glm-5.1:cloud`).
    private static func makeOllamaModel(name: String) -> LLMModel {
        let isCloud = name.hasSuffix("-cloud") || name.hasSuffix(":cloud")
        let short = name
            .replacingOccurrences(of: "-cloud", with: "")
            .replacingOccurrences(of: ":cloud", with: "")
            .replacingOccurrences(of: ":latest", with: "")
        return LLMModel(
            id: name,
            apiModelID: name,
            shortName: short,
            // Local vs cloud is conveyed by the picker subsection header, so the
            // row is just the bare model name.
            displayName: short,
            backend: .ollama(requiresAccount: isCloud),
            // Vision support comes from the server's reported capabilities
            // (`/api/show`); only vision models surface in Ask Gizmate.
            supportsImages: OllamaModelCache.visionCapable.contains(name)
        )
    }

    /// Models served by the Codex (ChatGPT subscription) backend. The slugs
    /// come from CodexModelCache (live discovery → UserDefaults → fallback),
    /// so this list reflects whatever the user's account currently sees.
    static var codexModels: [LLMModel] {
        CodexModelCache.slugs.map { makeCodexModel(slug: $0) }
    }

    private static func makeCodexModel(slug: String) -> LLMModel {
        let pretty = slug
            .replacingOccurrences(of: "gpt-", with: "GPT-")
            .replacingOccurrences(of: "-mini", with: " mini")
            .replacingOccurrences(of: "-codex", with: " codex")
            .replacingOccurrences(of: "-spark", with: " spark")
            .replacingOccurrences(of: "-max", with: " max")
        return LLMModel(
            id: "codex/\(slug)",
            apiModelID: slug,
            shortName: pretty,
            // Grouped under the "ChatGPT" header, so no provider suffix here.
            displayName: pretty,
            backend: .cloud(.openAICodex),
            // Vision support varies by model — backend rejects images for
            // text-only slugs. Optimistic default avoids hiding usable models.
            supportsImages: true
        )
    }

    static let defaultModel = all[0]

    static func option(id: String) -> LLMModel {
        if id.hasPrefix("codex/") {
            let slug = String(id.dropFirst("codex/".count))
            return codexModels.first { $0.id == id } ?? makeCodexModel(slug: slug)
        }
        if let curated = all.first(where: { $0.id == id }) { return curated }
        // Discovered cloud models live outside `all`; resolve them so backend
        // dispatch and the menu label can find them (mirrors Ollama below).
        // Resolution depends on the persisted CloudModelCache: if the cache
        // was lost (e.g. defaults never flushed), a stored discovered id
        // silently falls back to defaultModel below — unlike curated ids,
        // which always resolve. Accepted best-effort trade-off.
        for provider in [CloudProvider.openAI, .anthropic, .gemini, .openRouter, .anthropicClaudeCode] {
            if let cloud = cloudModels(for: provider).first(where: { $0.id == id }) {
                return cloud
            }
        }
        if let ollama = ollamaModels.first(where: { $0.id == id }) { return ollama }
        // A stored ":latest" id must keep resolving after dedup collapses it
        // into the bare-tag curated entry (and vice versa).
        let canonical = canonicalOllamaID(id)
        if let ollama = ollamaModels.first(where: { canonicalOllamaID($0.id) == canonical }) { return ollama }
        return defaultModel
    }
}

/// Which model does a job, chosen by how heavy the job is.
///
/// Three weights, because Gizmate has three and not because a matrix looks
/// tidy. `fast` runs on every selection and wants to be cheap. `standard` is
/// the conversation, and it has to be able to read a picture the person
/// attached, which is a requirement of the tier rather than a tier of its own.
/// `deep` writes and repairs code against a strict protocol.
///
/// `deep` exists because its absence was a bug. The builder ran on `standard`,
/// inherited that tier's vision filter — a filter it has no use for, since it
/// writes Python and JSON — and with the list narrowed to vision-capable models
/// the default landed on a local Gemma that cannot hold the action envelope.
/// The heaviest job in the app was being chosen by a criterion that has nothing
/// to do with it. Anything hard and unattended belongs here.
enum ModelUseScope: String, CaseIterable {
    // Raw values keep their pre-rename spelling for the same reason the
    // defaults keys below do, one system over: `scope.rawValue` is reported to
    // analytics as `model_scope`, and renaming it would break the series rather
    // than rename it.
    case fast = "textActions"
    case standard = "askGizmate"
    case deep

    /// Persisted UserDefaults keys keep their pre-rename spelling — renaming them
    /// would silently reset every existing user's model choice.
    var defaultsKey: String {
        switch self {
        case .fast:
            return "textModelID"
        case .standard:
            return "askGizmateModelID"
        case .deep:
            return "deepModelID"
        }
    }

    func defaultModelID(legacySelectedModelID: String?) -> String {
        switch self {
        case .fast:
            if let legacySelectedModelID,
               LLMModel.all.contains(where: { $0.id == legacySelectedModelID }) {
                return legacySelectedModelID
            }
            return LLMModel.defaultModel.id
        case .standard:
            // No hardcoded cloud flagship anymore — the first vision-capable
            // model in `all` (Gemma 4 locally, or a curated Claude Code model)
            // is the safe default until the user picks one.
            return LLMModel.all.first(where: \.supportsImages)?.id ?? LLMModel.defaultModel.id
        case .deep:
            // Whatever the conversation is already using, because until this
            // tier existed that is literally what built every gizmo, and a new
            // row must not silently move anyone who had chosen well. Read from
            // defaults rather than from `standard`'s own default so a deliberate
            // choice carries and an accident does not.
            if let chosen = UserDefaults.standard.string(forKey: Self.standard.defaultsKey),
               LLMModel.all.contains(where: { $0.id == chosen }) {
                return chosen
            }
            // Nothing chosen: the app's baseline model, unfiltered. Note what
            // this is *not* — `first(where: \.supportsImages)`, which is what
            // `standard` uses and what put a small local vision model on the
            // heaviest job. There is no "strongest model" signal in the catalog
            // to sort by, so the honest fallback is the baseline, and
            // `EngineModelPreset` moves this to a real flagship the moment a
            // provider actually connects.
            return LLMModel.defaultModel.id
        }
    }

    func menuTitle(for model: LLMModel) -> String {
        switch self {
        case .fast:
            return "Fast: \(model.shortName)"
        case .standard:
            return "Standard: \(model.shortName)"
        case .deep:
            return "Deep: \(model.shortName)"
        }
    }

    func availableModels(from models: [LLMModel] = LLMModel.all) -> [LLMModel] {
        switch self {
        case .fast:
            return models
        case .standard:
            // The conversation is handed pictures, so a model that cannot read
            // one has nothing to say about the thing it was shown.
            return models.filter(\.supportsImages)
        case .deep:
            // Every model, deliberately. The builder writes Python and JSON and
            // never sees a picture on its own; a build started from one arrives
            // as the words the conversation wrote into the BUILD line. Filtering
            // this tier by vision is what put the heaviest job on a small local
            // model, so the filter that does not apply is not applied.
            return models
        }
    }
}

/// Per-engine model presets applied when an engine connects (key validated,
/// ChatGPT signed in, Ollama model installed) — see `applyEnginePreset`.
/// Everyday text gets the fast/cheap tier, Ask Gizmate the vision flagship.
enum EngineModelPreset {
    case ollama
    case cloud(CloudProvider)

    /// The model this preset puts in a slot, or nil to leave the slot alone.
    /// A choice that still works is never taken: only an untouched default,
    /// or a model a refresh has checked and found wanting, and only by a
    /// preset model that can serve right now. `force` is an engine the person
    /// just connected.
    func takes(_ scope: ModelUseScope, current: String, untouched: Bool, force: Bool,
               usable: (String) -> Bool, broken: (String) -> Bool) -> String? {
        guard let preset = modelID(for: scope), preset != current, usable(preset) else { return nil }
        guard force || untouched || broken(current) else { return nil }
        return preset
    }

    /// Preset model id per scope; nil when the engine has no candidate for
    /// that scope.
    func modelID(for scope: ModelUseScope) -> String? {
        switch self {
        case .ollama:
            switch scope {
            case .fast: return "gpt-oss:20b"
            // The one curated local model that reads a picture.
            case .standard: return "gemma4"
            // Not gemma4. Deep needs no vision and does need to hold a strict
            // action protocol across a dozen turns, which is the thing the
            // small vision model cannot do.
            case .deep: return "gpt-oss:20b"
            }
        case .cloud(.anthropicClaudeCode):
            return scope == .fast
                ? "claude-code/claude-sonnet-4-6"
                : "claude-code/claude-opus-4-8"
        case .cloud(.openAICodex):
            // Codex slugs are discovered per account — resolve against the
            // live catalog instead of hardcoding ids.
            let slugs = CodexModelCache.slugs
            let slug: String?
            switch scope {
            case .fast:
                slug = slugs.first { $0.hasSuffix("-mini") && !$0.contains("codex") } ?? slugs.first
            case .standard, .deep:
                slug = slugs.first { !$0.contains("mini") && !$0.contains("codex") } ?? slugs.first
            }
            return slug.map { "codex/\($0)" }
        case .cloud(let provider):
            // Discovery-only providers (OpenAI, Anthropic API key, Gemini,
            // OpenRouter): no hardcoded default — point at the first model the
            // API actually returned. nil until discovery lands, so applyEngine-
            // Preset leaves the slot put instead of jumping to a missing model.
            let models = LLMModel.cloudModels(for: provider)
            switch scope {
            case .fast: return models.first?.id
            case .standard: return (models.first(where: \.supportsImages) ?? models.first)?.id
            case .deep: return models.first?.id
            }
        }
    }
}

typealias OllamaModelOption = LLMModel

enum ThinkingLevel: String, CaseIterable {
    case low
    case medium
    case high

    var menuTitle: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    var settingsTitle: String {
        "Thinking: \(rawValue)"
    }
}

extension ModelUseScope {
    var thinkingDefaultsKey: String {
        switch self {
        case .fast:
            return "textThinkingLevel"
        case .standard:
            // Pre-rename spelling on purpose — see `defaultsKey`.
            return "askGizmateThinkingLevel"
        case .deep:
            return "deepThinkingLevel"
        }
    }

    func defaultThinkingLevel(legacyThinkingRawValue: String?) -> ThinkingLevel {
        switch self {
        case .fast:
            return legacyThinkingRawValue
                .flatMap(ThinkingLevel.init(rawValue:))
                ?? .low
        case .standard, .deep:
            return .high
        }
    }

    func thinkingMenuTitle(for level: ThinkingLevel) -> String {
        switch self {
        case .fast:
            return "Fast: \(level.menuTitle)"
        case .standard:
            return "Standard: \(level.menuTitle)"
        case .deep:
            return "Deep: \(level.menuTitle)"
        }
    }
}

enum FloatingButtonDefaultMode: String, CaseIterable {
    case translate
    case smartReply

    static func storedMode(rawValue: String?) -> FloatingButtonDefaultMode {
        guard let rawValue else { return .translate }
        if rawValue == "selection" {
            return .translate
        }
        return FloatingButtonDefaultMode(rawValue: rawValue) ?? .translate
    }

    var translationMode: TranslationMode {
        switch self {
        case .translate: return .selection
        case .smartReply: return .smartReply
        }
    }

    var menuTitle: String {
        switch self {
        case .translate: return "Main mode: translate"
        case .smartReply: return "Main mode: reply"
        }
    }
}

/// The old `pet` case is gone; a stored `"pet"` no longer parses and falls back
/// to `.floatingBar` in `GizmateApp.selectionDisplayMode` — no migration needed.
enum SelectionDisplayMode: String, CaseIterable {
    case floatingBar
    case off

    var menuTitle: String {
        switch self {
        case .floatingBar: return "Floating bar"
        case .off: return "Off"
        }
    }

    var settingsTitle: String {
        switch self {
        case .floatingBar: return "Display: floating bar"
        case .off: return "Display: off"
        }
    }
}

struct TranslationLanguage: Equatable {
    let id: String
    let displayName: String
    let promptName: String

    static let all: [TranslationLanguage] = [
        .init(id: "ru", displayName: "Russian", promptName: "Russian"),
        .init(id: "en", displayName: "English (US)", promptName: "English"),
        .init(id: "ko", displayName: "Korean", promptName: "Korean"),
        .init(id: "ja", displayName: "Japanese", promptName: "Japanese"),
        .init(id: "zh-Hans", displayName: "Chinese Simplified", promptName: "Simplified Chinese"),
        .init(id: "es", displayName: "Spanish", promptName: "Spanish"),
        .init(id: "fr", displayName: "French", promptName: "French"),
        .init(id: "de", displayName: "German", promptName: "German")
    ]

    static let defaultLanguage = all.first { $0.id == "en" } ?? all[0]
    static let defaultDraftLanguage = all.first { $0.id == "en" } ?? defaultLanguage

    static func language(id: String) -> TranslationLanguage {
        all.first { $0.id == id } ?? defaultLanguage
    }
}

/// Launch-at-login via the native ServiceManagement API (macOS 13+). The app
/// bundle registers *itself* as the login item — no separate helper target.
/// Callers MUST gate on `isRunningFromAppBundle`: `SMAppService` is meaningless
/// under `swift run` (no bundle) and the registration would point at the
/// transient `.build` binary.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
        } catch {
            NSLog("[Gizmate] Launch-at-login \(enabled ? "register" : "unregister") failed: \(error.localizedDescription)")
        }
    }
}


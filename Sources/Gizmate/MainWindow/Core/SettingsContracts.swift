import Foundation

// MARK: - Settings snapshot (reads)

/// Plain value-type mirror of every window-configurable setting. The host builds
/// one cheaply from UserDefaults; the bridge re-reads it after each mutation.
struct SettingsSnapshot {
    var targetLanguage: TranslationLanguage
    var draftTargetLanguage: TranslationLanguage
    var writingToggleAlternate: TranslationLanguage
    var selectionDisplayMode: SelectionDisplayMode
    var invisibilityEnabled: Bool
    var notesAccessEnabled: Bool = true
    /// Settings › General, "Speak with OpenAI's voice". Off reads results
    /// aloud with a macOS voice in the text's own language.
    var speechUsesOpenAI: Bool = false
    var launchAtLogin: Bool = false
    var writingStyles: [AppCategory: WritingStyle]
    // Named for the defaults keys they carry rather than for their tiers:
    // `textModelID` is `.fast`, `askGizmateModelID` is `.standard`. See
    // `ModelUseScope.defaultsKey` for why the old spellings stay.
    var textModelID: String
    var askGizmateModelID: String
    var deepModelID: String
    var textThinkingLevel: ThinkingLevel
    var askGizmateThinkingLevel: ThinkingLevel
    var deepThinkingLevel: ThinkingLevel
    var shortcuts: [GlobalShortcutAction: GlobalShortcut]
    /// Gizmos the person recorded a key for, by folder name. Sparse where
    /// `shortcuts` is total: a gizmo with no entry has no key.
    var gizmoShortcuts: [String: GlobalShortcut] = [:]
    var appsByCategory: [AppCategory: [AppRef]] = [:]
    /// The About you page's background text (`UserAboutContext.text`). In the
    /// snapshot so an agent reads it where the page does.
    var aboutYou: String = ""

    func writingStyle(for category: AppCategory) -> WritingStyle {
        writingStyles[category] ?? category.defaultWritingStyle
    }
    func apps(for category: AppCategory) -> [AppRef] {
        appsByCategory[category] ?? []
    }
    func modelID(for scope: ModelUseScope) -> String {
        switch scope {
        case .fast: return textModelID
        case .standard: return askGizmateModelID
        case .deep: return deepModelID
        }
    }
    func thinkingLevel(for scope: ModelUseScope) -> ThinkingLevel {
        switch scope {
        case .fast: return textThinkingLevel
        case .standard: return askGizmateThinkingLevel
        case .deep: return deepThinkingLevel
        }
    }
    func shortcut(for action: GlobalShortcutAction) -> GlobalShortcut {
        shortcuts[action] ?? action.defaultShortcut
    }
}

/// One app shown in a category's icon strip. `isBuiltIn` apps come from the
/// classifier's static map (removal suppresses them); others are user-added.
struct AppRef: Equatable, Hashable {
    let bundleID: String
    let name: String
    let isBuiltIn: Bool
}

// MARK: - Settings intents (writes with side effects)

/// Every write the window can make. The host routes each case through the SAME
/// code path the status-bar menu uses, so side effects (hotkey re-registration,
/// sharing-type, status icon, analytics, cache invalidation) fire identically.
enum SettingsIntent {
    case setTargetLanguage(TranslationLanguage)
    case setDraftTargetLanguage(TranslationLanguage)
    case setWritingToggleAlternate(TranslationLanguage)
    case setSelectionDisplayMode(SelectionDisplayMode)
    case setWritingStyle(WritingStyle, AppCategory)
    case addAppToCategory(AppCategory)
    case removeApp(String)
    case setThinkingLevel(ThinkingLevel, ModelUseScope)
    case chooseModel(String, ModelUseScope)
    case toggleInvisibility
    case setNotesAccess(Bool)
    case setSpeechUsesOpenAI(Bool)
    case setLaunchAtLogin(Bool)
    case recordShortcut(GlobalShortcutAction)
    case recordGizmoShortcut(String)
    case clearGizmoShortcut(String)
    // The value-taking siblings of the interactive intents above, for a
    // connected agent: nil restores the action's default.
    case setShortcut(GlobalShortcutAction, GlobalShortcut?)
    case addApp(bundleID: String, name: String, category: AppCategory)
    case setCredential(CloudProvider, String)
    case setAboutYou(String)
    /// The app's own keys only; a gizmo's key is cleared by itself.
    case resetShortcuts
    case signInCloud(CloudProvider)
    case signOutCloud(CloudProvider)
    case openOllamaInstall
    case launchOllama
    case openOllamaSignIn
    case refreshBootstrap
    case startModelPull(String)
    case cancelModelPull(String)
    case checkForUpdates
    case contactSupport
    case openPermissionsHelp
    case resetSettings
    case quit
}

// MARK: - Host

/// Implemented by `GizmateApp` in `GizmateApp+Settings.swift`.
@MainActor
protocol SettingsHost: AnyObject {
    func makeSettingsSnapshot() -> SettingsSnapshot
    func performSettingsIntent(_ intent: SettingsIntent)
    var snippets: SnippetsStore { get }
    var notes: NotesStore { get }
    func presentMainWindow(section: MainWindowSection?)
    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool
    func runCloudTest(for provider: CloudProvider) async -> CloudTestResult
    var bootstrapState: BootstrapState { get }
    /// Re-run the live engine health detection (pings the Ollama server, checks
    /// app presence, re-reads cloud keys). The window calls this on show/focus
    /// so the setup card reflects current reality — a server that died after
    /// launch must flip the steps back to "needs action".
    func refreshBootstrap()
    var ollamaModels: [OllamaModelOption] { get }
    var appVersionString: String { get }
    var isAppBundle: Bool { get }
    /// Display version of a pending update found by a background check, or nil.
    var availableUpdateVersion: String? { get }
    /// Bring up the install dialog for the pending update.
    func installAvailableUpdate()
}

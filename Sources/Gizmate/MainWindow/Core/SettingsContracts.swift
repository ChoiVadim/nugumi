import Foundation
import GizmateToolAgentCore

// MARK: - Settings snapshot (reads)

/// Plain value-type mirror of every window-configurable setting. The host builds
/// one cheaply from UserDefaults; the bridge re-reads it after each mutation.
struct SettingsSnapshot {
    var targetLanguage: TranslationLanguage
    var draftTargetLanguage: TranslationLanguage
    var writingToggleAlternate: TranslationLanguage
    var floatingDefaultMode: FloatingButtonDefaultMode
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
    /// Gizmos the user recorded a key for. Sparse where `shortcuts` is total:
    /// a gizmo with no entry has no key, there is no default to fall back to.
    var toolShortcuts: [UUID: GlobalShortcut] = [:]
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
    case setFloatingDefaultMode(FloatingButtonDefaultMode)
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
    case recordToolShortcut(UUID)
    case clearToolShortcut(UUID)
    // The value-taking siblings of the interactive intents above, for a
    // connected agent: nil restores the action's default.
    case setShortcut(GlobalShortcutAction, GlobalShortcut?)
    case setToolShortcut(UUID, GlobalShortcut)
    case addApp(bundleID: String, name: String, category: AppCategory)
    case setCredential(CloudProvider, String)
    case setAboutYou(String)
    // Built-ins only, on purpose: the Shortcuts panel never shows a gizmo's
    // binding, and a panel must not silently clear what it does not show. A
    // gizmo's key is set and removed in its own editor.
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
    var usageStats: UsageStatsStore { get }
    var snippets: SnippetsStore { get }
    var notes: NotesStore { get }
    var tools: ToolsStore { get }
    var ringLayout: RingLayoutStore { get }
    var builtInOverrides: BuiltInOverridesStore { get }
    var dock: DockStore { get }
    var folderHub: FolderHubStore { get }
    var gizmoPlatformService: GizmoPlatform? { get }
    var gizmoUIContext: GizmoUIContext? { get }
    var placementTools: [GizmateTool] { get }
    /// The one Ask conversation, shared by the capsule at the cursor and the
    /// docked chat. On `SettingsHost` rather than reached for through
    /// `GizmateSettingsBridge` for the reason every store here is: a dock
    /// outlives the main window by design.
    var askConversation: AskConversationStore { get }
    /// The last rows each surface gizmo's script printed. The dock draws
    /// from this the instant the pointer reaches the edge, before a refresh
    /// has had a chance to run.
    var surfaceRows: SurfaceRowsCache { get }
    /// Runs a surface gizmo's script because the pointer crossed a screen
    /// edge — never because the user pressed anything, so this can't ask for
    /// approval the way `runTool` can. An unapproved surface reports
    /// `.needsApproval` instead of running; see `SurfaceRefresh`.
    func refreshSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome
    /// Records the user's approval of the surface's *current* script — the
    /// dock's approve control calls this, and the press is the consent the
    /// hover trigger itself never has — then refreshes, so one click takes
    /// the panel from stale to live.
    func approveSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome
    /// Already implemented on `GizmateApp`; exposed so a docked gizmo's run
    /// button reaches the same path the Ring uses.
    func runTool(_ tool: GizmateTool, selection: String)
    /// The same, for the shipped actions.
    func performBuiltIn(_ id: RingActionID)
    /// Already implemented on `GizmateApp`; exposed here so a surface outside
    /// the main window (the dock) can lead back into it.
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
    /// The MCP server external agents connect to; nil where there is none.
    var agentServer: MCPServer? { get }
    /// The line Home shows to paste into an agent; nil until the shim is built.
    var agentConnectLine: String? { get }
}

// Hosts that only exercise legacy settings need not initialize the platform.
extension SettingsHost {
    var gizmoPlatformService: GizmoPlatform? { nil }
    var gizmoUIContext: GizmoUIContext? { nil }
    var placementTools: [GizmateTool] { tools.usableTools() }
    var agentServer: MCPServer? { nil }
    var agentConnectLine: String? { nil }
}

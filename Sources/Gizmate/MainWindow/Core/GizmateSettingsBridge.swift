import Combine
import Foundation
import GizmateToolAgentCore
import SwiftUI

// MARK: - Bridge (ObservableObject the SwiftUI tree binds to)

@MainActor
final class GizmateSettingsBridge: ObservableObject {
    weak var host: (any SettingsHost)?
    let usageStats: UsageStatsStore
    let snippets: SnippetsStore
    let notes: NotesStore
    let dock: DockStore
    let tools: ToolsStore
    let ringLayout: RingLayoutStore
    let builtInOverrides: BuiltInOverridesStore

    /// Where the window is. One published struct rather than three published
    /// vars: the sidebar level, the current page and the two memories move
    /// together, and a view that observes one of them observes all of them.
    @Published var navigation = MainWindowNavigationState()

    /// The current section. Setting it goes through `navigation.select`, so
    /// every caller — the sidebar, a deep link, a "Choose a Ring slot" button —
    /// updates the memories Back and the Settings row depend on.
    var section: MainWindowSection {
        get { navigation.section }
        set { navigation.select(newValue) }
    }

    /// The Settings row in the root sidebar.
    func openSettings() { navigation.openSettings() }

    /// The Back button in the settings sidebar.
    func leaveSettings() { navigation.leaveSettings() }
    /// Engine picked on the onboarding finale — that group's card leads the
    /// Providers tab. `nil` keeps the default order.
    @Published var engineSetupFocus: EngineSetupFocus?
    /// Non-nil while the "Choose a model" picker is open. Lives here (not in the
    /// section view) so the scrim is rendered at the window root and dims the
    /// sidebar too — a panel-scoped overlay can't paint past the detail column.
    @Published var modelPickerScope: ModelUseScope?
    /// Non-nil while the Ring tab's slot picker or prompt-tool editor is open.
    /// Same reason as `modelPickerScope`: the scrim belongs at the window root.
    /// Closed through `closeRingSheet()`, never by assigning `nil` directly.
    @Published var ringSheet: RingSheet?
    /// Whether Home's gizmo rail is showing. On the bridge rather than in a
    /// view because someone who closed it meant it, and `@State` would bring it
    /// back on the next rebuild of the tree.
    ///
    /// Closed to begin with: the chat is
    /// what Home is for, and a list of everything you own beside it on first
    /// open is a second thing competing for the same glance.
    @Published private(set) var settings: SettingsSnapshot
    @Published private(set) var bootstrap: BootstrapState
    /// True when a background check has found an update — drives the sidebar
    /// download badge. Mirrors `host.availableUpdateVersion != nil`.
    @Published private(set) var updateAvailable: Bool

    let ollamaModels: [OllamaModelOption]

    private var modelListObservers: [NSObjectProtocol] = []
    private var packageObserver: AnyCancellable?

    /// Includes unfinished legacy entries so their existing slots stay editable.
    /// Package projections replace matching legacy IDs without writing the tools store.
    var placementTools: [GizmateTool] {
        GizmoPlacementCatalog.tools(legacy: tools.tools, projected: host?.placementTools ?? [])
    }

    func placementManifest(for id: UUID) -> GizmoManifestV2? {
        host?.gizmoPlatformService?.packages.packages.first {
            GizmoPresentation.toolID($0.manifest.id) == id
        }?.manifest
    }

    init(host: any SettingsHost) {
        self.host = host
        self.usageStats = host.usageStats
        self.snippets = host.snippets
        self.notes = host.notes
        self.dock = host.dock
        self.tools = host.tools
        self.ringLayout = host.ringLayout
        self.builtInOverrides = host.builtInOverrides
        self.settings = host.makeSettingsSnapshot()
        self.bootstrap = host.bootstrapState
        self.ollamaModels = host.ollamaModels
        self.updateAvailable = host.availableUpdateVersion != nil

        // The legacy tools are observed by each section. Packages have their
        // own publisher; changes must also reach an already-open Ring or Edges.
        packageObserver = host.gizmoPlatformService?.packages.$packages
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshFromHost() }

        // Re-render the model picker when live discovery updates either catalog.
        for name in [Notification.Name.ollamaModelsUpdated, .codexModelsUpdated, .cloudModelsUpdated] {
            let token = NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                self?.objectWillChange.send()
            }
            modelListObservers.append(token)
        }

        let updateToken = NotificationCenter.default.addObserver(
            forName: .updateAvailabilityChanged, object: nil, queue: .main
        ) { [weak self] _ in
            // Posted on the main queue, so we're already on the main actor.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateAvailable = self.host?.availableUpdateVersion != nil
            }
        }
        modelListObservers.append(updateToken)
    }

    deinit {
        modelListObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Re-read from the host. Called after every `perform`, and externally by the
    /// host when settings change from elsewhere (async credential save, reset,
    /// bootstrap readiness).
    func refreshFromHost() {
        guard let host else { return }
        settings = host.makeSettingsSnapshot()
        bootstrap = host.bootstrapState
    }

    /// The one way a Ring panel goes away — every panel routes its Save, Cancel,
    /// ✕ and Esc through here.
    ///
    /// Two things have to happen in this order or the window's SwiftUI content
    /// goes deaf: every click still reaches the window, AppKit stays healthy,
    /// and nothing responds until the window is closed and reopened (the same
    /// failure `MainWindowInputControlTests` guards against for `TextEditor`).
    ///
    /// 1. Hand the first responder back to the main window, targeted by class
    ///    rather than through `NSApp.keyWindow` — a panel or an alert can be key
    ///    at teardown time, and then the handoff silently no-ops.
    /// 2. Let the click that asked for the close finish before the views it
    ///    landed on are removed. Closing straight out of a tap handler is what
    ///    double-clicking a row in the slot picker was doing.
    func closeRingSheet() {
        NSApp.windows.first { $0 is MainWindow }?.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in self?.ringSheet = nil }
    }

    /// Run a connectivity test for a cloud provider and return the result so the
    /// caller can surface it inline.
    func testCloud(_ provider: CloudProvider) async -> CloudTestResult {
        guard let host else { return .failure("Not available.") }
        return await host.runCloudTest(for: provider)
    }

    func perform(_ intent: SettingsIntent) {
        host?.performSettingsIntent(intent)
        refreshFromHost()
    }

    // Convenience bindings -----------------------------------------------------

    func binding<T: Equatable>(
        _ keyPath: KeyPath<SettingsSnapshot, T>,
        _ intent: @escaping (T) -> SettingsIntent
    ) -> Binding<T> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in
                guard newValue != self.settings[keyPath: keyPath] else { return }
                self.perform(intent(newValue))
            }
        )
    }

    func writingStyleBinding(_ category: AppCategory) -> Binding<WritingStyle> {
        Binding(
            get: { self.settings.writingStyle(for: category) },
            set: { self.perform(.setWritingStyle($0, category)) }
        )
    }

    func thinkingBinding(_ scope: ModelUseScope) -> Binding<ThinkingLevel> {
        Binding(
            get: { self.settings.thinkingLevel(for: scope) },
            set: { self.perform(.setThinkingLevel($0, scope)) }
        )
    }

    func hasCredentials(_ provider: CloudProvider) -> Bool {
        host?.cloudProviderHasCredentials(provider) ?? false
    }

    // Coding agents ------------------------------------------------------------

    var agentServer: MCPServer? { host?.agentServer }
    var mcpShimURL: URL? { host?.mcpShimURL }
    var mcpSocketOverride: URL? { host?.mcpSocketOverride }
    func agentHarnessExecutable(_ harness: AgentHarness) -> URL? { host?.agentHarnessExecutable(harness) }
    /// Async like `testCloud`: the CLI runs for a moment and the row shows
    /// its verdict inline.
    func connectAgentHarness(_ harness: AgentHarness) async -> AgentHarnessConnectResult {
        guard let host else { return .failure("Not available.") }
        return await host.connectAgentHarness(harness)
    }
    var uvReady: Bool { host?.uvIsReady ?? false }
    func testScriptTool(
        _ tool: GizmateTool,
        script: String,
        onOutput: @escaping @Sendable (String) -> Void
    ) async -> ToolTestState {
        guard let host else { return .failed("Not available.") }
        return await host.testScriptTool(tool, script: script, onOutput: onOutput)
    }
    func generateScriptTool(
        description: String,
        onPartial: @escaping @Sendable (String) -> Void,
        clarification: @escaping ToolBuildClarificationHandlerV1,
        clarificationCancellation: @escaping @Sendable () async -> Void,
        secretRequest: @escaping ToolAgentLiveBuilder.SecretRequest = { _ in false }
    ) async -> Result<GeneratedTool, Error> {
        guard let host else { return .failure(ToolGeneratorError.emptyDescription) }
        return await host.generateScriptTool(
            description: description,
            onPartial: onPartial,
            clarification: clarification,
            clarificationCancellation: clarificationCancellation,
            secretRequest: secretRequest
        )
    }
    func reviseScriptTool(
        tool: GizmateTool,
        script: String,
        instruction: String,
        onPartial: @escaping @Sendable (String) -> Void,
        clarification: @escaping ToolBuildClarificationHandlerV1,
        clarificationCancellation: @escaping @Sendable () async -> Void,
        secretRequest: @escaping ToolAgentLiveBuilder.SecretRequest = { _ in false }
    ) async -> Result<GeneratedTool, Error> {
        guard let host else { return .failure(ToolGeneratorError.emptyDescription) }
        return await host.reviseScriptTool(
            tool: tool,
            script: script,
            instruction: instruction,
            onPartial: onPartial,
            clarification: clarification,
            clarificationCancellation: clarificationCancellation,
            secretRequest: secretRequest
        )
    }
    func repairScriptTool(
        tool: GizmateTool,
        script: String,
        failure: String,
        onPartial: @escaping @Sendable (String) -> Void,
        clarification: @escaping ToolBuildClarificationHandlerV1,
        clarificationCancellation: @escaping @Sendable () async -> Void,
        secretRequest: @escaping ToolAgentLiveBuilder.SecretRequest = { _ in false }
    ) async -> Result<GeneratedTool, Error> {
        guard let host else { return .failure(ToolGeneratorError.emptyDescription) }
        return await host.repairScriptTool(
            tool: tool,
            script: script,
            failure: failure,
            onPartial: onPartial,
            clarification: clarification,
            clarificationCancellation: clarificationCancellation,
            secretRequest: secretRequest
        )
    }
    var appVersion: String { host?.appVersionString ?? "" }
    var isAppBundle: Bool { host?.isAppBundle ?? false }
    func installUpdate() { host?.installAvailableUpdate() }
}

import Combine
import Foundation
import SwiftUI

// MARK: - Bridge (ObservableObject the SwiftUI tree binds to)

@MainActor
final class GizmateSettingsBridge: ObservableObject {
    weak var host: (any SettingsHost)?
    let snippets: SnippetsStore
    let notes: NotesStore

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
    @Published private(set) var settings: SettingsSnapshot
    @Published private(set) var bootstrap: BootstrapState
    /// True when a background check has found an update — drives the sidebar
    /// download badge. Mirrors `host.availableUpdateVersion != nil`.
    @Published private(set) var updateAvailable: Bool

    let ollamaModels: [OllamaModelOption]

    private var modelListObservers: [NSObjectProtocol] = []

    init(host: any SettingsHost) {
        self.host = host
        self.snippets = host.snippets
        self.notes = host.notes
        self.settings = host.makeSettingsSnapshot()
        self.bootstrap = host.bootstrapState
        self.ollamaModels = host.ollamaModels
        self.updateAvailable = host.availableUpdateVersion != nil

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
        // Keys and engines live outside UserDefaults; this is where they change.
        SettingsFile.shared.scheduleWrite()
    }

    /// The one way a Ring panel goes away — every panel routes its Save, Cancel,
    /// ✕ and Esc through here.
    ///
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

    /// The About you page's text. It read `UserAboutContext` once into its
    /// own state and wrote around the bridge, so a `settings_apply` while the
    /// page was open left it showing the old text (tester2 round 6, step 4).
    var aboutYouBinding: Binding<String> {
        binding(\.aboutYou, SettingsIntent.setAboutYou)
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

    var appVersion: String { host?.appVersionString ?? "" }
    var isAppBundle: Bool { host?.isAppBundle ?? false }
    func installUpdate() { host?.installAvailableUpdate() }
}

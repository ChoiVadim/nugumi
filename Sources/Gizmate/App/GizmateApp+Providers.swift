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

extension GizmateApp {
    @MainActor
    func presentCredentialPrompt(for provider: CloudProvider, onSave: @escaping (Bool) -> Void) {
        switch provider {
        case .openAICodex:
            Task { @MainActor in
                self.isCloudSignInActive = true
                let outcome = await CodexLoginAlert.present()
                self.isCloudSignInActive = false
                switch outcome {
                case .success:
                    self.bootstrap.refresh()
                    self.applyEnginePreset(.cloud(.openAICodex), force: true)
                    onSave(true)
                case .cancelled:
                    onSave(false)
                case .failed(let message):
                    self.presentErrorAlert(message, title: "ChatGPT sign-in failed")
                    onSave(false)
                }
            }
        case .anthropicClaudeCode, .antigravity:
            Task { @MainActor in
                let saved = await self.connectCLI(provider)
                if saved, provider == .anthropicClaudeCode { self.applyEnginePreset(.cloud(provider), force: true) }
                onSave(saved)
            }
        default:
            presentAPIKeySheet(for: provider, onSave: onSave)
        }
    }

    /// "Sign out" / "Remove key" on a provider card. Confirms, wipes the
    /// credentials, then re-points any model slot that just went dead at a
    /// still-connected engine so the app never sits on a broken selection.
    @MainActor
    func disconnectCloudProvider(_ provider: CloudProvider) {
        NSApp.activate(ignoringOtherApps: true)
        let isOAuth = provider.usesOAuth
        Task {
            let response = await GizmateAlertController(
                title: isOAuth ? "Sign out of \(provider.displayName)?" : "Remove \(provider.displayName) API key?",
                message: provider.runsThroughCLI
                    ? "This signs out the \(provider.cliName) command on this Mac, in the terminal too. Its models stop working here until you sign in again."
                    : isOAuth
                    ? "Gizmate will forget this account. Models from \(provider.displayName) stop working until you sign in again."
                    : "The key is deleted from this Mac. Models from \(provider.displayName) stop working until you add a key again.",
                primaryButtonTitle: isOAuth ? "Sign out" : "Remove key",
                secondaryButtonTitle: "Cancel"
            ).present()
            guard response == .alertFirstButtonReturn else { return }

            switch provider {
            case .openAICodex: KeychainStore.setCodexCredentials(nil)
            case .anthropicClaudeCode: await ClaudeCLI.signOut()
            case .antigravity: await AntigravityCLI.signOut()
            default: KeychainStore.setAPIKey(nil, for: provider)
            }
            if provider.runsThroughCLI { CLIStatus.shared.set(provider, .signedOut) }
            bootstrap.refresh()
            healModelSlots()
            mainWindowController?.bridge.refreshFromHost()
        }
    }

    /// Walks the engines in rough popularity order and lets each one's preset
    /// claim any broken slot (`applyEnginePreset` never touches a working
    /// selection, so the first still-connected engine wins).
    @MainActor
    private func healModelSlots() {
        let engines: [EngineModelPreset] = [
            .cloud(.openAICodex), .cloud(.anthropicClaudeCode), .ollama,
            .cloud(.openAI), .cloud(.anthropic), .cloud(.gemini)
        ]
        for engine in engines {
            applyEnginePreset(engine)
        }
    }

    @MainActor
    func runCloudTest(for provider: CloudProvider) async -> CloudTestResult {
        let model: LLMModel
        let client: any LLMBackend
        switch provider {
        case .openAICodex:
            guard let m = LLMModel.codexModels.first else {
                return .failure("No Codex models known yet - sign in first.")
            }
            guard provider.hasCredentials else {
                return .failure("Not signed in to ChatGPT.")
            }
            model = m
            client = OpenAICodexClient(apiModelID: m.apiModelID)
        case .anthropicClaudeCode, .antigravity:
            guard let m = LLMModel.cloudModels(for: provider).first else {
                return .failure("No \(provider.displayName) models known yet.")
            }
            guard provider.hasCredentials else {
                return .failure("Not signed in to \(provider.displayName).")
            }
            model = m
            client = LLMBackendFactory.backend(for: m.id)
        case .openAI, .anthropic, .gemini, .openRouter:
            // Merged list, not the static curated one: if the provider has
            // retired the first curated model, the picker hides it — the
            // connectivity test must not keep hitting that dead id.
            let models = LLMModel.cloudModels(for: provider)
            // OpenRouter: prefer a `:free` model so the test verifies the key on
            // a credit-less account — paid models 402 ("Payment Required") with
            // no balance, which looks like a broken key but isn't.
            let chosen = provider == .openRouter
                ? (models.first(where: { $0.id.hasSuffix(":free") }) ?? models.first)
                : models.first
            guard let m = chosen else {
                return .failure("No model registered for \(provider.displayName).")
            }
            guard let apiKey = KeychainStore.apiKey(for: provider), !apiKey.isEmpty else {
                return .failure("No API key saved.")
            }
            model = m
            client = OpenAIChatClient(provider: provider, apiKey: apiKey, model: m.apiModelID)
        }
        do {
            let translated = try await client.complete(
                systemPrompt: "Reply with one short sentence.",
                userPrompt: "Say hello in \(targetLanguage.promptName).",
                images: [],
                thinkingLevel: textThinkingLevel,
                onPartial: { _ in }
            )
            let preview = String(translated.prefix(160))
            return .success(preview: "Model: \(model.shortName)\n\n\(preview)")
        } catch let error as TranslationError where error.provesCredentialsValid {
            // 402 / 429 mean the key authenticated — the provider is connected,
            // the request just can't run right now. Report "key valid", not a
            // broken-key ✕.
            let reason: String
            switch error {
            case .outOfCredits:
                reason = "you're out of credits. Add funds to run paid models (free models are rate-limited)."
            case .rateLimited:
                reason = "the model is rate-limited right now. Wait a minute, or add credits for a paid model."
            default:
                reason = "the request couldn't run, but the key authenticated."
            }
            return .info("Key is valid - \(reason)")
        } catch let error as TranslationError {
            return .failure(error.errorDescription ?? "Unknown error.")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    @MainActor
    func applyModelSelection(_ modelID: String, for scope: ModelUseScope) {
        setModelID(modelID, for: scope)
        analyticsClient.track(.modelChanged, properties: [
            "model_id": modelID,
            "model_scope": scope.rawValue,
            "source": "user"
        ])
        onModelSelectionChanged(for: scope)
        mainWindowController?.bridge.refreshFromHost()
    }

    /// An engine just connected: point each scope at the engine's preset
    /// model. A slot is only touched when its current model is broken (its
    /// provider has no credentials / the local model isn't installed) or is
    /// still the untouched factory default — a working user choice is never
    /// replaced. The preset itself must be usable right now, so a half-set-up
    /// engine never grabs a slot.
    @MainActor
    /// `force` = the user just connected this engine (entered a key / signed in),
    /// so snap every slot to its models even if the current pick still works.
    /// Healing flows (`healModelSlots`, Ollama auto-install) leave it false so a
    /// working selection is never stolen out from under the user.
    func applyEnginePreset(_ engine: EngineModelPreset, force: Bool = false) {
        var applied = false
        for scope in ModelUseScope.allCases {
            guard let presetID = engine.takes(scope, current: modelID(for: scope),
                                              untouched: UserDefaults.standard.string(forKey: scope.defaultsKey) == nil,
                                              force: force, usable: isModelUsableNow, broken: isModelKnownBroken)
            else { continue }
            setModelID(presetID, for: scope)
            analyticsClient.track(.modelChanged, properties: [
                "model_id": presetID,
                "model_scope": scope.rawValue,
                "source": "preset"
            ])
            applied = true
        }
        guard applied else { return }
        mainWindowController?.bridge.refreshFromHost()
    }

    /// Whether a healing preset may take this model's slot: only once the
    /// model is known not to work. Launch and every refresh set each model's
    /// status in turn, and each step runs `handleBootstrapStateChange`; while
    /// gpt-oss:20b had answered and gemma4 was still being checked, "not
    /// usable now" handed a person's gemma4 fast slot back to gpt-oss:20b, and
    /// an agent's settings_apply read as reverted seconds later (tester1
    /// round 3, request 11).
    private func isModelKnownBroken(_ modelID: String) -> Bool {
        let model = LLMModel.option(id: modelID)
        if let provider = model.cloudProvider { return !provider.hasCredentials }
        return bootstrap.state.isKnownBroken(modelID, requiresAccount: model.isCloud)
    }

    /// True when the model can serve a request right now: its cloud provider
    /// has credentials, or the local model is installed and the server runs.
    private func isModelUsableNow(_ modelID: String) -> Bool {
        let model = LLMModel.option(id: modelID)
        if let provider = model.cloudProvider {
            return provider.hasCredentials
        }
        return bootstrap.isReady(for: modelID)
    }

    @MainActor
    private func presentAPIKeySheet(for provider: CloudProvider, onSave: @escaping (Bool) -> Void) {
        Task { @MainActor in
            // Suppress the selection auto-readers while the panel is up and the
            // user is on the provider's site copying their key (same beep fix as
            // the sign-in flows).
            self.isCloudSignInActive = true
            let outcome = await CloudAPIKeyAlert.present(provider: provider)
            self.isCloudSignInActive = false
            switch outcome {
            case .saved:
                self.bootstrap.refresh()
                self.applyEnginePreset(.cloud(provider), force: true)
                onSave(true)
            case .savedUnverified(let detail):
                self.bootstrap.refresh()
                self.applyEnginePreset(.cloud(provider), force: true)
                self.presentErrorAlert(
                    "Couldn't reach \(provider.displayName) to verify the key (\(detail)). Saved it locally.",
                    title: "Key saved without verification"
                )
                onSave(true)
            case .cancelled:
                onSave(false)
            }
        }
    }

}

extension CloudProvider {
    /// Claude and Antigravity run through the person's own CLI, which holds the login.
    var runsThroughCLI: Bool { self == .anthropicClaudeCode || self == .antigravity }
    var cliName: String { self == .antigravity ? "agy" : "claude" }
    /// What the person should know about a CLI-run provider, under its row.
    var cliNote: String? {
        switch self {
        case .anthropicClaudeCode: "Runs through your own claude command: the same login as Home, kept by Claude Code."
        case .antigravity: "Runs through your own agy command. Text only, and slow on Google's side for now: about a minute an answer."
        default: nil
        }
    }
}

extension GizmateApp {
    /// Install the CLI if it is missing, then sign in through it. The
    /// Providers row shows `CLIStatus.working` meanwhile.
    @MainActor
    func connectCLI(_ provider: CloudProvider) async -> Bool {
        let status = CLIStatus.shared
        defer { status.working[provider] = nil }
        do {
            if status.state(provider) == .notInstalled || CLITools.path(provider.cliName) == nil {
                status.working[provider] = "Installing \(provider.displayName)…"
                let command = provider == .antigravity ? AntigravityCLI.installCommand : ClaudeCLI.installCommand
                let (code, _) = await CLIProcess.run(URL(fileURLWithPath: "/bin/sh"), ["-c", command], timeout: 600)
                guard code == 0, CLITools.path(provider.cliName) != nil else {
                    throw CLIError("Installing \(provider.displayName) failed. Run this in Terminal: \(command)")
                }
            }
            let current = provider == .antigravity ? await AntigravityCLI.status() : await ClaudeCLI.status()
            if current != .signedIn {
                status.working[provider] = "Finish signing in in your browser…"
                if provider == .antigravity { try await AntigravityCLI.signIn() } else { try await ClaudeCLI.signIn() }
            }
            status.set(provider, provider == .antigravity ? await AntigravityCLI.status() : await ClaudeCLI.status())
            await CloudModelDiscovery.refreshClaudeCode()
            bootstrap.refresh()
            mainWindowController?.bridge.refreshFromHost()
            return provider.hasCredentials
        } catch {
            presentErrorAlert(error.localizedDescription, title: "\(provider.displayName) sign-in failed")
            return false
        }
    }
}

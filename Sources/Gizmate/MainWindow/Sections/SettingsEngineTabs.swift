import SwiftUI

// MARK: - Settings: Models & Providers tabs

/// Which model does the thinking, per use scope.
struct ModelsTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        Group {
            ModelScopeCard(scope: .fast,
                           title: "Fast",
                           subtitle: "Default for quick prompt gizmos: translate, rewrite, replies.",
                           onOpenPicker: { bridge.modelPickerScope = .fast })
            ModelScopeCard(scope: .standard,
                           title: "Standard",
                           subtitle: "Default for legacy Ask and screen tools. Home chat has its own model.",
                           onOpenPicker: { bridge.modelPickerScope = .standard })
            ModelScopeCard(scope: .deep,
                           title: "Deep",
                           subtitle: "Default for building, fixing, and agent gizmos.",
                           onOpenPicker: { bridge.modelPickerScope = .deep })
        }
    }
}

/// Where those models come from. Signing in with a plan you already pay for is
/// the path almost everyone wants, so it stands alone; running Ollama locally or
/// pasting raw API keys is the escape hatch, folded behind "Advanced".
struct ProvidersTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @State private var showAdvanced = false

    var body: some View {
        Group {
            providerGroupCard(for: .subscription)

            ConnectionsCard()

            AdvancedToggle(isOn: $showAdvanced)
                .frame(maxWidth: .infinity, alignment: .trailing)

            if showAdvanced {
                ForEach(advancedGroups, id: \.self) { group in
                    providerGroupCard(for: group)
                }
            }
        }
    }

    private let advancedGroups: [ProviderGroup] = [.local, .apiKeys]

    @ViewBuilder
    private func providerGroupCard(for group: ProviderGroup) -> some View {
        switch group {
        case .local:
            VStack(alignment: .leading, spacing: 16) {
                OllamaSetupCard()
                if !selectedOllamaCloudModels.isEmpty {
                    OllamaCloudSetupCard(models: selectedOllamaCloudModels)
                }
            }
        case .subscription:
            ProviderGroupCard(
                title: "Subscriptions",
                subtitle: "Use a plan you already pay for - sign in with your account.",
                providers: CloudProvider.allCases.filter { $0.usesOAuth }
            )
        case .apiKeys:
            ProviderGroupCard(
                title: "API keys",
                subtitle: "Pay-as-you-go with your own keys. Stored locally on this Mac.",
                providers: CloudProvider.allCases.filter { !$0.usesOAuth }
            )
        }
    }

    private var selectedOllamaCloudModels: [LLMModel] {
        var seen = Set<String>()
        return ModelUseScope.allCases.compactMap { scope in
            let model = LLMModel.option(id: bridge.settings.modelID(for: scope))
            guard model.isOllama, model.isCloud else { return nil }
            return seen.insert(model.id).inserted ? model : nil
        }
    }
}

/// Quiet text link under the Subscriptions card. Deliberately not a
/// `SecondaryButton`: a filled pill reads as an equal option to signing in,
/// which is the opposite of what this is.
private struct AdvancedToggle: View {
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(isOn ? "Hide advanced" : "Advanced")
                .font(.system(size: 12.5))
                .foregroundStyle(hovering ? FlowTheme.ink : FlowTheme.inkTertiary)
                .contentShape(Rectangle())
        }
        .plainButton()
        .onHover { hovering = $0 }
    }
}

/// The services gizmos and agents call through `gizmate.mcp`, each with the
/// person's own key. Others an agent added to settings.json are listed to remove.
private struct ConnectionsCard: View {
    @State private var connections = MCPConnection.all()

    private var others: [String] {
        connections.keys.filter { name in !MCPPreset.all.contains { $0.name == name } }.sorted()
    }

    var body: some View {
        SubCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Connections")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                Text("Services your tools and agents can use, with your own key. Stored locally on this Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                ForEach(MCPPreset.all, id: \.name) { preset in
                    if preset.name != MCPPreset.all.first?.name { Divider().background(FlowTheme.hairline) }
                    row(title: preset.title, about: preset.about, connected: connections[preset.name]?.auth != nil) {
                        SecondaryButton(title: connections[preset.name]?.auth == nil ? "Add key" : "Change", minWidth: 96) { addKey(preset) }
                    } remove: { MCPConnection.set(preset.name, nil) }
                }
                ForEach(others, id: \.self) { name in
                    Divider().background(FlowTheme.hairline)
                    row(title: name, about: connections[name]?.url ?? "", connected: true) { EmptyView() } remove: { MCPConnection.set(name, nil) }
                }
            }
        }
        .onAppear { connections = MCPConnection.all() }
    }

    @ViewBuilder
    private func row<Action: View>(title: String, about: String, connected: Bool, @ViewBuilder action: () -> Action,
                                   remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Group {
                if connected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(FlowTheme.accent)
                } else {
                    Circle().strokeBorder(FlowTheme.inkTertiary, lineWidth: 1.5).frame(width: 13, height: 13)
                }
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(FlowTheme.ink)
                Text(about).font(.system(size: 11)).foregroundStyle(FlowTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            action()
            if connected {
                SecondaryButton(title: "Remove", minWidth: 76) {
                    remove()
                    connections = MCPConnection.all()
                }
            }
        }
    }

    private func addKey(_ preset: MCPPreset) {
        Task { @MainActor in
            // The selection readers stay quiet while the person copies a key from the service's site.
            WebGizmos.shared.app?.isCloudSignInActive = true
            _ = await CloudAPIKeyAlert.present(CloudAPIKeyAlert.Target(
                name: preset.title, helpURL: preset.helpURL, existing: MCPPreset.key(in: connections[preset.name]),
                note: "Paste your \(preset.title) key. It's stored locally on this Mac and only sent to \(preset.title).",
                check: { await MCPComponent.check(preset.connection($0), as: preset.name, probe: preset.probe) },
                save: { MCPConnection.set(preset.name, preset.connection($0)) }
            ))
            WebGizmos.shared.app?.isCloudSignInActive = false
            connections = MCPConnection.all()
        }
    }
}

private struct ProviderGroupCard: View {
    let title: String
    let subtitle: String
    let providers: [CloudProvider]

    var body: some View {
        SubCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                ForEach(providers, id: \.self) { provider in
                    ProviderRow(provider: provider)
                    if provider != providers.last {
                        Divider().background(FlowTheme.hairline)
                    }
                }
            }
        }
    }
}

private struct ModelScopeCard: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    let scope: ModelUseScope
    let title: String
    let subtitle: String
    let onOpenPicker: () -> Void

    private var currentID: String { bridge.settings.modelID(for: scope) }
    private var currentModel: LLMModel { LLMModel.option(id: currentID) }

    private var ollamaCloudSignInNotice: String? {
        AIEngineStatusCopy.ollamaCloudSignInNotice(
            for: currentModel,
            signInStatus: bridge.bootstrap.ollamaSignedIn
        )
    }

    var body: some View {
        SubCard {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(FlowTheme.ink)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
                }
                SettingRow("Model") {
                    Button(action: onOpenPicker) {
                        ModelTriggerLabel(text: currentModel.shortName)
                    }
                    .plainButton()
                }
                if let ollamaCloudSignInNotice {
                    InlineInfoRow(text: ollamaCloudSignInNotice)
                }
                SettingRow("Thinking") {
                    PillPicker(options: ThinkingLevel.allCases,
                               selection: bridge.thinkingBinding(scope),
                               label: { $0.menuTitle })
                }
            }
        }
    }
}

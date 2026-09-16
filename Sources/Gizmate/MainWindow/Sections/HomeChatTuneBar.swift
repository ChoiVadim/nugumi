import SwiftUI

enum HomeChatControl: Hashable {
    case permissions
    case usage
    case model
    case thinking
}

enum HomeChatCommandCompletion {
    static func matches(_ draft: String) -> [AgentCoreCommandDescriptor] {
        guard draft.hasPrefix("/"), !draft.dropFirst().contains(where: \.isWhitespace) else { return [] }
        return AgentCoreCommandRegistry.suggestions.filter {
            draft == "/" || $0.trigger.localizedCaseInsensitiveContains(draft)
        }
    }
}

enum HomeChatModelPolicy {
    static func imageProblem(hasImages: Bool, model: LLMModel) -> String? {
        hasImages && !model.supportsImages
            ? "Choose a model that can see images for this conversation."
            : nil
    }
}

struct HomeChatTuneBar: View {
    @EnvironmentObject private var bridge: GizmateSettingsBridge
    @ObservedObject var conversation: AgentCoreConversation
    @Binding var openControl: HomeChatControl?

    var body: some View {
        HStack(spacing: 7) {
            control(.permissions, title: conversation.configuration.permissionMode.title, symbol: "checkmark.shield") {
                permissions
            }
            control(.usage, title: usageTitle, symbol: "chart.pie") {
                usage
            }
            Spacer(minLength: 4)
            control(.model, title: selectedModel.shortName, symbol: nil) {
                models
            }
            control(.thinking, title: conversation.configuration.reasoningEffort.title, symbol: nil) {
                thinking
            }
        }
        .font(.system(size: 10.5, weight: .medium))
    }

    private var selectedModel: LLMModel {
        LLMModel.option(id: conversation.configuration.modelID)
    }

    private var usageTitle: String {
        guard let percent = conversation.usage?.context?.percent else { return "Usage" }
        return "\(Int(percent.rounded()))%"
    }

    private func isOpen(_ value: HomeChatControl) -> Binding<Bool> {
        Binding(
            get: { openControl == value },
            set: { openControl = $0 ? value : nil }
        )
    }

    private func control<Content: View>(
        _ value: HomeChatControl,
        title: String,
        symbol: String?,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        Button { openControl = openControl == value ? nil : value } label: {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(FlowTheme.inkSecondary)
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(FlowTheme.subtleFill, in: Capsule())
        }
        .plainButton()
        .popover(isPresented: isOpen(value), arrowEdge: .bottom, content: content)
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Permissions").font(.system(size: 12, weight: .semibold))
            ForEach(AgentPermissionMode.allCases, id: \.self) { mode in
                popoverRow(mode.title, selected: mode == conversation.configuration.permissionMode) {
                    update { $0.permissionMode = mode }
                }
            }
            Divider()
            Toggle("Confirm big actions", isOn: Binding(
                get: { conversation.configuration.confirmBigActions },
                set: { enabled in update { $0.confirmBigActions = enabled } }
            ))
            .toggleStyle(.switch).controlSize(.small)
        }
        .padding(12).frame(width: 230)
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Usage").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Refresh") { Task { await conversation.refreshUsage() } }.buttonStyle(.plain)
            }
            if let context = conversation.usage?.context,
               let percent = context.percent,
               let tokens = context.tokens {
                Text("Context \(Int(percent.rounded()))% · \(tokens) / \(context.contextWindow) tokens")
            } else {
                Text("Context unavailable").foregroundStyle(FlowTheme.inkTertiary)
            }
            if let session = conversation.usage?.session {
                Text("Input \(session.inputTokens) · Output \(session.outputTokens)")
                if let cost = session.cost { Text(String(format: "Estimated $%.4f", cost)) }
            }
            Text(conversation.usage?.providerLimits.state == "ready" ? "Provider limits available" : "Provider limits unavailable")
                .foregroundStyle(FlowTheme.inkTertiary)
        }
        .font(.system(size: 11)).padding(12).frame(width: 270)
        .task { await conversation.refreshUsage() }
    }

    /// The same catalog Settings › Models shows, grouped the same way, so the
    /// two never disagree about which models exist. Rows carry Settings'
    /// availability tag too: a subscription engine that is not signed in used
    /// to look identical to one that is, and choosing it only failed at send.
    private var models: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                Text("Model").font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(ModelGrouping.offered(for: .deep), id: \.title) { group in
                    Text(group.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .padding(.top, 6)
                    ForEach(group.models, id: \.id) { model in
                        popoverRow(
                            model.shortName + (model.supportsImages ? " · sees images" : ""),
                            selected: model.id == conversation.configuration.modelID,
                            tag: ModelAvailability.of(model, bridge: bridge).tag
                        ) {
                            update { $0.modelID = model.id }
                            openControl = nil
                        }
                    }
                }
            }.padding(12)
        }.frame(width: 280, height: 340)
    }

    private var thinking: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Thinking").font(.system(size: 12, weight: .semibold))
            ForEach(availableReasoning, id: \.self) { effort in
                popoverRow(effort.title, selected: effort == conversation.configuration.reasoningEffort) {
                    update { $0.reasoningEffort = effort }
                    openControl = nil
                }
            }
        }.padding(12).frame(width: 180)
    }

    private var availableReasoning: [AgentReasoningEffort] {
        conversation.capabilities?.reasoning.available ?? [.off, .low, .medium, .high]
    }

    private func popoverRow(_ title: String, selected: Bool, tag: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let tag {
                    Text(tag).font(.system(size: 9.5, weight: .medium)).foregroundStyle(FlowTheme.inkTertiary)
                        .padding(.horizontal, 6).padding(.vertical, 1.5).background(FlowTheme.subtleFill, in: Capsule())
                }
                if selected { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.vertical, 3)
    }

    private func update(_ change: (inout AgentCoreChatConfiguration) -> Void) {
        var next = conversation.configuration
        change(&next)
        Task { await conversation.updateConfiguration(next) }
    }
}

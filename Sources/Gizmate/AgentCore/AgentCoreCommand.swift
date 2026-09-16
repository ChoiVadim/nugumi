import Foundation

enum AgentCoreCommand: Equatable {
    case clear
    case compact
    case openModel
    case openThinking
    case openPermissions
    case openUsage
    case unknown(String)
}

struct AgentCoreCommandDescriptor: Equatable, Identifiable {
    var id: String { trigger }
    let trigger: String
    let label: String
    let hint: String
    let command: AgentCoreCommand
}

enum AgentCoreCommandRegistry {
    static let suggestions: [AgentCoreCommandDescriptor] = [
        .init(trigger: "/clear", label: "/clear", hint: "Start a new conversation", command: .clear),
        .init(trigger: "/compact", label: "/compact", hint: "Compact model context", command: .compact),
        .init(trigger: "/model", label: "/model", hint: "Choose the chat model", command: .openModel),
        .init(trigger: "/thinking", label: "/thinking", hint: "Choose thinking effort", command: .openThinking),
        .init(trigger: "/permissions", label: "/permissions", hint: "Choose what Gizmate may do", command: .openPermissions),
        .init(trigger: "/usage", label: "/usage", hint: "Show context and limits", command: .openUsage),
    ]

    static func resolve(_ text: String) -> AgentCoreCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains(where: \.isWhitespace) else { return nil }
        return suggestions.first(where: { $0.trigger == trimmed })?.command ?? .unknown(trimmed)
    }
}

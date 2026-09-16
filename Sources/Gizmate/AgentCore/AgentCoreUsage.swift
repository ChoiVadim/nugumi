import Foundation

struct AgentCoreContextUsage: Codable, Equatable {
    var tokens: Int?
    var contextWindow: Int
    var percent: Double?
}

struct AgentCoreSessionUsage: Codable, Equatable {
    var inputTokens: Int
    var outputTokens: Int
    var cacheReadTokens: Int
    var cacheWriteTokens: Int
    var cost: Double?
}

struct AgentCoreProviderUsageWindow: Codable, Equatable, Identifiable {
    var id: String { label }
    var label: String
    var usedPercent: Double
    var resetsAt: Double?
}

struct AgentCoreProviderLimits: Codable, Equatable {
    var state: String
    var provider: String?
    var windows: [AgentCoreProviderUsageWindow]?

    static let unavailable = AgentCoreProviderLimits(state: "unavailable", provider: nil, windows: nil)
}

struct AgentCoreUsage: Codable, Equatable {
    var context: AgentCoreContextUsage?
    var session: AgentCoreSessionUsage?
    var providerLimits: AgentCoreProviderLimits
}

struct AgentCoreModelCapabilities: Codable, Equatable {
    var provider: String
    var id: String
    var supportsImages: Bool
}

struct AgentCoreReasoningCapabilities: Codable, Equatable {
    var selected: AgentReasoningEffort
    var available: [AgentReasoningEffort]
}

struct AgentCoreCapabilities: Codable, Equatable {
    var model: AgentCoreModelCapabilities
    var reasoning: AgentCoreReasoningCapabilities
}

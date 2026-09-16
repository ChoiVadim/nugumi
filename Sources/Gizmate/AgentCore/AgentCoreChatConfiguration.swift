import Foundation

public enum AgentReasoningEffort: String, Codable, CaseIterable, Equatable {
    case off
    case minimal
    case low
    case medium
    case high
    case xhigh
    case max

    var title: String {
        switch self {
        case .off: return "Off"
        case .minimal: return "Minimal"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Very high"
        case .max: return "Max"
        }
    }
}

public enum AgentPermissionMode: String, Codable, CaseIterable, Equatable {
    case justRead
    case workWithCare
    case workAnywhere

    var title: String {
        switch self {
        case .justRead: return "Just read"
        case .workWithCare: return "Work with care"
        case .workAnywhere: return "Work anywhere"
        }
    }
}

public struct AgentCoreChatConfiguration: Codable, Equatable {
    public var modelID: String
    public var reasoningEffort: AgentReasoningEffort
    public var permissionMode: AgentPermissionMode
    public var confirmBigActions: Bool

    public init(modelID: String, reasoningEffort: AgentReasoningEffort, permissionMode: AgentPermissionMode, confirmBigActions: Bool) {
        self.modelID = modelID
        self.reasoningEffort = reasoningEffort
        self.permissionMode = permissionMode
        self.confirmBigActions = confirmBigActions
    }

    public static let fallback = AgentCoreChatConfiguration(
        modelID: "",
        reasoningEffort: .medium,
        permissionMode: .workWithCare,
        confirmBigActions: true
    )
}

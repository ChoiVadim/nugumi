import Foundation

enum AgentCoreOperationRisk: String, Equatable {
    case read
    case reversibleWrite
    case execute
    case external
    case destructive

    static func forHostMethod(_ method: String) -> AgentCoreOperationRisk {
        switch method {
        case "gizmos.list", "gizmos.inspect", "components.list", "capabilities.list",
             "artifacts.list", "artifacts.read", "state.read", "workspace.inspect":
            return .read
        case "gizmos.stage", "state.update", "workspace.apply":
            return .reversibleWrite
        case "gizmos.delete", "gizmos.restore", "gizmos.activate":
            return .destructive
        case "gizmos.open":
            return .external
        case "gizmos.run":
            return .execute
        default:
            return .execute
        }
    }
}

enum AgentCorePermissionDecision: Equatable {
    case allow
    case block(String)
    case confirm(String)
}

struct AgentCorePermissionPolicy {
    let configuration: AgentCoreChatConfiguration

    func decision(for risk: AgentCoreOperationRisk) -> AgentCorePermissionDecision {
        if configuration.permissionMode == .justRead, risk != .read {
            return .block("Just read allows inspection but does not allow changes.")
        }
        if configuration.confirmBigActions, risk == .external || risk == .destructive {
            return .confirm("Confirm big actions is on.")
        }
        switch configuration.permissionMode {
        case .justRead, .workAnywhere:
            return .allow
        case .workWithCare:
            switch risk {
            case .read, .reversibleWrite:
                return .allow
            case .execute:
                return .confirm("This action runs code or another gizmo.")
            case .external:
                return .confirm("This action affects something outside Gizmate.")
            case .destructive:
                return .confirm("This action deletes, disables, or replaces saved work.")
            }
        }
    }
}

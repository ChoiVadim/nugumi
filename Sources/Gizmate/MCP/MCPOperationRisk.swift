import Foundation

/// How much a host method can do, per method. Drives the MCP tool
/// annotations (`readOnlyHint`, `destructiveHint`) a harness may use to skip
/// its own prompt for reads. The table is explicit and `default` is the
/// cautious answer, so a new host method is "execute" until someone says
/// otherwise here.
enum MCPOperationRisk: String, Equatable {
    case read
    case reversibleWrite
    case execute
    case external
    case destructive

    static func forHostMethod(_ method: String) -> MCPOperationRisk {
        switch method {
        case "gizmos.list", "gizmos.inspect", "components.list", "capabilities.list",
             "artifacts.list", "artifacts.read", "state.read", "workspace.inspect", "settings.inspect",
             "runs.inspect":
            return .read
        case "gizmos.stage", "state.update", "workspace.apply", "settings.apply", "gizmos.secret":
            return .reversibleWrite
        case "gizmos.delete", "gizmos.restore", "gizmos.activate":
            return .destructive
        case "gizmos.open", "gizmos.close", "runs.cancel":
            return .external
        case "gizmos.run":
            return .execute
        default:
            return .execute
        }
    }
}

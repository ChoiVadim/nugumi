import Foundation

/// One read-only list for the Ring diagram and its picker. A migrated package
/// keeps its original UUID and replaces only that tool's presentation.
enum GizmoPlacementCatalog {
    static func tools(legacy: [GizmateTool], projected: [GizmateTool]) -> [GizmateTool] {
        var replacements: [UUID: GizmateTool] = [:]
        for tool in projected { replacements[tool.id] = tool }
        let original = legacy.sorted {
            $0.createdAt == $1.createdAt
                ? $0.id.uuidString < $1.id.uuidString
                : $0.createdAt < $1.createdAt
        }
        var seen = Set<UUID>()
        var result: [GizmateTool] = []
        for tool in original where seen.insert(tool.id).inserted {
            result.append(replacements[tool.id] ?? tool)
        }
        // Preserve registry order; transient projections receive fresh dates.
        for tool in projected where seen.insert(tool.id).inserted {
            result.append(tool)
        }
        return result
    }
}

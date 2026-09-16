import Foundation

enum GizmoCLIPaths {
    /// Where the app listens: `<data root>/mcp.sock`. The data root follows
    /// the app's own two rules — a non-empty `GIZMATE_DATA_ROOT`, else
    /// `~/Library/Application Support/Gizmate` — and nothing else, because
    /// this runs as a child of the harness, not of Gizmate.
    static func defaultSocketPath(environment: [String: String], home: String) -> String {
        let override = environment["GIZMATE_DATA_ROOT"].flatMap { $0.isEmpty ? nil : $0 }
        let root = override ?? (home as NSString).appendingPathComponent("Library/Application Support/Gizmate")
        return (root as NSString).appendingPathComponent("mcp.sock")
    }
}

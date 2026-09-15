import Combine
import Foundation
import GizmateToolAgentCore

@MainActor
final class GizmoRunStore: ObservableObject {
    @Published private(set) var runs: [GizmoRunV2] = []
    let directory: URL

    init(directory: URL) {
        self.directory = directory
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        runs = files.filter { $0.pathExtension == "json" }.compactMap { try? GizmoDisk.read(GizmoRunV2.self, from: $0) }
            .sorted { ($0.createdAt ?? "") < ($1.createdAt ?? "") }
        // A process-local task cannot survive an app termination. Preserve its
        // partial outputs, and expose an explicit interrupted state on restart.
        for index in runs.indices where [.running, .queued, .awaitingInput].contains(runs[index].status) {
            runs[index].status = .failed
            runs[index].error = "Gizmate closed before this run finished. Run it again to continue."
            try? persist(runs[index])
        }
    }

    func put(_ run: GizmoRunV2) throws {
        var next = run
        next.updatedAt = ISO8601DateFormatter().string(from: Date())
        try persist(next)
        if let index = runs.firstIndex(where: { $0.id == run.id }) { runs[index] = next }
        else { runs.append(next) }
    }

    private func persist(_ run: GizmoRunV2) throws {
        try GizmoDisk.write(run, to: directory.appendingPathComponent(GizmoDisk.key(run.id) + ".json"))
    }
}

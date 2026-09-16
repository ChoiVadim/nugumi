import Combine
import Foundation
import GizmateToolAgentCore

@MainActor
final class GizmoRunStore: ObservableObject {
    @Published private(set) var runs: [GizmoRunV2] = []
    let directory: URL
    /// How a live run's inputs are written to disk, by run id, set by the
    /// platform for the run's lifetime. The record in `runs` stays whole for
    /// the window that runs it again; the file never holds what the gizmo
    /// does not keep.
    var recordInputs: [String: ([String: GizmoInputBindingV2]) -> [String: GizmoInputBindingV2]] = [:]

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

    /// Rewrites every record whose inputs `transform` changes, in memory and
    /// on disk, and leaves the rest untouched.
    func rewriteInputs(_ transform: (GizmoRunV2) -> [String: GizmoInputBindingV2]) {
        for index in runs.indices {
            let inputs = transform(runs[index])
            guard inputs != runs[index].inputs else { continue }
            runs[index].inputs = inputs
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

    /// Drops a record, on disk and in memory. Nothing to say for an unknown id.
    func remove(_ runID: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(GizmoDisk.key(runID) + ".json"))
        runs.removeAll { $0.id == runID }
    }

    private func persist(_ run: GizmoRunV2) throws {
        var written = run
        if let record = recordInputs[run.id] { written.inputs = record(run.inputs) }
        try GizmoDisk.write(written, to: directory.appendingPathComponent(GizmoDisk.key(run.id) + ".json"))
    }
}

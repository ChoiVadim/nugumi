import Foundation
import GizmateToolAgentCore

/// Thin wiring between a dock's hover-triggered refresh and the same
/// trusted local script executor every other gizmo uses. All of the actual
/// decision-making — the approval rule, decoding stdout, the
/// unchanged-rows comparison — lives in `SurfaceRefresh`, which is what
/// makes that logic testable without `uv`, the worker XPC, or a running app.
/// This file only resolves the three things a run needs and hands
/// `SurfaceRefresh` a closure to call them with.
extension GizmateApp {
    var surfaceRows: SurfaceRowsCache { surfaceRowsCache }

    /// Runs a surface gizmo's script because the pointer crossed a screen
    /// edge, not because the user pressed anything. `runScriptTool` resolves
    /// uv, the script and the approval hash the same way this does — the
    /// difference is what happens when the hash isn't approved: that path
    /// can show a sheet, this one can't, so `SurfaceRefresh.outcome` simply
    /// declines to run and the dock is left showing whatever it cached.
    @MainActor
    func refreshSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome {
        guard uvBootstrap.executable != nil else {
            return .failed(ToolRunError.uvMissing.localizedDescription)
        }
        guard let script = toolsStore.script(for: tool.id),
              !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return .failed(ToolRunError.scriptMissing.localizedDescription)
        }

        let hash = toolsStore.approvalHash(for: tool)
        let outcome = await SurfaceRefresh.outcome(
            for: tool,
            isApproved: ToolApprovals.isApproved(tool.id, hash: hash),
            previous: surfaceRows.rows(for: tool.id)
        ) { tool in
            let run = try await self.gizmoPlatform.run(
                gizmoID: ToolRef.generated(tool.id).storageID,
                scope: .init(capabilities: ["legacy.execute"], sessionID: "legacy-surface:" + tool.id.uuidString, mayRequestPermission: false))
            guard let reference = run.outputs["result"] else { throw GizmoPlatformError.execution("The surface produced no data.") }
            return try self.gizmoPlatform.artifacts.value(reference).platformText
        }

        if case .refreshed(let rows) = outcome {
            surfaceRows.store(rows, for: tool.id)
        }
        return outcome
    }

    /// The press on the dock's approve control. Approves whatever the script
    /// hashes to *now* — the same `approvalHash` a refresh checks against, so
    /// the yes covers exactly the code the next run executes — and refreshes
    /// immediately, because a click that only cleared a caption would leave
    /// the panel stale until the next reveal.
    @MainActor
    func approveSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome {
        ToolApprovals.approve(tool.id, hash: toolsStore.approvalHash(for: tool))
        return await refreshSurface(tool)
    }
}

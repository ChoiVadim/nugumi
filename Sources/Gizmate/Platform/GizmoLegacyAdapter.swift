import Foundation
import GizmateToolAgentCore

/// Boundary-only projection: no second V2 file is written for legacy content.
/// Saved overrides retain the ToolRef IDs already used by edges and shortcuts.
@MainActor
enum GizmoLegacyAdapter {
    static func generated(_ tool: GizmateTool, store: ToolsStore) -> GizmoPackageSnapshot {
        let definition = (try? GizmoValueV2(encoding: tool)) ?? .null
        let script = store.script(for: tool.id) ?? ""
        let sourceType: GizmoDataTypeV2 = tool.input.isImage ? .image : tool.input == .files ? .file : .text
        var inputs: [GizmoPortV2] = tool.input == .none ? [] : [
            .init(name: "source", type: sourceType, multiple: tool.input == .files, acquisition: [tool.input.rawValue])
        ]
        if !tool.options.isEmpty { inputs.append(.init(name: "option", type: .text, required: false)) }
        let outputType: GizmoDataTypeV2 = tool.output == .files ? .file : tool.output == .surface ? .record : .text
        var outputs: [GizmoPortV2] = [.init(name: "result", type: outputType, required: false, multiple: tool.output == .files)]
        var views: [GizmoViewV2] = [.init(id: "result", component: tool.output == .files ? "gallery" : "text",
            bindings: [tool.output == .files ? "items" : "content": .init(source: .output, operation: "run", name: "result")])]
        if tool.output == .annotate {
            outputs += [.init(name: "image", type: .image, required: false), .init(name: "annotations", type: .annotations, required: false), .init(name: "message", type: .markdown, required: false)]
            views = [
                .init(id: "annotated-image", component: "annotations", bindings: [
                    "image": .init(source: .output, operation: "run", name: "image"),
                    "content": .init(source: .output, operation: "run", name: "annotations")]),
                .init(id: "message", component: "markdown", bindings: ["content": .init(source: .output, operation: "run", name: "message")])
            ]
        }
        let operation = GizmoOperationV2(id: "run", inputs: inputs,
            outputs: outputs,
            execution: .init(runtime: .native, capability: "legacy.execute", config: ["definition": definition, "script": .string(script), "delivery": .string(tool.output.rawValue)]),
            capabilities: ["legacy.execute"])
        let revisionData = (try? GizmoDisk.encode(tool)) ?? Data()
        let revision = GizmoDisk.key(String(decoding: revisionData, as: UTF8.self) + script)
        let manifest = GizmoManifestV2(id: ToolRef.generated(tool.id).storageID, revision: revision,
            name: tool.name, summary: tool.brief, icon: tool.symbolName, origin: .user,
            experience: tool.output == .surface ? .app : .tool, operations: [operation],
            views: views)
        return .init(manifest: manifest, directory: store.directory(for: tool.id))
    }

    static func builtIn(_ id: RingActionID, overrides: BuiltInOverridesStore, root: URL) -> GizmoPackageSnapshot {
        var config: [String: GizmoValueV2] = ["builtIn": .string(id.rawValue)]
        if let prompt = overrides.prompt(for: id) { config["prompt"] = .string(prompt) }
        var inputs: [GizmoPortV2] = [.explain, .rewrite, .genZ, .reply, .saveNote].contains(id)
            ? [.init(name: "source", type: .text, acquisition: ["selection"])] : []
        if id == .capture { inputs = [.init(name: "source", type: .image, acquisition: ["screenshot"])] }
        if id == .summarize { inputs = [.init(name: "source", type: .text, required: false), .init(name: "sourceKind", type: .text, required: false, defaultValue: .string("page"))] }
        if id == .saveNote { inputs.append(.init(name: "noteTag", type: .text, required: false)) }
        let definition = (try? GizmoValueV2(encoding: overrides.overrides[id] ?? BuiltInOverride())) ?? .null
        config["override"] = definition
        let revision = GizmoDisk.key(definition.platformText)
        let manifest = GizmoManifestV2(id: ToolRef.builtIn(id).storageID, revision: revision,
            name: overrides.displayName(for: id), summary: id.summary, origin: .bundled,
            operations: [.init(id: "run", inputs: inputs, outputs: [.init(name: "result", type: .text, required: false)],
                execution: .init(runtime: .native, capability: "legacy.execute", config: config), capabilities: ["legacy.execute"])])
        return .init(manifest: manifest, directory: root)
    }
}

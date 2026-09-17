import Foundation
import GizmateToolAgentCore

/// One MCP tool: a host method under the name the model already learned
/// (`gizmos.stage` → `gizmos_stage`), its description, and a JSON Schema for
/// its arguments. The host method is the source of truth; this is its wire face.
struct MCPToolDefinition: Equatable, Sendable {
    let method: String
    let title: String
    let description: String
    let inputSchema: GizmoValueV2

    var name: String { method.replacingOccurrences(of: ".", with: "_") }

    /// The `tools/list` entry. Annotations are hints a harness may use to skip
    /// its own prompt for reads; they never replace the runtime's consent.
    var wire: GizmoValueV2 {
        .object([
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": MCPToolCatalog.annotations(for: MCPOperationRisk.forHostMethod(method)),
        ])
    }
}

/// The sixteen host methods `GizmoHostTools.handle` dispatches, exposed to
/// external agents. Descriptions and schemas are ported from the sidecar's
/// `specs` table so a model switching harnesses sees the same tools. Left out
/// on purpose: `ask_user` (the harness asks its own way), the sidecar-private
/// `workspace_*` file tools (a harness has real file tools and `gizmos_stage`
/// takes file contents inline).
/// `MCPToolCatalogTests` keeps this list in parity with the dispatch switch.
enum MCPToolCatalog {
    static let tools: [MCPToolDefinition] = [
        .init(
            method: "gizmos.list",
            title: "List gizmos",
            description: "List every gizmo at a glance, under gizmos: id, name, summary, origin, experience, revision, each operation's runtime, capability and ports (with an output's delivery and an input's retain), and an app's lifecycle, which says when it runs by itself; replacedBundled true marks a bundled gizmo that is no longer what shipped. Deleted gizmos are left out and counted in deletedOmitted; includeDeleted true lists them too, each with deleted true, the availableRevisions gizmos_restore takes and expiresAt, when those revisions go (seven days after the delete). Full manifests, files and revisions come from gizmos_inspect.",
            inputSchema: Schema.object(["includeDeleted": Schema.boolean], required: [])
        ),
        .init(
            method: "gizmos.inspect",
            title: "Inspect a gizmo",
            description: "Get exact manifest and editable package files by id, with activeRevision, availableRevisions and the workspace. A gizmo staged and never activated answers with its newest draft (staged true, draftID, fingerprint, and drafts, every draft newest first with its last preview) and activeRevision null; a deleted one with deleted true and the revisions gizmos_restore takes.",
            inputSchema: Schema.object(["gizmoID": Schema.string], required: ["gizmoID"])
        ),
        .init(
            method: "components.list",
            title: "List view components",
            description: "The whole vocabulary of an app's views: each component with what it is for, its bindings, events and config keys, and the kit rule (there is no styling; every component draws like Gizmate's own edge residents).",
            inputSchema: Schema.object([:], required: [])
        ),
        .init(
            method: "capabilities.list",
            title: "List capabilities and the manifest schema",
            description: "Discover the native capabilities (each with available, and reason when false), the acquisitions, runtimes, permissions and the manifest schema. unavailable maps a capability or acquisition this copy of Gizmate cannot serve right now to why.",
            inputSchema: Schema.object([:], required: [])
        ),
        .init(
            method: "gizmos.stage",
            title: "Stage a draft",
            description: "Validate an immutable draft package. Does not install. Supply manifest object and files mapping relative paths to text. warnings, when present, lists what staged but will not read as written (a badge whose default is longer than the twelve characters an edge tab shows).",
            inputSchema: Schema.object([
                "manifest": Schema.any("A GizmoManifestV2 object; the schema comes from capabilities_list."),
                "files": Schema.record(Schema.string, "Package files by relative path, UTF-8 text."),
            ], required: ["manifest", "files"])
        ),
        .init(
            method: "gizmos.run",
            title: "Run a gizmo or preview a draft",
            description: "Run a saved gizmo by gizmoID or preview draftID with the draft manifest gizmoID. One run executes one operation: operationID, or the first operation (the one the Ring and a shortcut run) when omitted. Inputs map names to inline bindings (kind=inline, value=JSON) or artifact bindings (kind=artifact, artifact={id:ID}). instanceID names the app state the run reads and writes: omitted, it is \"default\", the instance the gizmo's ring slot or edge tab shows (with draftID, the draft's own preview instance), the same instanceID state_read and state_update take. An action that binds item values (a row's button) runs here with those values passed inline under inputs. Outputs with a delivery are delivered for real. Returns run and typed artifacts; logs, the last 4 KB of a python script's stdout and stderr; and deliveries, what each delivery did (delivered, noteID for notes, bytes for clipboard, path for reveal, voice, language and rate for speak, reason when skipped: a replace over MCP, an empty output, or a speak with no voice for its language). A prompt run also returns model {slot, id, thinking, contextTokens}, and warnings when its input was cut to fit that context. An app that declares no operation is rendered instead of run: the reply is rendered, what its views and badge show from its state, with state and no run, and for a draft that render is the passing preview gizmos_activate needs.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "draftID": Schema.string,
                "operationID": Schema.string,
                "inputs": Schema.record(Schema.any(nil), "Input bindings by port name."),
                "instanceID": Schema.string,
            ], required: ["gizmoID"])
        ),
        .init(
            method: "gizmos.activate",
            title: "Activate a staged draft",
            description: "Activate an exact staged draft whose latest preview succeeded. Supply its fingerprint and the active revision you inspected; omit expectedActiveRevision only for a new gizmo.",
            inputSchema: Schema.object([
                "draftID": Schema.string,
                "fingerprint": Schema.string,
                "expectedActiveRevision": Schema.string,
            ], required: ["draftID", "fingerprint"])
        ),
        .init(
            method: "gizmos.delete",
            title: "Delete a gizmo",
            description: "Delete a user gizmo or disable a bundled gizmo at exact library and workspace revisions. A deleted user gizmo keeps its revisions for seven days, for gizmos_restore; purge true removes them at once, for a gizmo nobody will restore, with its runs, artifacts, state and any draft staged for it. A gizmo already deleted, or only staged and never activated, is purged by gizmoID and purge true alone. A bundled gizmo is disabled either way.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "expectedActiveRevision": Schema.string,
                "expectedWorkspaceRevision": Schema.nonnegativeInteger,
                "purge": Schema.boolean,
            ], required: ["gizmoID"])
        ),
        .init(
            method: "gizmos.restore",
            title: "Restore a gizmo",
            description: "Re-enable a bundled gizmo, bring back a deleted user gizmo at a retained revision, or roll an active one back to a retained revision. Without revision, a bundled gizmo that was replaced (replacedBundled) gets what shipped back. Pass the inspected workspace revision, and the inspected activeRevision as expectedActiveRevision when the gizmo is still active.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "revision": Schema.string,
                "expectedWorkspaceRevision": Schema.nonnegativeInteger,
                "expectedActiveRevision": Schema.string,
            ], required: ["gizmoID", "expectedWorkspaceRevision"])
        ),
        .init(
            method: "runs.inspect",
            title: "Inspect a run",
            description: "Ask after a run that is still going, or one that has finished: its status, live (whether anything is still working on it, which a run interrupted by a restart is not), progress as the script last reported it, its error, and, once it has succeeded, its artifacts and logs. A background operation's gizmos_run returns a runID instead of waiting; this is how that run is watched. With no runID it lists the recent runs, newest first, at most limit.",
            inputSchema: Schema.object([
                "runID": Schema.string,
                "limit": Schema.nonnegativeInteger,
            ], required: [])
        ),
        .init(
            method: "runs.cancel",
            title: "Stop a run",
            description: "Stop a run that is still going. The script and everything it started are stopped, and the run ends cancelled; a run that has already finished is reported as it is, with nothing stopped.",
            inputSchema: Schema.object(["runID": Schema.string], required: ["runID"])
        ),
        .init(
            method: "gizmos.secret",
            title: "Set a gizmo's secret",
            description: "Store, or clear, the value of one secret a gizmo's manifest declares: the API token its python script reads from os.environ. Write-only. The value is kept for this gizmo alone, is never returned by any call, and is never in the manifest, the state, a run record, an artifact or a reply; gizmos_inspect's secrets says only whether each declared name is set. Pass value null to clear one. A run whose declared secret has no value fails before the script starts and names this call.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "name": Schema.string,
                "value": Schema.anyOf([Schema.string, Schema.null]),
            ], required: ["gizmoID", "name", "value"])
        ),
        .init(
            method: "gizmos.open",
            title: "Open a gizmo",
            description: "Open an enabled gizmo in its normal Gizmate surface, on the person's screen, until gizmos_close or the person closes it.",
            inputSchema: Schema.object(["gizmoID": Schema.string], required: ["gizmoID"])
        ),
        .init(
            method: "gizmos.close",
            title: "Close a gizmo",
            description: "Close what gizmos_open opened: the gizmo's own window, or the edge panel it was shown in. A resident the person keeps pinned is left alone.",
            inputSchema: Schema.object(["gizmoID": Schema.string], required: ["gizmoID"])
        ),
        .init(
            method: "workspace.inspect",
            title: "Inspect the workspace",
            description: "Inspect the versioned Ring, folders, Edges, pins, shortcuts, overrides, and disabled bundled gizmos. unrenderable, when present, names each tool left on an edge, which the edge lists and cannot draw, with the reason and the fix.",
            inputSchema: Schema.object([:], required: [])
        ),
        .init(
            method: "workspace.apply",
            title: "Apply workspace operations",
            description: "Atomically apply ordered typed placement and customization operations to the exact inspected workspace revision. The root ring holds \(RingLayout.capacity(atDepth: 0)) slots, a folder in a root slot \(RingLayout.capacity(atDepth: 1)), a folder inside that one \(RingLayout.capacity(atDepth: 2)), and folders nest no deeper. path is folder ids from the root ([] root, [folderID], [folderID, childID]), never names. setRingSlot replaces the item at index and never inserts; a full ring or folder grows by upsertFolder plus a {kind: folder, id} slot. Edges: top holds one gizmo, left and right any number; setEdge replaces the edge's whole ordered list, and a gizmo is on one edge at most. An edge takes apps only (experience app); setEdge with a tool is refused, and a tool goes on the ring. The result carries unrenderable when a tool is still left on an edge, and displaced for every gizmo the apply took off the edges (setEdge top with a new gizmo takes the old one off): the edge, the dismissal cleared with it, whether it is still reachable, and how to put it back; unplaced names every gizmo it took off the ring and left nowhere (removeFolder takes its slots with it), with the path and index it had. A wrong path's error lists every folder by its path.",
            inputSchema: Schema.object([
                "expectedRevision": Schema.nonnegativeInteger,
                "operations": Schema.array(Schema.workspaceOperation),
            ], required: ["expectedRevision", "operations"])
        ),
        .init(
            method: "artifacts.list",
            title: "List artifacts",
            description: "List the artifacts this session can use newest first, as summaries: the ones its runs made, and the ones the person's own runs made from the ring, a shortcut, an edge or a lifecycle trigger (producer.runID is that run). Each is id, revision, type, multiple, status, bytes, createdAt, producer (runID, gizmoID, gizmoRevision, outputName) and a short preview. Filter by gizmoID, runID or type; page with limit (default \(GizmoHostTools.artifactPageSize), at most \(GizmoHostTools.maximumArtifactPageSize)) and offset, and total says how many match. The value itself comes from artifacts_read.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "runID": Schema.string,
                "type": Schema.literal(GizmoDataTypeV2.allCases.map(\.rawValue)),
                "limit": Schema.integer(1...GizmoHostTools.maximumArtifactPageSize),
                "offset": Schema.nonnegativeInteger,
            ], required: [])
        ),
        .init(
            method: "artifacts.read",
            title: "Read an artifact",
            description: "Read one artifact: {artifact, value}, where artifact is its record without the value and value is sent once. Supply id, or reference {id, revision?, path?}; path selects object keys or stable item ids (or array indices), and value is then only that part, so a small piece of a big artifact reads small.",
            inputSchema: Schema.object([
                "id": Schema.string,
                "reference": Schema.object([
                    "id": Schema.string,
                    "revision": Schema.string,
                    "path": Schema.array(Schema.string),
                ], required: ["id"]),
            ], required: [])
        ),
        .init(
            method: "settings.inspect",
            title: "Inspect Settings",
            description: "Every value on the Settings pages (General, Models, Providers, Shortcuts, Style, Languages, About you, Dictionary, Snippets) with its type and allowed values, under one revision. Long option lists come once, under options: options.models (id, name, provider, ready, vision, scopes) for the model cells and options.languages for the language cells. The revision covers values only. Secrets report only set or not set.",
            inputSchema: Schema.object([:], required: [])
        ),
        .init(
            method: "settings.apply",
            title: "Apply Settings operations",
            description: "Atomically apply ordered typed operations to Settings at the exact inspected revision: set a value by page and key, set or reset a shortcut, add or remove an app in a style category, set or clear a provider credential (write-only), add, update or remove a snippet or dictionary term.",
            inputSchema: Schema.object([
                "expectedRevision": Schema.string,
                "operations": Schema.array(Schema.settingsOperation),
            ], required: ["expectedRevision", "operations"])
        ),
        .init(
            method: "state.read",
            title: "Read app state",
            description: "Read an app instance's state and revision: the instance its ring slot or edge tab shows. A resident's state holds what it collected from this person's screen and clipboard (a clipboard list keeps everything they copied, passwords included). You read it as the person, and nothing on the Mac asks them first, so read what the request needs. With draftID, it reads a staged draft's preview instance instead: the state gizmos_run with that draftID keeps, revision 0 with the default before the first preview.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "instanceID": Schema.string,
                "draftID": Schema.string,
            ], required: ["gizmoID"])
        ),
        .init(
            method: "state.update",
            title: "Update app state",
            description: "Update state at expectedRevision; stale writes are rejected. With draftID, it writes a staged draft's preview instance, the one gizmos_run with that draftID reads.",
            inputSchema: Schema.object([
                "gizmoID": Schema.string,
                "instanceID": Schema.string,
                "draftID": Schema.string,
                "expectedRevision": Schema.integer,
                "value": Schema.any(nil),
            ], required: ["gizmoID", "expectedRevision", "value"])
        ),
    ]

    static func tool(named name: String) -> MCPToolDefinition? {
        tools.first { $0.name == name }
    }

    /// MCP `ToolAnnotations`. The spec's defaults are the pessimistic ones
    /// (`destructiveHint` true, `openWorldHint` true), so every field is set.
    /// A run counts as destructive: a Python gizmo has the user's own file and
    /// network access. Everything here acts on this Mac only.
    static func annotations(for risk: MCPOperationRisk) -> GizmoValueV2 {
        let readOnly = risk == .read
        let destructive: Bool
        switch risk {
        case .read, .reversibleWrite, .external: destructive = false
        case .execute, .destructive: destructive = true
        }
        return .object([
            "readOnlyHint": .bool(readOnly),
            "destructiveHint": .bool(destructive),
            "openWorldHint": .bool(false),
        ])
    }

    /// What the sidecar does before handing a result to the model: the one
    /// place the manifest schema reaches an agent is `capabilities.list`.
    static func wrap(method: String, result: GizmoValueV2) -> GizmoValueV2 {
        guard method == "capabilities.list" else { return result }
        return .object([
            "catalog": result,
            "manifestSchema": (try? GizmoWireSchemaV2.value()) ?? .null,
        ])
    }
}

/// JSON Schema fragments, named after the TypeBox helpers in the sidecar so the
/// two catalogs read alike while both exist.
private enum Schema {
    static let string: GizmoValueV2 = .object(["type": .string("string")])
    static let boolean: GizmoValueV2 = .object(["type": .string("boolean")])
    static let integer: GizmoValueV2 = .object(["type": .string("integer")])
    static let nonnegativeInteger: GizmoValueV2 = .object(["type": .string("integer"), "minimum": .number(0)])
    static let null: GizmoValueV2 = .object(["type": .string("null")])

    /// TypeBox `Unknown`: any JSON value.
    static func any(_ description: String?) -> GizmoValueV2 {
        guard let description else { return .object([:]) }
        return .object(["description": .string(description)])
    }

    static func object(_ properties: [String: GizmoValueV2], required: [String]) -> GizmoValueV2 {
        var schema: [String: GizmoValueV2] = ["type": .string("object"), "properties": .object(properties)]
        if !required.isEmpty { schema["required"] = .array(required.map(GizmoValueV2.string)) }
        return .object(schema)
    }

    static func record(_ values: GizmoValueV2, _ description: String) -> GizmoValueV2 {
        .object(["type": .string("object"), "additionalProperties": values, "description": .string(description)])
    }

    static func array(_ items: GizmoValueV2) -> GizmoValueV2 {
        .object(["type": .string("array"), "items": items])
    }

    static func literal(_ values: String...) -> GizmoValueV2 {
        literal(values)
    }

    static func literal(_ values: [String]) -> GizmoValueV2 {
        .object(["type": .string("string"), "enum": .array(values.map(GizmoValueV2.string))])
    }

    static func integer(_ range: ClosedRange<Int>) -> GizmoValueV2 {
        .object(["type": .string("integer"), "minimum": .number(Double(range.lowerBound)), "maximum": .number(Double(range.upperBound))])
    }

    static func anyOf(_ variants: [GizmoValueV2]) -> GizmoValueV2 {
        .object(["anyOf": .array(variants)])
    }

    static let ringItem = object([
        "kind": literal("empty", "gizmo", "folder"),
        "id": string,
    ], required: ["kind"])

    static let shortcut = object([
        "kind": literal("combo", "doubleTap", "mouseButton", "trackpadTap"),
        "keyCode": nonnegativeInteger,
        "modifiers": nonnegativeInteger,
        "keyEquivalent": string,
        "keyDisplay": string,
    ], required: ["kind", "keyCode"])

    /// Mirrors `GizmateSettingsBridge.applySettings`, one variant per `op`.
    static let settingsOperation = anyOf([
        object(["op": literal("set"), "page": string, "key": string, "value": any("The cell's value: a boolean, an enum option id, or text.")], required: ["op", "page", "key", "value"]),
        object(["op": literal("setShortcut"), "action": string, "shortcut": anyOf([settingsShortcut, null])], required: ["op", "action", "shortcut"]),
        object(["op": literal("setGizmoShortcut"), "gizmoID": string, "shortcut": anyOf([settingsShortcut, null])], required: ["op", "gizmoID", "shortcut"]),
        object(["op": literal("resetShortcuts")], required: ["op"]),
        object(["op": literal("addApp"), "category": string, "bundleID": string, "name": string], required: ["op", "category", "bundleID"]),
        object(["op": literal("removeApp"), "bundleID": string], required: ["op", "bundleID"]),
        object(["op": literal("setCredential"), "provider": string, "apiKey": string], required: ["op", "provider", "apiKey"]),
        object(["op": literal("clearCredential"), "provider": string], required: ["op", "provider"]),
        object(["op": literal("addSnippet"), "trigger": string, "value": string], required: ["op", "trigger", "value"]),
        object(["op": literal("updateSnippet"), "id": string, "trigger": string, "value": string], required: ["op", "id"]),
        object(["op": literal("removeSnippet"), "id": string], required: ["op", "id"]),
        object(["op": literal("addTerm"), "term": string], required: ["op", "term"]),
        object(["op": literal("updateTerm"), "id": string, "term": string], required: ["op", "id", "term"]),
        object(["op": literal("removeTerm"), "id": string], required: ["op", "id"]),
    ])

    static let settingsShortcut = object([
        "kind": literal("combo", "doubleTap", "mouseButton", "trackpadTap"),
        "keyCode": nonnegativeInteger,
        "modifiers": nonnegativeInteger,
        "keyEquivalent": string,
        "keyDisplay": string,
        "button": nonnegativeInteger,
        "fingers": nonnegativeInteger,
    ], required: ["kind"])

    /// Mirrors `GizmoHostTools.parseWorkspaceOperation`, one variant per `op`.
    static let workspaceOperation = anyOf([
        object([
            "op": literal("setRingSlot"),
            "path": array(string),
            "index": nonnegativeInteger,
            "item": ringItem,
        ], required: ["op", "path", "index", "item"]),
        object([
            "op": literal("upsertFolder"),
            "folder": object([
                "id": string, "name": string, "icon": string, "slots": array(ringItem),
            ], required: ["id", "name", "icon", "slots"]),
        ], required: ["op", "folder"]),
        object(["op": literal("removeFolder"), "id": string], required: ["op", "id"]),
        object([
            "op": literal("setEdge"),
            "edge": literal("top", "left", "right"),
            "gizmoIDs": array(string),
        ], required: ["op", "edge", "gizmoIDs"]),
        object([
            "op": literal("setDismissal"),
            "gizmoID": string,
            "dismissal": anyOf([literal("pinned", "autoHide"), null]),
        ], required: ["op", "gizmoID", "dismissal"]),
        object([
            "op": literal("setShortcut"),
            "gizmoID": string,
            "shortcut": anyOf([shortcut, null]),
        ], required: ["op", "gizmoID", "shortcut"]),
        object([
            "op": literal("setOverride"),
            "gizmoID": string,
            "override": anyOf([
                object([
                    "name": string, "icon": string, "instruction": string,
                    "usesVoice": boolean, "usesNotes": boolean,
                ], required: []),
                null,
            ]),
        ], required: ["op", "gizmoID", "override"]),
        object([
            "op": literal("setBundledEnabled"),
            "gizmoID": string,
            "enabled": boolean,
        ], required: ["op", "gizmoID", "enabled"]),
    ])
}

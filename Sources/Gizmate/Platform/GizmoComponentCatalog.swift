import Foundation
import GizmateToolAgentCore

enum GizmoComponentCatalog {
    struct Component: Codable, Sendable {
        let id: String
        let summary: String
        let bindings: [String]
        let events: [String]
    }

    static let components: [Component] = [
        .init(id: "stack", summary: "Native vertical container with optional title and child views.", bindings: ["title"], events: []),
        .init(id: "text", summary: "Plain text; selectable and reusable.", bindings: ["content"], events: []),
        .init(id: "markdown", summary: "Formatted text using Gizmate's existing markdown presentation.", bindings: ["content"], events: []),
        .init(id: "table", summary: "Typed columns and rows with stable row IDs.", bindings: ["content"], events: ["select"]),
        .init(id: "list", summary: "Records or collection items. Config titleKey/subtitleKey selects row labels; child views bind to item.", bindings: ["items", "query"], events: ["select", "click"]),
        .init(id: "grid", summary: "Adaptive native grid of records or typed collection items, with item-bound children.", bindings: ["items", "query"], events: ["select", "click"]),
        .init(id: "gallery", summary: "Image/file collection with previews, drag and reusable item references.", bindings: ["items"], events: ["select"]),
        .init(id: "card", summary: "Titled record with child components and action buttons.", bindings: ["title", "subtitle", "content"], events: ["click"]),
        .init(id: "file", summary: "Native file preview with Open and Reveal actions.", bindings: ["content"], events: []),
        .init(id: "image", summary: "Image preview from a typed image value.", bindings: ["content"], events: []),
        .init(id: "annotations", summary: "Image with typed overlay marks; the data remains available to other tools.", bindings: ["content", "image"], events: []),
        .init(id: "form", summary: "Named controls. Bind each control to input or state. Actions pass the edited values to an operation.", bindings: ["title"], events: ["submit"]),
        .init(id: "button", summary: "Native button; label from title binding or config.label; invokes an operation.", bindings: ["title"], events: ["click"])
    ]

    static let nativeCapabilities: [String: String] = [
        "capture.extract": "Read text and bounding-box annotations from a supplied image using on-device OCR. Missing image can use screenshot acquisition.",
        "delivery.clipboard": "Copy a supplied text result.",
        "delivery.notes": "Save supplied text to the user's Notes in Gizmate.",
        "delivery.speak": "Read supplied text aloud.",
        "delivery.replace": "Replace the selection in the originating application.",
        "legacy.execute": "Compatibility executor for the shipped actions and existing saved tools. Do not generate new tools with this capability."
    ]

    static let acquisitions = ["selection", "ask", "dictation", "files", "screenshot", "screenshotText", "drawnScreen"]

    static func validate(_ manifest: GizmoManifestV2) throws {
        let known = Dictionary(uniqueKeysWithValues: components.map { ($0.id, $0) })
        func visit(_ views: [GizmoViewV2]) throws {
            for view in views {
                guard let component = known[view.component] else { throw GizmoPlatformError.unsupportedCapability("component " + view.component) }
                for action in view.actions where !component.events.contains(action.event) {
                    throw GizmoPlatformError.unsupportedCapability("event " + action.event + " on " + view.component)
                }
                for control in view.controls {
                    guard let binding = control.binding, binding.source == .input || binding.source == .state else {
                        throw GizmoPlatformError.unsupportedCapability("editable control binding on " + control.id)
                    }
                    if (control.kind == .file || control.kind == .drop), binding.source != .input {
                        throw GizmoPlatformError.unsupportedCapability("File controls must bind to a named file/image input; an operation can then update app state.")
                    }
                }
                try visit(view.children)
            }
        }
        try visit(manifest.views)
        for operation in manifest.operations {
            for input in operation.inputs {
                for acquisition in input.acquisition where !acquisitions.contains(acquisition) {
                    throw GizmoPlatformError.unsupportedCapability("input " + acquisition)
                }
            }
            if operation.execution.runtime == .native, let capability = operation.execution.capability,
               nativeCapabilities[capability] == nil { throw GizmoPlatformError.unsupportedCapability(capability) }
        }
    }

    static let authoringGuide = """
    A Gizmo V2 package consists of manifest.json and optional relative code/assets. Operations have named typed inputs and outputs; views are independent.
    Runtime prompt: instruction plus inputs -> output. One text/markdown output may be plain text; other output shapes must be a JSON object keyed by output name.
    Runtime python: entry is a PEP 723 Python script; uv runs it in a fresh workspace. Read JSON from os.environ['GIZMO_INPUT_FILE']: {protocolVersion,runID,operationID,inputs,state}. Write JSON to os.environ['GIZMO_RESULT_FILE']: {outputs:{name:value},state?:newState}. stdout/stderr are logs, never results. Create output files under GIZMO_WORKSPACE; return absolute paths. Declared network use is informational for trusted local scripts; execution.trusted-local requires user approval.
    Runtime agent: instruction configures an independent persisted instance of the same Gizmate AgentCore. Use gizmos_run and artifact tools; finish with typed outputs using agent_finish.
    experience app: declare state.defaultValue, state.version and persistent/session; use native view controls/actions and operation results. Python receives the current state and can return a replacement state. Edits use revision/request checks. No arbitrary webview JavaScript or generated SwiftUI is needed.
    Files/images/audio/video values: {path,mediaType?,name?,byteCount?}. Multiple ports take arrays. Collections: [{id,type,value,label?}]. Tables: {columns:[{name,type,label?}],rows:[{id,values:{column:value}}]}. IDs must be stable; values retain their types.
    Bindings use source input/output/state/item/constant/run. Output bindings include operation and name; input bindings name the operation's port. path selects object keys or stable item IDs. Never assume the latest unrelated run. Constants use value.
    Controls: {id,kind:text|textarea|number|toggle|select|file|drop,label?,binding,options?,config?}. Views: {id,component,bindings,actions,controls,children,config}. Actions: {id,event,operation,inputs:{port:binding},stateTarget?}. Use config.label for visible button labels. Use only the events listed by components_list. Forms submit explicitly; file/drop controls bind to named input ports and select or accept dropped files; they cannot bind directly to state. List/grid/table/gallery selection supplies the selected item. Unsupported automatic change/drop view actions are rejected. For item actions bind the item ID into a named operation input.
    Draft validation does not install or approve a tool. Stage, preview via gizmos_run with draftID and explicit sample inputs, inspect errors/results, repair with a new draft, then present the ready card so the user can save the exact revision.
    """
}

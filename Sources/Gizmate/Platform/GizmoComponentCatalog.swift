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

    /// One port of a native capability: its name and the data types it takes.
    struct NativePort: Codable, Sendable {
        let name: String
        let types: [GizmoDataTypeV2]
    }

    /// What a `.native` operation may declare. Every input is required and
    /// single-valued; outputs are optional and any subset may be declared.
    /// This is the contract `capabilities.list` hands an agent and the one
    /// `validate` holds a draft to, so the two cannot disagree (tester1 F2).
    struct NativeCapability: Codable, Sendable {
        let summary: String
        let inputs: [NativePort]
        let outputs: [NativePort]
        /// `execution.config` keys by name, with what each one means.
        let config: [String: String]
    }

    private static let deliveryText = NativePort(name: "text", types: [.text, .markdown])

    static let nativeCapabilities: [String: NativeCapability] = [
        "capture.extract": .init(
            summary: "Read text and bounding-box annotations from the image input with on-device OCR. Give the image input acquisition [\"screenshot\"] so a run from the Ring captures the screen when no image is supplied.",
            inputs: [.init(name: "image", types: [.image])],
            outputs: [.init(name: "image", types: [.image]), .init(name: "text", types: [.text]), .init(name: "annotations", types: [.annotations])],
            config: [:]),
        "delivery.clipboard": .init(
            summary: "Copy the text input to the clipboard.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
        "delivery.notes": .init(
            summary: "Save the text input to the user's Notes in Gizmate, titled with the gizmo's name.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
        "delivery.speak": .init(
            summary: "Read the text input aloud.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
        "delivery.replace": .init(
            summary: "Replace the selection in the application the run started from with the text input. Only a run from the Ring or a shortcut has one.",
            inputs: [deliveryText], outputs: [deliveryText], config: [:]),
    ]

    /// The compatibility executor behind the shipped ring actions and tools
    /// saved before V2. Not in the catalog an agent sees: nothing new is
    /// built on it, and its ports are whatever the old definition had.
    static let legacyCapability = "legacy.execute"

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
               capability != legacyCapability {
                guard let contract = nativeCapabilities[capability] else { throw GizmoPlatformError.unsupportedCapability(capability) }
                try validate(operation, against: contract, capability: capability)
            }
        }
    }

    /// The static half of a native run, checked when a draft is staged so a
    /// port mistake is a named diagnostic here and never a run-time failure.
    /// Every problem at once, so one round trip fixes the operation (tester1 F11).
    static func validate(_ operation: GizmoOperationV2, against contract: NativeCapability, capability: String) throws {
        func list(_ ports: [NativePort]) -> String { ports.map(\.name).joined(separator: ", ") }
        func types(_ port: NativePort) -> String { port.types.map(\.rawValue).joined(separator: " or ") }
        let inputs = Dictionary(uniqueKeysWithValues: contract.inputs.map { ($0.name, $0) })
        let outputs = Dictionary(uniqueKeysWithValues: contract.outputs.map { ($0.name, $0) })
        var problems: [String] = []
        for port in operation.inputs {
            guard let expected = inputs[port.name] else {
                problems.append("\(capability) reads inputs \(list(contract.inputs)); \"\(port.name)\" is not one of them"); continue
            }
            if !expected.types.contains(port.type) { problems.append("input \"\(port.name)\" of \(capability) is \(types(expected)), not \(port.type.rawValue)") }
            if port.multiple { problems.append("input \"\(port.name)\" of \(capability) takes one value, not multiple") }
        }
        let declared = Set(operation.inputs.map(\.name))
        for port in contract.inputs where !declared.contains(port.name) {
            problems.append("\(capability) needs input \"\(port.name)\" (\(types(port)))")
        }
        for port in operation.outputs {
            guard let expected = outputs[port.name] else {
                let allowed = contract.outputs.isEmpty ? "no outputs" : "outputs \(list(contract.outputs))"
                problems.append("\(capability) writes \(allowed); \"\(port.name)\" is not one of them"); continue
            }
            if !expected.types.contains(port.type) { problems.append("output \"\(port.name)\" of \(capability) is \(types(expected)), not \(port.type.rawValue)") }
            if port.multiple { problems.append("output \"\(port.name)\" of \(capability) is one value, not multiple") }
        }
        for key in operation.execution.config.keys.sorted() where contract.config[key] == nil {
            let allowed = contract.config.isEmpty ? "takes no config keys" : "takes config keys " + contract.config.keys.sorted().joined(separator: ", ")
            problems.append("\(capability) \(allowed); \"\(key)\" is not one")
        }
        guard problems.isEmpty else { throw GizmoPlatformError.execution("operation \"\(operation.id)\": " + problems.joined(separator: "; ")) }
    }

    static let authoringGuide = """
    A Gizmo V2 package consists of manifest.json and optional relative code/assets. Operations have named typed inputs and outputs; views are independent.
    Runtime prompt: instruction plus inputs -> output. One text/markdown output may be plain text; other output shapes must be a JSON object keyed by output name.
    Runtime native: execution.capability names one entry of capabilities_list's native catalog and the operation's capabilities array repeats it; there is no entry or instruction. Declare each input the capability lists, by that name and one of its types, never multiple; declare any subset of its outputs, none is fine. config keys are listed per capability. The delivery capabilities read one text input named text and write the same text to a text output if one is declared. Staging rejects any other port by name.
    Runtime python: entry is a PEP 723 Python script; uv runs it in a fresh workspace. Read JSON from os.environ['GIZMO_INPUT_FILE']: {protocolVersion,runID,operationID,inputs,state}. Write JSON to os.environ['GIZMO_RESULT_FILE']: {outputs:{name:value},state?:newState}. stdout/stderr are logs, never results. Create output files under GIZMO_WORKSPACE; return absolute paths. Declared network use is informational for trusted local scripts; execution.trusted-local requires user approval.
    experience app: declare state.defaultValue, state.version and persistent/session; use native view controls/actions and operation results. Python receives the current state and can return a replacement state. Edits use revision/request checks. No arbitrary webview JavaScript or generated SwiftUI is needed.
    Files/images/audio/video values: {path,mediaType?,name?,byteCount?}. Multiple ports take arrays. Collections: [{id,type,value,label?}]. Tables: {columns:[{name,type,label?}],rows:[{id,values:{column:value}}]}. IDs must be stable; values retain their types.
    Bindings use source input/output/state/item/constant/run. Output bindings include operation and name; input bindings name the operation's port. path selects object keys or stable item IDs. Never assume the latest unrelated run. Constants use value.
    Controls: {id,kind:text|textarea|number|toggle|select|file|drop,label?,binding,options?,config?}. Views: {id,component,bindings,actions,controls,children,config}. Actions: {id,event,operation,inputs:{port:binding},stateTarget?}. Use config.label for visible button labels. Use only the events listed by components_list. Forms submit explicitly; file/drop controls bind to named input ports and select or accept dropped files; they cannot bind directly to state. List/grid/table/gallery selection supplies the selected item. Unsupported automatic change/drop view actions are rejected. For item actions bind the item ID into a named operation input.
    Draft validation does not install or approve a tool. Stage, preview via gizmos_run with draftID and explicit sample inputs, inspect errors/results, repair with a new draft, then present the ready card so the user can save the exact revision.
    """
}

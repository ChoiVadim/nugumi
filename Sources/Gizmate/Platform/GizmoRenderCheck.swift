import Foundation
import GizmateToolAgentCore

/// The preview of an app that declares no operation (tester1 round 21 N1).
/// Such an app is state alone: its views show its state and its form writes
/// it, so gizmos_run had nothing to run and refused, while gizmos_activate
/// asked for a passing preview first, and each error pointed at the other.
/// Its preview is a render: every binding it draws, on a view or a
/// control, names a key the state's default shape declares (one that names
/// an operation names one the app does not have), and the reply is what the
/// views show from the draft's state, with no run. That render is the
/// preview activation accepts. Staging runs the same check, so the refusal
/// comes with the manifest and the render at preview cannot fail.
enum GizmoRenderCheck {
    /// What a draft records as the preview that passed: there is no run to name.
    static let previewID = "render"

    static func applies(_ manifest: GizmoManifestV2) -> Bool { manifest.operations.isEmpty }

    private struct Site {
        let subject: String
        let binding: GizmoViewBindingV2
    }

    private static func sites(_ manifest: GizmoManifestV2) -> [Site] {
        var found: [Site] = []
        func visit(_ views: [GizmoViewV2]) {
            for view in views {
                for (name, binding) in view.bindings.sorted(by: { $0.key < $1.key }) {
                    found.append(.init(subject: "view \"\(view.id)\" (\(view.component)) binds \(name)", binding: binding))
                }
                for (key, binding) in [("when", view.when), ("unless", view.unless)] {
                    if let binding { found.append(.init(subject: "view \"\(view.id)\" (\(view.component)) is drawn \(key)", binding: binding)) }
                }
                for control in view.controls {
                    if let binding = control.binding {
                        found.append(.init(subject: "control \"\(control.id)\" of view \"\(view.id)\" writes", binding: binding))
                    }
                }
                visit(view.children)
            }
        }
        visit(manifest.views)
        return found
    }

    /// Refuses a state-only app whose views could not draw: a state key the
    /// default shape does not hold, or a binding to an operation it has not.
    static func validate(_ manifest: GizmoManifestV2) throws {
        guard applies(manifest) else { return }
        for site in sites(manifest) {
            let binding = site.binding
            switch binding.source {
            case .constant, .item:
                continue
            case .state:
                let key = binding.path.joined(separator: ".")
                guard let state = manifest.state else {
                    throw GizmoPlatformError.execution("\(site.subject) state key \(key), and the app declares no state: an app with no operation is state alone, so declare state with a defaultValue object holding \(key), then call gizmos_stage again.")
                }
                guard state.schema != nil || GizmoValuePath.read(state.defaultValue, path: binding.path) != nil else {
                    let keys = (state.defaultValue.objectValue ?? [:]).keys.sorted()
                    let held = keys.isEmpty ? "holds no key" : "holds " + keys.joined(separator: ", ")
                    throw GizmoPlatformError.execution("\(site.subject) state key \(key), which state.defaultValue does not declare (it \(held)): an app with no operation shows and writes its state alone, so nothing else could put that key there. Add \(key) to defaultValue, or bind a key it holds, then call gizmos_stage again.")
                }
            case .input, .output, .run:
                let operation = binding.operation.map { " of operation \"\($0)\"" } ?? ""
                throw GizmoPlatformError.execution("\(site.subject) \(binding.source.rawValue)\(operation), and the app declares no operation, so no run could ever fill it. Bind it to a state key ({\"source\": \"state\", \"path\": [\"word\"]}) that defaultValue holds, or declare the operation, then call gizmos_stage again.")
            }
        }
    }

    /// What the views show from `state`: each view in order
    /// with its bindings and controls resolved, the reply of a preview.
    static func render(_ manifest: GizmoManifestV2, state: GizmoStateSnapshot?) -> GizmoValueV2 {
        func resolve(_ binding: GizmoViewBindingV2) -> GizmoValueV2 {
            switch binding.source {
            case .constant: return binding.value.flatMap { GizmoValuePath.read($0, path: binding.path) } ?? .null
            case .state: return state.flatMap { GizmoValuePath.read($0.value, path: binding.path) } ?? .null
            default: return .null
            }
        }
        func rendered(_ view: GizmoViewV2) -> GizmoValueV2 {
            var entry: [String: GizmoValueV2] = ["id": .string(view.id), "component": .string(view.component)]
            if !view.isShown(resolving: resolve) { entry["hidden"] = .bool(true) }
            if !view.bindings.isEmpty { entry["shows"] = .object(view.bindings.mapValues(resolve)) }
            if !view.controls.isEmpty {
                entry["controls"] = .object(Dictionary(uniqueKeysWithValues: view.controls.map { ($0.id, $0.binding.map(resolve) ?? .null) }))
            }
            if !view.children.isEmpty { entry["children"] = .array(view.children.map(rendered)) }
            return .object(entry)
        }
        let result: [String: GizmoValueV2] = ["views": .array(manifest.views.map(rendered))]
        return .object(result)
    }

    static let stagedNext = "Preview with gizmos_run (gizmoID and draftID): this app declares no operation, so the preview renders its views from the draft's state, returns what they show and no run, and passes. Then gizmos_activate with this fingerprint, plus expectedActiveRevision from gizmos_inspect if the gizmo already exists; then workspace_apply to place it."

    static func previewNote(draft: Bool) -> String {
        draft ? "This app declares no operation, so its preview is this render, and it passed: gizmos_activate with the draft's fingerprint installs it. Change what it shows with state_update on the draft, or with the person's Save once placed."
              : "This app declares no operation: this is what its views show from its state. Read the state with state_read and change it with state_update."
    }
}

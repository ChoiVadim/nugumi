import Foundation

extension GizmoLifecycleV2 {
    /// Every trigger and the operation it names, by key, so a check that
    /// walks the triggers walks all of them; the schema's keys are the
    /// list, and a parity test holds this to it.
    public var triggers: [(name: String, operationID: String?)] {
        [("onMount", onMount), ("onUnmount", onUnmount), ("onRefresh", onRefresh),
         ("onClipboardChange", onClipboardChange), ("onInterval", onInterval), ("onSchedule", onSchedule),
         ("onPathChange", onPathChange), ("onTimerEnd", onTimerEnd)]
    }

    /// The triggers that run again and again with nobody there. A run they
    /// start leaves nothing behind: a countdown's ticks left 11 artifacts in
    /// five minutes, and a tick a second would leave 86,400 a day (tester1
    /// round 18 D3). retain on an output keeps every such run instead.
    /// onMount and onUnmount run once per showing and keep their outputs.
    public static let repeatingNames = ["onRefresh", "onClipboardChange", "onInterval", "onSchedule", "onPathChange", "onTimerEnd"]
    public var repeating: [(name: String, operationID: String?)] { triggers.filter { Self.repeatingNames.contains($0.name) } }
}

extension GizmoScheduleV2 {
    /// `HH:MM` on a 24 hour clock and nothing else, so "9am", "09.00" and
    /// "24:00" are refused at staging rather than read as something near
    /// enough. One parser, shared by that refusal and by the clock, because a
    /// time the check accepts and the clock cannot read would be the worst of
    /// both.
    public var timeOfDay: (hour: Int, minute: Int)? {
        let parts = at.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }
}

extension GizmoManifestV2 {
    public func operation(id: String) -> GizmoOperationV2? { operations.first { $0.id == id } }

    /// Whether a view, a control or an action reads this output: what a
    /// lifecycle run keeps an artifact for, and only the latest run's.
    public func binds(output name: String, of operationID: String) -> Bool {
        func reads(_ binding: GizmoViewBindingV2?) -> Bool {
            binding?.source == .output && binding?.operation == operationID && binding?.name == name
        }
        func walk(_ views: [GizmoViewV2]) -> Bool {
            views.contains { view in
                view.bindings.values.contains(where: reads) || view.controls.contains { reads($0.binding) }
                    || view.actions.contains { $0.inputs.values.contains(where: reads) } || walk(view.children)
            }
        }
        return walk(views)
    }

    public func validate() throws {
        try GizmoValueV2(encoding: self).validate()
        guard schemaVersion == 2 else { throw GizmoProtocolErrorV2("$.schemaVersion", "Unsupported protocol version \(schemaVersion)") }
        try gizmoIdentifierV2(id, path: "$.id")
        try gizmoIdentifierV2(revision, path: "$.revision")
        try gizmoNonemptyV2(name, path: "$.name")
        guard operations.count <= GizmoProtocolLimitsV2.maxOperations else { throw GizmoProtocolErrorV2("$.operations", "Expected at most \(GizmoProtocolLimitsV2.maxOperations) operations") }
        // A tool is what its first operation does. An app may be its state
        // alone: views that show it, a form that writes it, nothing to run
        // (tester1 round 18 D4: a word of the day was refused for that).
        if operations.isEmpty, experience != .app {
            throw GizmoProtocolErrorV2("$.operations", "A tool needs at least one operation, the one the Ring and a shortcut run; only an app (experience app) may declare none, its views bound to state and its form writing it")
        }
        try gizmoUniqueV2(operations.map(\.id), path: "$.operations")
        try gizmoUniqueV2(capabilities, path: "$.capabilities")
        for operation in operations {
            try operation.validate(path: "$.operations.\(operation.id)")
            if let capability = operation.execution.capability,
               !Set(capabilities + operation.capabilities).contains(capability) {
                throw GizmoProtocolErrorV2("$.operations.\(operation.id)", "Native executor capability must be declared")
            }
            // retain on an output means something only where a run keeps
            // nothing by itself; anywhere else it would be a flag that does
            // nothing, and the agent could not tell.
            for port in operation.outputs where port.retain && lifecycle?.repeating.contains(where: { $0.operationID == operation.id }) != true {
                throw GizmoProtocolErrorV2("$.operations.\(operation.id).outputs.\(port.name).retain", "retain on an output keeps the artifact of a lifecycle run (\(GizmoLifecycleV2.repeatingNames.joined(separator: ", "))), and none runs operation \"\(operation.id)\": every other run keeps every output as an artifact already, and an input's retain keeps the value it received")
            }
        }
        if let state {
            guard state.version > 0, state.defaultValue.objectValue != nil else { throw GizmoProtocolErrorV2("$.state", "State requires a positive version and an object default") }
            if let schema = state.schema {
                try GizmoDataSchemaV2.validateSchema(schema, path: "$.state.schema")
                try GizmoDataSchemaV2.validateValue(state.defaultValue, schema: schema, path: "$.state.defaultValue")
            }
        }
        if let lifecycle {
            for operationID in lifecycle.triggers.compactMap(\.operationID) {
                guard operation(id: operationID) != nil else { throw GizmoProtocolErrorV2("$.lifecycle", "Unknown lifecycle operation \(operationID)") }
            }
            if let interval = lifecycle.refreshIntervalSeconds {
                guard interval.isFinite, interval >= 1, interval <= 86_400, lifecycle.onRefresh != nil else { throw GizmoProtocolErrorV2("$.lifecycle", "Refresh intervals require onRefresh and must be 1...86400 seconds") }
            }
            if lifecycle.onInterval != nil || lifecycle.intervalSeconds != nil {
                guard let interval = lifecycle.intervalSeconds, interval.isFinite, interval >= 1, interval <= 86_400, lifecycle.onInterval != nil else {
                    throw GizmoProtocolErrorV2("$.lifecycle", "onInterval and intervalSeconds go together, and intervalSeconds must be 1...86400 seconds")
                }
            }
            if lifecycle.onSchedule != nil || lifecycle.schedule != nil {
                guard let schedule = lifecycle.schedule, lifecycle.onSchedule != nil, schedule.timeOfDay != nil else {
                    throw GizmoProtocolErrorV2("$.lifecycle", "onSchedule and schedule go together, and schedule.at is HH:MM on a 24 hour clock (09:00, 17:30)")
                }
                guard Set(schedule.days).count == schedule.days.count else {
                    throw GizmoProtocolErrorV2("$.lifecycle", "schedule.days names the same day twice; list each day once, or none at all for every day")
                }
            }
            if lifecycle.onPathChange != nil || lifecycle.watch != nil {
                guard let path = lifecycle.watch?.path, lifecycle.onPathChange != nil,
                      path.hasPrefix("/") || path.hasPrefix("~/") else {
                    throw GizmoProtocolErrorV2("$.lifecycle", "onPathChange and watch go together, and watch.path is one folder, absolute or starting with ~/ (~/Downloads)")
                }
            }
        }
        var ids = Set<String>()
        var count = 0
        for view in views { try validateView(view, ids: &ids, count: &count) }
        if experience == .app, views.isEmpty { throw GizmoProtocolErrorV2("$.views", "An app requires at least one view") }
        if let badge {
            // The one value an edge tab shows; a tab is an app's, and the
            // value is state's, kept current as the app writes it.
            guard experience == .app else { throw GizmoProtocolErrorV2("$.badge", "A badge is shown on an edge tab, and only an app has one: a tool goes on the ring and shows a result when run") }
            guard badge.source == .state, !badge.path.isEmpty else { throw GizmoProtocolErrorV2("$.badge", "A badge is bound to state: {source: state, path: [key]}, the key whose value the tab shows") }
            try validateBinding(badge, path: "$.badge")
            // A tab draws a string or a number, and the default is known here:
            // a badge bound to a key holding an object or a list staged and
            // showed nothing (tester1 round 16 N10), and a boolean staged too
            // (round 17 N10).
            if let state, let value = gizmoValueAtPathV2(state.defaultValue, path: badge.path),
               value.objectValue != nil || value.arrayValue != nil || value.boolValue != nil {
                throw GizmoProtocolErrorV2("$.badge", "A badge shows a short string or a number, and state key \(badge.path.joined(separator: ".")) defaults to \(value.kindName); bind badge to a key whose value is text or a number (null while there is none)")
            }
        }
    }

    private func validateView(_ view: GizmoViewV2, ids: inout Set<String>, count: inout Int) throws {
        count += 1
        guard count <= GizmoProtocolLimitsV2.maxViews else { throw GizmoProtocolErrorV2("$.views", "Too many views") }
        try gizmoIdentifierV2(view.id, path: "$.views.id")
        guard ids.insert(view.id).inserted else { throw GizmoProtocolErrorV2("$.views", "Duplicate view ID \(view.id)") }
        try gizmoNonemptyV2(view.component, path: "$.views.\(view.id).component")
        for (name, binding) in view.bindings {
            try gizmoNonemptyV2(name, path: "$.views.\(view.id).bindings")
            try validateBinding(binding, path: "$.views.\(view.id).bindings.\(name)")
        }
        try gizmoUniqueV2(view.controls.map(\.id), path: "$.views.\(view.id).controls")
        for control in view.controls {
            if let binding = control.binding { try validateBinding(binding, path: "$.views.\(view.id).controls.\(control.id).binding") }
            if control.kind == .select, control.options.isEmpty { throw GizmoProtocolErrorV2("$.views.\(view.id).controls", "Select controls require options") }
        }
        try gizmoUniqueV2(view.actions.map(\.id), path: "$.views.\(view.id).actions")
        for action in view.actions {
            try gizmoNonemptyV2(action.event, path: "$.views.\(view.id).actions")
            let actionPath = "$.views.\(view.id).actions.\(action.id)"
            guard let target = operation(id: action.operation) else { throw GizmoProtocolErrorV2("\(actionPath).operation", unknownOperation(action.operation)) }
            for (name, binding) in action.inputs {
                guard target.input(named: name) != nil else { throw GizmoProtocolErrorV2("\(actionPath).inputs.\(name)", "Operation \"\(action.operation)\" has no input \"\(name)\"; inputs: \(target.inputs.map(\.name).joined(separator: ", "))") }
                try validateBinding(binding, path: "\(actionPath).inputs.\(name)")
                if binding.source == .constant, let value = binding.value, let port = target.input(named: name) { try value.validate(for: port) }
            }
            if let target = action.stateTarget { try validateStatePath(target, at: "\(actionPath).stateTarget") }
        }
        for child in view.children { try validateView(child, ids: &ids, count: &count) }
    }

    /// An action or a binding naming an operation this manifest lacks. An
    /// app with none has no list to show (tester1 round 21: "operations: "
    /// ended in nothing), so it says what writes such an app's state instead.
    private func unknownOperation(_ id: String) -> String {
        guard !operations.isEmpty else {
            return "Unknown operation \"\(id)\": this app declares no operations, so no action or binding can name one. Its state is written by a control bound to it (in a form, when the form's button is pressed; in a stack or card, as the person edits) and by state_update, and its views show that state; drop the action, or declare the operation it runs"
        }
        return "Unknown operation \"\(id)\"; operations: \(operations.map(\.id).joined(separator: ", "))"
    }

    /// `path` is the binding's own location, so the error names the view,
    /// the binding and the thing it could not find (tester1 F26).
    private func validateBinding(_ binding: GizmoViewBindingV2, path: String) throws {
        try gizmoBindingPathV2(binding.path)
        switch binding.source {
        case .constant:
            guard binding.value != nil, binding.operation == nil, binding.name == nil, binding.path.isEmpty else { throw GizmoProtocolErrorV2(path, "Constant binding requires only a value") }
        case .input, .output:
            guard binding.value == nil, let operationID = binding.operation, let name = binding.name else {
                throw GizmoProtocolErrorV2(path, "An \(binding.source.rawValue) binding requires operation and name and no value")
            }
            guard let target = operation(id: operationID) else { throw GizmoProtocolErrorV2(path, unknownOperation(operationID)) }
            let port = binding.source == .input ? target.input(named: name) : target.output(named: name)
            guard let port else {
                let ports = (binding.source == .input ? target.inputs : target.outputs).map(\.name).joined(separator: ", ")
                throw GizmoProtocolErrorV2(path, "Operation \"\(operationID)\" has no \(binding.source.rawValue) \"\(name)\"; \(binding.source.rawValue)s: \(ports)")
            }
            if port.sensitive {
                throw GizmoProtocolErrorV2(path, "Output \"\(name)\" of operation \"\(operationID)\" is sensitive, so no view shows it: it goes where its delivery says and nowhere else")
            }
            if !binding.path.isEmpty {
                if port.multiple, gizmoArrayIndexV2(binding.path[0]) == nil { throw GizmoProtocolErrorV2(path, "Multiple-value bindings require an array index") }
                let valuePath = port.multiple ? Array(binding.path.dropFirst()) : binding.path
                if [.text, .markdown, .number, .boolean].contains(port.type), !valuePath.isEmpty { throw GizmoProtocolErrorV2(path, "Primitive values have no child fields") }
            }
            if let schema = port.schema, !binding.path.isEmpty, !gizmoSchemaHasPathV2(schema, path: binding.path, multiple: port.multiple) {
                throw GizmoProtocolErrorV2(path, "Binding path is not declared by the port schema")
            }
        case .state:
            guard binding.value == nil, binding.operation == nil, binding.name == nil else { throw GizmoProtocolErrorV2(path, "State bindings use only a path") }
            try validateStatePath(binding.path, at: path)
        case .item:
            guard binding.value == nil, binding.operation == nil, binding.name == nil else { throw GizmoProtocolErrorV2(path, "Item bindings use only a path") }
        case .run:
            guard binding.value == nil, binding.path.isEmpty, let name = binding.name,
                  ["id", "status", "error", "operationID", "requestID"].contains(name),
                  binding.operation == nil || operation(id: binding.operation!) != nil else { throw GizmoProtocolErrorV2(path, "Invalid run binding") }
        }
    }

    private func validateStatePath(_ path: [String], at location: String) throws {
        try gizmoBindingPathV2(path)
        guard let state else { throw GizmoProtocolErrorV2(location, "State binding requires a state definition") }
        guard path.isEmpty || gizmoValueHasPathV2(state.defaultValue, path: path) || (state.schema.map { gizmoSchemaHasPathV2($0, path: path) } ?? false) else {
            throw GizmoProtocolErrorV2(location, "State path [\(path.joined(separator: ", "))] is not declared in the schema or default")
        }
    }
}

extension GizmoOperationV2 {
    public func input(named name: String) -> GizmoPortV2? { inputs.first { $0.name == name } }
    public func output(named name: String) -> GizmoPortV2? { outputs.first { $0.name == name } }

    /// `path` locates this operation in its manifest (`$.operations.run`).
    public func validate(path: String = "$.operation") throws {
        try gizmoIdentifierV2(id, path: "\(path).id")
        guard inputs.count <= GizmoProtocolLimitsV2.maxPorts, outputs.count <= GizmoProtocolLimitsV2.maxPorts else { throw GizmoProtocolErrorV2(path, "Too many ports") }
        try gizmoUniqueV2(inputs.map(\.name), path: "\(path).inputs")
        try gizmoUniqueV2(outputs.map(\.name), path: "\(path).outputs")
        try gizmoUniqueV2(capabilities, path: "\(path).capabilities")
        for port in inputs {
            try port.validate(path: "\(path).inputs.\(port.name)")
            if let delivery = port.delivery {
                throw GizmoProtocolErrorV2("\(path).inputs.\(port.name).delivery", "delivery \(delivery.rawValue) belongs on an output port: it says where a result goes, and an input's source is its acquisition")
            }
            if port.sensitive {
                throw GizmoProtocolErrorV2("\(path).inputs.\(port.name).sensitive", "sensitive belongs on an output port: an input is not kept unless retain says so")
            }
        }
        for port in outputs {
            try port.validate(path: "\(path).outputs.\(port.name)")
            if port.sensitive, port.delivery == nil {
                throw GizmoProtocolErrorV2("\(path).outputs.\(port.name).sensitive", "output \"\(port.name)\" is sensitive and has no delivery, so its value would reach nobody: it is kept nowhere, so give it delivery clipboard, notes, speak or replace")
            }
            if let delivery = port.delivery {
                // calendar adds the event a record describes, reveal shows a
                // file or a path in Finder, clipboard takes a picture too;
                // every other delivery carries text.
                let accepted: [GizmoDataTypeV2]
                let takes: String
                switch delivery {
                case .calendar:
                    accepted = [.record]
                    takes = "one record {title, start, end or durationMinutes, notes, location, calendar}"
                case .reveal:
                    accepted = [.file, .image, .audio, .video, .text]
                    takes = "one file, image, audio or video value, or one text holding the path of a file or folder"
                case .clipboard, .replace:
                    accepted = [.text, .markdown, .image]
                    takes = "one text, markdown or image value"
                default:
                    accepted = [.text, .markdown]
                    takes = "one text or markdown value"
                }
                if port.multiple || !accepted.contains(port.type) {
                    throw GizmoProtocolErrorV2("\(path).outputs.\(port.name).delivery", "delivery \(delivery.rawValue) takes \(takes); output \"\(port.name)\" is \(port.multiple ? "multiple " : "")\(port.type.rawValue)")
                }
            }
        }
        try execution.validate(path: "\(path).execution")
    }
}

extension GizmoPortV2 {
    public func validate(path: String = "$.port") throws {
        try gizmoIdentifierV2(name, path: "\(path).name")
        if let schema { try schema.validate(); try GizmoDataSchemaV2.validateSchema(schema, path: "\(path).schema") }
        if let defaultValue { try defaultValue.validate(for: self) }
        try gizmoUniqueV2(acquisition, path: "\(path).acquisition")
    }
}

extension GizmoExecutionV2 {
    public func validate(path: String = "$.execution") throws {
        if let entry { try Self.validateEntryPath(entry, path: "\(path).entry") }
        if let instruction { try gizmoNonemptyV2(instruction, path: "\(path).instruction") }
        if let capability { try gizmoNonemptyV2(capability, path: "\(path).capability") }
        switch runtime {
        case .python:
            guard entry != nil, instruction == nil, capability == nil else { throw GizmoProtocolErrorV2(path, "Python requires only an entry path") }
        case .prompt:
            guard (entry != nil) != (instruction != nil), capability == nil else { throw GizmoProtocolErrorV2(path, "Prompt requires instruction (the system prompt) or entry (a package file holding it), not both") }
        case .native:
            guard capability != nil, entry == nil, instruction == nil else { throw GizmoProtocolErrorV2(path, "Native execution requires only a capability") }
        }
        try GizmoValueV2.object(config).validate()
    }

    /// Package paths are literal relative POSIX paths, never URL-decoded or normalized before checking.
    public static func validateEntryPath(_ path: String, path location: String = "$.execution.entry") throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, path.utf8.count <= 1024, !path.contains("\\"), !path.contains("%"), !path.contains(":"),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0 != "~" }) else {
            throw GizmoProtocolErrorV2(location, "Expected a safe relative package path")
        }
    }
}

extension GizmoInputBindingV2 {
    public static func inline(_ value: GizmoValueV2) -> Self { .init(kind: .inline, value: value) }
    public static func artifact(_ reference: GizmoArtifactReferenceV2) -> Self { .init(kind: .artifact, artifact: reference) }
    /// Artifact payload types are checked by the host after resolving the immutable reference.
    public func validate(for port: GizmoPortV2) throws {
        try validate()
        try port.validate()
        if let value { try value.validate(for: port) }
    }
    public func validate() throws {
        switch kind {
        case .inline:
            guard let value, artifact == nil else { throw GizmoProtocolErrorV2("$.binding", "Inline binding requires exactly a value") }
            try value.validate()
        case .artifact:
            guard let artifact, value == nil else { throw GizmoProtocolErrorV2("$.binding", "Artifact binding requires exactly a reference") }
            try artifact.validate()
        }
    }
}

extension GizmoArtifactReferenceV2 {
    public func validate() throws {
        try gizmoIdentifierV2(id, path: "$.artifact.id")
        try gizmoIdentifierV2(revision, path: "$.artifact.revision")
        try gizmoBindingPathV2(path)
    }
}

extension GizmoArtifactV2 {
    public func validate() throws {
        try GizmoValueV2(encoding: self).validate()
        try GizmoArtifactReferenceV2(id: id, revision: revision).validate()
        try value.validate(as: type, multiple: multiple, schema: schema)
        for reference in derivedFrom { try reference.validate() }
        for id in [producer.runID, producer.gizmoID, producer.gizmoRevision, producer.outputName] { try gizmoIdentifierV2(id, path: "$.artifact.producer") }
    }
}

extension GizmoRunV2 {
    public func validate() throws {
        try GizmoValueV2(encoding: self).validate()
        for id in [id, gizmoID, gizmoRevision, operationID] + [parentRunID, sessionID, requestID].compactMap({ $0 }) { try gizmoIdentifierV2(id, path: "$.run") }
        for (name, binding) in inputs { try gizmoIdentifierV2(name, path: "$.run.inputs"); try binding.validate() }
        for (name, reference) in outputs { try gizmoIdentifierV2(name, path: "$.run.outputs"); try reference.validate() }
    }
}

func gizmoIdentifierV2(_ value: String, path: String) throws {
    guard value.range(of: "^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$", options: .regularExpression) != nil else { throw GizmoProtocolErrorV2(path, "Expected an identifier of 1...128 ASCII letters, digits, dot, underscore, colon, or hyphen") }
}

func gizmoBindingPathV2(_ path: [String]) throws {
    guard path.count <= GizmoProtocolLimitsV2.maxDepth else { throw GizmoProtocolErrorV2("$.binding.path", "Binding path is too deep") }
    for part in path {
        try gizmoNonemptyV2(part, path: "$.binding.path")
        guard part != ".", part != ".." else { throw GizmoProtocolErrorV2("$.binding.path", "Binding path must use explicit field names or array indices") }
    }
}

private func gizmoValueHasPathV2(_ value: GizmoValueV2, path: [String]) -> Bool {
    gizmoValueAtPathV2(value, path: path) != nil
}

/// The value at a binding path, nil where the path leaves the value.
private func gizmoValueAtPathV2(_ value: GizmoValueV2, path: [String]) -> GizmoValueV2? {
    guard let first = path.first else { return value }
    if let next = value.objectValue?[first] { return gizmoValueAtPathV2(next, path: Array(path.dropFirst())) }
    if let array = value.arrayValue, let index = gizmoArrayIndexV2(first), array.indices.contains(index) { return gizmoValueAtPathV2(array[index], path: Array(path.dropFirst())) }
    return nil
}

private func gizmoSchemaHasPathV2(_ schema: GizmoValueV2, path: [String], multiple: Bool = false) -> Bool {
    guard let first = path.first else { return true }
    if multiple { return gizmoArrayIndexV2(first).map { _ in gizmoSchemaHasPathV2(schema, path: Array(path.dropFirst())) } ?? false }
    if let child = schema["properties"]?.objectValue?[first] { return gizmoSchemaHasPathV2(child, path: Array(path.dropFirst())) }
    if let items = schema["items"], gizmoArrayIndexV2(first) != nil { return gizmoSchemaHasPathV2(items, path: Array(path.dropFirst())) }
    return false
}

private func gizmoArrayIndexV2(_ value: String) -> Int? {
    guard value.range(of: "^[0-9]+$", options: .regularExpression) != nil,
          let index = Int(value), index <= 9_007_199_254_740_991 else { return nil }
    return index
}

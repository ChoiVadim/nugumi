import AppKit
import Combine
import CryptoKit
import Foundation
import UniformTypeIdentifiers
import GizmateToolAgentCore

/// Actor-isolated window access is safe to carry through a task-local context;
/// the weak reference never keeps a dismissed surface alive.
@MainActor
final class GizmoOwningWindow: ObservableObject {
    weak var window: NSWindow?
}

enum GizmoPermissionPresentation {
    @TaskLocal static var owner: GizmoOwningWindow?

    @MainActor static func presentingWindow(fallback: () -> NSWindow?) -> NSWindow? {
        // A surface whose window disappeared must not restore another surface.
        if let owner { return owner.window }
        return fallback()
    }
}

/// A projection for the existing Ring/shortcut controls, never another saved
/// tool format. Its stable UUID lets existing placement stores remain intact.
@MainActor
enum GizmoPresentation {
    /// Shipped identities are owned by their existing placement controls.
    /// Installing a replacement must not create another generated tool entry.
    static func legacyPlacementRef(_ manifestID: String) -> ToolRef? {
        switch ToolRef(storageID: manifestID) {
        case .builtIn(let id)?: return .builtIn(id)
        case .folderHub?: return .folderHub
        default: return nil
        }
    }

    // Pure: a default ring, built before any actor, names shipped gizmos through these.
    nonisolated static func placementRef(_ manifestID: String) -> ToolRef {
        ToolRef(storageID: manifestID) ?? .generated(toolID(manifestID))
    }

    nonisolated static func toolID(_ manifestID: String) -> UUID {
        if case .generated(let id) = ToolRef(storageID: manifestID) { return id }
        let bytes = Array(SHA256.hash(data: Data(manifestID.utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The ring's and the shortcuts' view of an unavailable gizmo: the same
    /// placement identity as the package it was, a slashed glyph, and the
    /// reason for the press to present.
    static func unavailableTool(id: String, name: String, reason: String) -> GizmateTool {
        GizmateTool(id: toolID(id), name: name, symbolName: "nosign", kind: .native, input: .none, output: .panel,
            nativeAction: .openApp, target: "gizmo:" + id, brief: reason, unavailableReason: reason)
    }

    static func tool(_ manifest: GizmoManifestV2) -> GizmateTool {
        GizmateTool(id: toolID(manifest.id), name: manifest.name, symbolName: manifest.icon ?? "sparkles",
            kind: .native, input: .none, output: manifest.experience == .app ? .surface : .panel,
            nativeAction: .openApp, target: "gizmo:" + manifest.id, brief: manifest.summary)
    }

    static func fileValue(_ url: URL) -> (GizmoDataTypeV2, GizmoValueV2) {
        if GizmoDisk.isFolder(url) {
            return (.file, .object(["path": .string(url.path), "name": .string(url.lastPathComponent), "isDirectory": .bool(true)]))
        }
        let type = UTType(filenameExtension: url.pathExtension)
        let kind: GizmoDataTypeV2 = type?.conforms(to: .image) == true ? .image :
            type?.conforms(to: .audio) == true ? .audio : type?.conforms(to: .movie) == true ? .video : .file
        return (kind, .object(["path": .string(url.path), "name": .string(url.lastPathComponent),
                              "mediaType": .string(type?.preferredMIMEType ?? "application/octet-stream")]))
    }
}

@MainActor
final class GizmoUIContext: ObservableObject {
    var open: (String, [String: GizmoInputBindingV2]) -> Void = { _, _ in }
    var preview: (String) -> Void = { _ in }
}

enum GizmoValuePath {
    static func read(_ value: GizmoValueV2, path: [String]) -> GizmoValueV2? {
        guard let first = path.first else { return value }
        if let object = value.objectValue, let child = object[first] { return read(child, path: Array(path.dropFirst())) }
        if let array = value.arrayValue {
            let index = array.firstIndex { $0["id"]?.stringValue == first } ?? Int(first)
            if let index, array.indices.contains(index) { return read(array[index], path: Array(path.dropFirst())) }
        }
        return nil
    }

    static func setting(_ value: GizmoValueV2, path: [String], to newValue: GizmoValueV2) throws -> GizmoValueV2 {
        guard let first = path.first else { return newValue }
        if var object = value.objectValue {
            object[first] = try setting(object[first] ?? .object([:]), path: Array(path.dropFirst()), to: newValue)
            return .object(object)
        }
        if var array = value.arrayValue {
            let index = array.firstIndex { $0["id"]?.stringValue == first } ?? Int(first)
            guard let index, array.indices.contains(index) else { throw GizmoPlatformError.staleState }
            array[index] = try setting(array[index], path: Array(path.dropFirst()), to: newValue)
            return .array(array)
        }
        throw GizmoPlatformError.incompatibleInput(path.joined(separator: "."))
    }
}

struct GizmoSurfaceItem: Identifiable {
    let id: String
    let value: GizmoValueV2

    static func identify(_ values: [GizmoValueV2]) -> [Self] {
        var occurrences: [String: Int] = [:]
        return values.map { value in
            let identity = value["id"]?.stringValue.map { "id:" + $0 } ?? "value:" + GizmoDisk.key((try? String(decoding: GizmoDisk.encode(value), as: UTF8.self)) ?? "")
            let ordinal = occurrences[identity, default: 0]
            occurrences[identity] = ordinal + 1
            return Self(id: identity + ":" + String(ordinal), value: value)
        }
    }
}

enum GizmoSurfaceActions {
    /// An item's buttons: its `select` actions. On a list or a grid the one
    /// `click` action is the card itself (2026-09-17: a clipboard history's
    /// card pasting on a press), so it draws no button.
    static func perItem(_ view: GizmoViewV2) -> [GizmoActionV2] {
        switch view.component {
        case "list", "grid", "table", "gallery": return view.actions.filter { $0.event == "select" }
        default: return []
        }
    }

    /// What a press on the card itself runs, on a list or a grid.
    static func onItemTap(_ view: GizmoViewV2) -> GizmoActionV2? {
        guard ["list", "grid"].contains(view.component) else { return nil }
        return view.actions.first { $0.event == "click" }
    }
    static func global(_ view: GizmoViewV2) -> [GizmoActionV2] {
        switch view.component {
        case "card", "button": return view.actions.filter { $0.event == "click" }
        case "form": return view.actions.filter { $0.event == "submit" }
        default: return []
        }
    }

    /// What an action's button reads: its id as words, save_city as "Save
    /// City", and Save for the button a form with no action gets. A form's
    /// one button reads config.label when the form sets it; the guide said
    /// so while staging refused the key on a form (tester1 round 15 N1).
    static func title(of action: GizmoActionV2?, in view: GizmoViewV2) -> String {
        if view.component == "form", global(view).count <= 1, let label = view.config["label"]?.stringValue { return label }
        return action.map { $0.id.replacingOccurrences(of: "_", with: " ").capitalized } ?? "Save"
    }
}

@MainActor
final class GizmoSurfaceModel: ObservableObject {
    let platform: GizmoPlatform
    let manifest: GizmoManifestV2
    let permissionOwner = GizmoOwningWindow()
    let instanceID: String
    let draftID: String?
    @Published private(set) var state: GizmoStateSnapshot?
    @Published private(set) var operationRuns: [String: GizmoRunV2] = [:]
    @Published private(set) var isRunning = false
    @Published var error: String?
    @Published var inputBindings: [String: GizmoInputBindingV2] = [:]
    private var allowedFiles: [URL] = []
    private var runningTasks: [UUID: Task<Void, Never>] = [:]
    private var approvedCapabilities: Set<String> = []
    private var latestRequests: [String: String] = [:]
    private var stateObservation: AnyCancellable?
    private struct Editor {
        var text: String
        var error: String?
        var acceptedValue: GizmoValueV2?
        let binding: GizmoViewBindingV2
    }
    @Published private var editors: [String: Editor] = [:]
    private struct RunIndex: Codable {
        let revision: String
        let operations: [String: String]
    }
    private var runIndexFile: URL { platform.root.appendingPathComponent("ViewRuns/" + GizmoDisk.key(instanceID) + ".json") }

    init(platform: GizmoPlatform, manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2] = [:], draftID: String? = nil, instanceID: String = "default", initialRun: GizmoRunV2? = nil) {
        self.platform = platform
        self.manifest = manifest
        self.draftID = draftID
        self.instanceID = GizmoPlatform.appInstanceID(sessionID: GizmoPlatform.surfaceSession, gizmoID: manifest.id, instanceID: instanceID, draftID: draftID)
        let snapshot: GizmoPackageSnapshot?
        if let draftID {
            if let draft = platform.packages.drafts.first(where: { $0.id == draftID && $0.manifest == manifest }),
               (try? GizmoPackageStore.fingerprint(draft.directory)) == draft.fingerprint {
                snapshot = GizmoPackageSnapshot(manifest: draft.manifest, directory: draft.directory)
            } else { snapshot = nil }
        } else {
            snapshot = try? platform.package(manifest.id, revision: manifest.revision)
        }
        if let snapshot, snapshot.manifest == manifest { approvedCapabilities = platform.approvedPackageCapabilities(snapshot) }
        let first = manifest.operation(id: "run") ?? manifest.operations.first
        for (name, binding) in inputs { inputBindings[(first?.id ?? "run") + ":" + name] = binding }
        if let definition = manifest.state {
            state = try? platform.states.state(instanceID: self.instanceID, definition: definition)
            // Another writer moves this instance too — a harness's state_update,
            // a clipboard-triggered run in the background (`GizmoClipboardTrigger`)
            // — and the panel follows rather than showing the value it opened with.
            stateObservation = platform.states.$states.receive(on: RunLoop.main).sink { [weak self] states in
                guard let self, let latest = states[self.instanceID], latest != self.state else { return }
                self.state = latest
            }
        }
        if let index = try? GizmoDisk.read(RunIndex.self, from: runIndexFile), index.revision == manifest.revision {
            for operation in manifest.operations {
                operationRuns[operation.id] = platform.runs.runs.first {
                    $0.id == index.operations[operation.id] && $0.status == .succeeded && $0.gizmoID == manifest.id &&
                    $0.gizmoRevision == manifest.revision && $0.operationID == operation.id && $0.sessionID == "home"
                }
            }
        }
        if let initialRun, initialRun.gizmoID == manifest.id, initialRun.gizmoRevision == manifest.revision,
           manifest.operation(id: initialRun.operationID) != nil {
            operationRuns[initialRun.operationID] = initialRun
        }
    }

    var primaryOperation: GizmoOperationV2? {
        manifest.operation(id: manifest.lifecycle?.onMount ?? "run") ?? manifest.operations.first
    }

    /// The operation's inputs nothing in the manifest supplies, which the
    /// surface draws a field for. A control bound to the port supplies it;
    /// so does an action that runs the operation with the port in its
    /// inputs, and so does the clipboard trigger for the `text` and
    /// `changeCount` it fills. A resident drew an empty "Scratchpad" field
    /// over its own form, and a clipboard resident an empty "Copied text"
    /// field with no Run button to go with it (tester1 round 8, N3).
    ///
    /// A resident's acquired input is the Mac's to supply when the operation
    /// runs, as it is from every other surface. The guide said so and the
    /// kit rule said a field is drawn, and a stranger could not tell which
    /// the person would meet (tester1 round 12, N6). A tool's run card still
    /// offers the field beside the acquisition, since it has a Run button.
    func uncoveredInputs(_ operation: GizmoOperationV2) -> [GizmoPortV2] {
        var covered: Set<String> = []
        func visit(_ views: [GizmoViewV2]) {
            for view in views {
                if ["stack", "card", "form"].contains(view.component) {
                    for control in view.controls {
                        if let binding = control.binding, binding.source == .input,
                           binding.operation == operation.id, let name = binding.name { covered.insert(name) }
                    }
                }
                for action in view.actions where action.operation == operation.id {
                    covered.formUnion(action.inputs.keys)
                }
                visit(view.children)
            }
        }
        visit(manifest.views)
        if manifest.lifecycle?.onClipboardChange == operation.id {
            covered.formUnion(GizmoClipboardTrigger.filledInputs)
        }
        if manifest.experience == .app {
            covered.formUnion(operation.inputs.filter { !$0.acquisition.isEmpty }.map(\.name))
        }
        return operation.inputs.filter { !covered.contains($0.name) }
    }

    func value(_ binding: GizmoViewBindingV2, item: GizmoValueV2? = nil) -> GizmoValueV2? {
        var result: GizmoValueV2?
        switch binding.source {
        case .constant: result = binding.value
        case .item: result = item
        case .state: result = state?.value
        case .input:
            if let operation = binding.operation, let name = binding.name {
                result = inputValue(operation: operation, name: name)
            }
        case .output:
            if let operation = binding.operation, let name = binding.name,
               let reference = operationRuns[operation]?.outputs[name] { result = try? platform.artifacts.value(reference) }
        case .run:
            let run = binding.operation.flatMap { operationRuns[$0] } ?? operationRuns.values.max { ($0.createdAt ?? "") < ($1.createdAt ?? "") }
            result = run.flatMap { try? GizmoValueV2(encoding: $0) }
            if manifest.experience == .app, case .object(var fields)? = result {
                fields["inputs"] = nil
                result = .object(fields)
            }
            if let name = binding.name { result = result?[name] }
        }
        return result.flatMap { GizmoValuePath.read($0, path: binding.path) }
    }

    private func effectiveInputBinding(operation: String, name: String) -> GizmoInputBindingV2? {
        if let explicit = inputBindings[operation + ":" + name] { return explicit }
        // A resident shows its state and outputs, never what a run was given:
        // a clipboard watcher showed the last copy above its list (tester1
        // round 8 N1). A tool's window runs again with what it was given,
        // unless the record came from disk, which keeps only size and hash.
        if manifest.experience != .app, let restored = operationRuns[operation]?.inputs[name],
           !GizmoPlatform.isNotKept(restored.value) { return restored }
        return manifest.operation(id: operation)?.input(named: name)?.defaultValue.map { .inline($0) }
    }

    func inputValue(operation: String, name: String) -> GizmoValueV2? {
        guard let binding = effectiveInputBinding(operation: operation, name: name) else { return nil }
        if let reference = binding.artifact { return try? platform.artifacts.value(reference) }
        return binding.value
    }

    private func editorKey(_ control: GizmoControlV2, item: GizmoValueV2?) -> String {
        guard let binding = control.binding else { return control.id + ":" + (item?["id"]?.stringValue ?? "") }
        return editorKey(binding: binding, item: item)
    }

    private func editorKey(binding: GizmoViewBindingV2, item: GizmoValueV2?) -> String {
        let encoded = (try? GizmoDisk.encode(binding).base64EncodedString()) ?? ""
        return encoded + ":" + (item?["id"]?.stringValue ?? "")
    }

    /// A state edit a form holds until its button: what the person typed
    /// or switched, and the binding it goes to.
    struct HeldEdit: Equatable {
        var binding: GizmoViewBindingV2
        var value: GizmoValueV2
    }

    /// Forms submit explicitly: a control in a form writes nothing while the
    /// person edits it; the form's button writes what it held, then runs
    /// its action. A state-bound control used to write on every keystroke
    /// while the guide promised the opposite (tester1 round 8, N4). Keyed
    /// like `editors`, so the two agree on which control an edit is.
    @Published private(set) var heldStateEdits: [String: HeldEdit] = [:]

    /// What a control shows: the edit its form holds, else the bound value.
    func displayValue(_ binding: GizmoViewBindingV2, item: GizmoValueV2? = nil) -> GizmoValueV2? {
        heldStateEdits[editorKey(binding: binding, item: item)]?.value ?? value(binding, item: item)
    }

    func holdsStateEdits(in view: GizmoViewV2, item: GizmoValueV2? = nil, rowPath: [String]? = nil) -> Bool {
        view.controls.contains { heldStateEdits[editorKey(Self.control($0, inRow: rowPath), item: item)] != nil }
    }

    /// A form of state-bound controls with no action still has something to
    /// write, so it gets a Save button.
    static func formNeedsSaveButton(_ view: GizmoViewV2) -> Bool {
        GizmoSurfaceActions.global(view).isEmpty && view.controls.contains { $0.binding?.source == .state }
    }

    /// The form's button: writes what its controls held, in the order the
    /// form lists them, then runs its action's operation if it has one.
    /// A control bound to a row, as the row's own place in state: every
    /// edit, hold and autosave then runs as for any state-bound control.
    static func control(_ control: GizmoControlV2, inRow rowPath: [String]?) -> GizmoControlV2 {
        guard let rowPath, let binding = control.binding, binding.source == .item else { return control }
        var rowControl = control
        rowControl.binding = .init(source: .state, path: rowPath + binding.path)
        return rowControl
    }

    func submit(_ view: GizmoViewV2, action: GizmoActionV2?, item: GizmoValueV2? = nil, rowPath: [String]? = nil) {
        let controls = view.controls.map { Self.control($0, inRow: rowPath) }
        do {
            for control in controls {
                let key = editorKey(control, item: item)
                guard let held = heldStateEdits[key] else { continue }
                try apply(held.binding, to: held.value)
                heldStateEdits[key] = nil
                editors[key] = nil
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        // The row as it now is, so the action reads what was just written.
        let row = rowPath.flatMap { value(.init(source: .state, path: $0)) } ?? item
        if let action { run(action: action, item: row) }
    }

    /// A form with `config.autosave` has no button: what it holds is
    /// submitted a moment after the person stops typing, and at once when
    /// the form goes away (Back, or the panel closing), the way a note saves
    /// (2026-09-23, a Notion page edited in place). Keyed per form and row.
    nonisolated static let autosaveDelay: TimeInterval = 1
    private var autosaveTasks: [String: Task<Void, Never>] = [:]
    /// What each waiting autosave would submit, so another action can save
    /// first: Back pressed within the second after typing cleared the page
    /// the edit was going to, and the save failed (2026-09-23).
    private var pendingAutosaves: [String: () -> Void] = [:]

    /// Submits every autosave still waiting, now. Runs before any action.
    func flushAutosaves() {
        let pending = pendingAutosaves
        pendingAutosaves = [:]
        pending.values.forEach { $0() }
    }

    static func autosaves(_ view: GizmoViewV2) -> Bool {
        KitComponent(rawValue: view.component) == .form && view.config["autosave"]?.boolValue == true
    }

    func scheduleAutosave(_ view: GizmoViewV2, item: GizmoValueV2? = nil, rowPath: [String]? = nil, after delay: TimeInterval = autosaveDelay) {
        guard holdsStateEdits(in: view, item: item, rowPath: rowPath) else { return }
        let key = view.id + "\u{1F}" + (rowPath?.joined(separator: "/") ?? item?.platformText ?? "")
        autosaveTasks[key]?.cancel()
        pendingAutosaves[key] = { [weak self] in self?.saveNow(view, item: item, rowPath: rowPath) }
        autosaveTasks[key] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.autosaveTasks[key] = nil
            self.saveNow(view, item: item, rowPath: rowPath)
        }
    }

    /// Submits what an autosaving form holds, now, if it holds anything.
    func saveNow(_ view: GizmoViewV2, item: GizmoValueV2? = nil, rowPath: [String]? = nil) {
        let key = view.id + "\u{1F}" + (rowPath?.joined(separator: "/") ?? item?.platformText ?? "")
        autosaveTasks[key]?.cancel()
        autosaveTasks[key] = nil
        pendingAutosaves[key] = nil
        guard holdsStateEdits(in: view, item: item, rowPath: rowPath) else { return }
        submit(view, action: GizmoSurfaceActions.global(view).first, item: item, rowPath: rowPath)
    }

    func editorText(_ control: GizmoControlV2, item: GizmoValueV2? = nil) -> String {
        if let editor = editors[editorKey(control, item: item)],
           editor.error != nil || value(editor.binding, item: item) == editor.acceptedValue { return editor.text }
        guard let binding = control.binding, let value = value(binding, item: item) else { return "" }
        if control.config["typedJSON"]?.boolValue == true { return (try? String(decoding: GizmoDisk.encode(value), as: UTF8.self)) ?? "" }
        return value.platformText
    }

    func editorError(_ control: GizmoControlV2, item: GizmoValueV2? = nil) -> String? {
        editors[editorKey(control, item: item)]?.error
    }

    /// `holdsUntilSubmit` is a form's control: a state edit is held for the
    /// form's button instead of written now. Input edits are always held
    /// until a run, form or not.
    func edit(_ control: GizmoControlV2, text: String, item: GizmoValueV2? = nil, holdsUntilSubmit: Bool = false) {
        guard let binding = control.binding else { return }
        let key = editorKey(control, item: item)
        var editor = Editor(text: text, error: nil, acceptedValue: nil, binding: binding)
        do {
            let value: GizmoValueV2
            if control.config["typedJSON"]?.boolValue == true {
                guard let parsed = try? JSONDecoder().decode(GizmoValueV2.self, from: Data(text.utf8)) else {
                    throw GizmoPlatformError.execution("Enter valid JSON, for example [\"first\", \"second\"].")
                }
                value = parsed
            } else if control.kind == .number {
                guard let number = Double(text), number.isFinite else { throw GizmoPlatformError.execution("Enter a valid number.") }
                value = .number(number)
            } else { value = .string(text) }
            if binding.source == .input, let operation = binding.operation, let name = binding.name,
               let port = manifest.operation(id: operation)?.input(named: name) {
                let full = try GizmoValuePath.setting(inputValue(operation: operation, name: name) ?? .object([:]), path: binding.path, to: value)
                try full.validate(as: port.type, multiple: port.multiple, schema: port.schema)
            }
            if holdsUntilSubmit, binding.source == .state {
                // Held, not written. The accepted value is the unchanged state,
                // so `editorText` keeps showing what was typed until the button.
                heldStateEdits[key] = HeldEdit(binding: binding, value: value)
            } else {
                try apply(binding, to: value)
            }
            editor.acceptedValue = self.value(binding, item: item)
        } catch { editor.error = error.localizedDescription }
        editors[key] = editor
    }

    func canRun(_ operationID: String? = nil) -> Bool {
        let operation = operationID ?? primaryOperation?.id ?? "run"
        return !editors.values.contains { $0.error != nil && ($0.binding.source == .state || $0.binding.operation == operation) }
    }

    private func clearEditors(operation: String, port: String) {
        editors = editors.filter { $0.value.binding.source != .input || $0.value.binding.operation != operation || $0.value.binding.name != port }
    }

    func set(_ binding: GizmoViewBindingV2, to value: GizmoValueV2, item: GizmoValueV2? = nil, holdsUntilSubmit: Bool = false) {
        if holdsUntilSubmit, binding.source == .state {
            heldStateEdits[editorKey(binding: binding, item: item)] = HeldEdit(binding: binding, value: value)
            return
        }
        do {
            try apply(binding, to: value)
            editors = editors.filter { $0.value.binding != binding }
        } catch { self.error = error.localizedDescription }
    }

    private func apply(_ binding: GizmoViewBindingV2, to value: GizmoValueV2) throws {
        switch binding.source {
        case .input:
            guard let operation = binding.operation, let name = binding.name else { return }
            let current = inputValue(operation: operation, name: name) ?? .object([:])
            inputBindings[operation + ":" + name] = .inline(try GizmoValuePath.setting(current, path: binding.path, to: value))
        case .state:
            guard let state else { return }
            let next = try GizmoValuePath.setting(state.value, path: binding.path, to: value)
            self.state = try platform.states.update(instanceID: instanceID, expectedRevision: state.revision, value: next, definition: manifest.state)
        default: throw GizmoPlatformError.execution("Editable controls must bind to an input or app state.")
        }
    }

    /// Every file value's path in a record, however deep: what a card shows.
    static func filePaths(in value: GizmoValueV2) -> [String] {
        switch value {
        case .object(let fields):
            return (fields["path"]?.stringValue.map { [$0] } ?? []) + fields.values.flatMap(filePaths)
        case .array(let items): return items.flatMap(filePaths)
        default: return []
        }
    }

    func chooseFiles(_ urls: [URL], operation: String, port: GizmoPortV2) {
        allowedFiles += urls
        let values = urls.map { GizmoPresentation.fileValue($0).1 }
        guard let first = values.first else { return }
        inputBindings[operation + ":" + port.name] = .inline(port.multiple ? .array(values) : first)
        clearEditors(operation: operation, port: port.name)
    }

    func use(_ reference: GizmoArtifactReferenceV2, operation: String, port: String) {
        inputBindings[operation + ":" + port] = .artifact(reference)
        clearEditors(operation: operation, port: port)
    }

    /// `bound` is what the invoker supplies outright, over anything the
    /// views bind: the clipboard trigger hands the run the copy it is for.
    /// `lifecycle` is a trigger's run, which keeps no artifact
    /// (`GizmoRunScope.lifecycle`).
    func run(_ operationID: String? = nil, action: GizmoActionV2? = nil, item: GizmoValueV2? = nil,
             bound: [String: GizmoInputBindingV2] = [:], mayRequestPermission: Bool = true, lifecycle: Bool = false) {
        // An edit waiting to autosave goes first, so it lands before the
        // action changes what it was written against. A lifecycle run does
        // not flush: it is no one's decision to leave the page.
        if !lifecycle { flushAutosaves() }
        guard let operation = manifest.operation(id: operationID ?? action?.operation ?? primaryOperation?.id ?? "run") else { return }
        guard canRun(operation.id) else { error = "Correct the highlighted fields before running."; return }
        var inputs: [String: GizmoInputBindingV2] = [:]
        for port in operation.inputs {
            if let binding = action?.inputs[port.name] {
                if let reference = reference(binding) { inputs[port.name] = .artifact(reference) }
                else if let value = value(binding, item: item) { inputs[port.name] = .inline(value) }
            } else if let value = effectiveInputBinding(operation: operation.id, name: port.name) { inputs[port.name] = value }
        }
        inputs.merge(bound) { _, given in given }
        let taskID = UUID()
        let requestID = UUID().uuidString
        latestRequests[operation.id] = requestID
        error = nil
        isRunning = true
        let task = Task { @MainActor [self] in
            defer {
                runningTasks[taskID] = nil; isRunning = !runningTasks.isEmpty
            }
            do {
                // File values read from immutable results are explicitly
                // granted by the currently displayed instance's bindings.
                // A person's own run may read every kept input, as it may every
                // artifact: a shown run's record names its input files inline,
                // and a row's action binds a retained artifact's path.
                var fileRoots = allowedFiles + [platform.inputsRoot, platform.artifacts.directory]
                // A press on a card may read the files the card shows: the
                // resident's state named them, written by its own script or
                // an agent, each already holding the person's file access.
                if let item { fileRoots += Self.filePaths(in: item).map { URL(fileURLWithPath: $0) } }
                for run in operationRuns.values {
                    fileRoots += run.outputs.values.compactMap { try? platform.artifacts.managedDirectory($0) }
                    // A folder a finished run took is kept as itself, not
                    // copied under Inputs; its record says so only once the
                    // run has read it from the disk.
                    guard run.status == .succeeded, let ports = manifest.operation(id: run.operationID)?.inputs else { continue }
                    for port in ports {
                        if let value = run.inputs[port.name]?.value { fileRoots += GizmoPlatform.keptFolders(in: value, type: port.type, multiple: port.multiple) }
                    }
                }
                let run = try await GizmoPermissionPresentation.$owner.withValue(permissionOwner) {
                    try await platform.run(gizmoID: manifest.id, operationID: operation.id, inputs: inputs,
                        scope: .init(capabilities: approvedCapabilities, fileRoots: fileRoots, sessionID: "home", mayRequestPermission: mayRequestPermission, lifecycle: lifecycle),
                        instanceID: manifest.state == nil ? nil : instanceID,
                        itemID: item?["id"]?.stringValue, stateTarget: action?.stateTarget, requestID: requestID,
                        revision: draftID == nil ? manifest.revision : nil, draftID: draftID)
                }
                guard latestRequests[operation.id] == requestID else { return }
                operationRuns[operation.id] = run
                try GizmoDisk.write(RunIndex(revision: manifest.revision, operations: operationRuns.mapValues(\.id)), to: runIndexFile)
                approvedCapabilities.formUnion(manifest.capabilities + operation.capabilities)
                if operation.execution.runtime == .python { approvedCapabilities.insert("execution.trusted-local") }
                if let capability = operation.execution.capability { approvedCapabilities.insert(capability) }
                if manifest.state != nil { state = try platform.states.state(instanceID: instanceID, definition: manifest.state) }
            } catch {
                guard latestRequests[operation.id] == requestID else { return }
                self.error = error is CancellationError ? "Stopped." : error.localizedDescription
                if manifest.state != nil { state = try? platform.states.state(instanceID: instanceID, definition: manifest.state) }
            }
        }
        runningTasks[taskID] = task
    }

    func cancel() { runningTasks.values.forEach { $0.cancel() } }

    func waitForIdle() async {
        while let task = runningTasks.values.first { await task.value }
    }

    func reference(_ binding: GizmoViewBindingV2) -> GizmoArtifactReferenceV2? {
        guard let operation = binding.operation, let name = binding.name else { return nil }
        let reference: GizmoArtifactReferenceV2?
        if binding.source == .output { reference = operationRuns[operation]?.outputs[name] }
        else if binding.source == .input { reference = effectiveInputBinding(operation: operation, name: name)?.artifact }
        else { reference = nil }
        return reference.map { .init(id: $0.id, revision: $0.revision, path: $0.path + binding.path) }
    }
}

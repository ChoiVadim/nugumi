import AppKit
import SwiftUI
import GizmateToolAgentCore

struct GizmoSurfaceView: View {
    @StateObject var model: GizmoSurfaceModel
    @ObservedObject var platform: GizmoPlatform
    @ObservedObject var ui: GizmoUIContext
    private let initialRun: GizmoRunV2?

    init(platform: GizmoPlatform, manifest: GizmoManifestV2, ui: GizmoUIContext,
         inputs: [String: GizmoInputBindingV2] = [:], draftID: String? = nil, run: GizmoRunV2? = nil) {
        self.platform = platform
        self.ui = ui
        initialRun = run
        _model = StateObject(wrappedValue: GizmoSurfaceModel(platform: platform, manifest: manifest, inputs: inputs, draftID: draftID, initialRun: run))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.manifest.name).font(.system(size: 15, weight: .semibold))
                        if !model.manifest.summary.isEmpty {
                            Text(model.manifest.summary).font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if model.isRunning {
                        ProgressView().controlSize(.small)
                        Button("Stop") { model.cancel() }.buttonStyle(.plain)
                    } else {
                        SecondaryButton(title: model.manifest.experience == .app ? "Refresh" : "Run") { model.run() }
                            .disabled(!model.canRun())
                    }
                }
                if let operation = model.primaryOperation, !model.uncoveredInputs(operation).isEmpty {
                    GizmoInputForm(model: model, operation: operation)
                }
                if let error = model.error { ChatProblemText(message: error) }
                ForEach(model.manifest.views, id: \.id) { view in
                    GizmoComponentView(model: model, view: view, ui: ui)
                }
                if model.manifest.views.isEmpty {
                    ForEach(model.operationRuns.values.sorted(by: { $0.operationID < $1.operationID }), id: \.id) { run in
                        ForEach(run.outputs.keys.sorted(), id: \.self) { name in
                            if let reference = run.outputs[name], let artifact = try? platform.artifacts.artifact(reference) {
                                GizmoArtifactView(artifact: artifact, platform: platform, ui: ui)
                            }
                        }
                    }
                }
                if !model.operationRuns.isEmpty {
                    DisclosureGroup("Inputs and results") {
                        ForEach(model.operationRuns.values.sorted(by: { $0.operationID < $1.operationID }), id: \.id) { run in
                            ForEach((run.inputs.values.compactMap(\.artifact) + Array(run.outputs.values)), id: \.id) { reference in
                                if let artifact = try? platform.artifacts.artifact(reference) { GizmoArtifactView(artifact: artifact, platform: platform, ui: ui) }
                            }
                        }
                    }.font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
                }
            }.padding(20)
        }
        .foregroundStyle(FlowTheme.ink)
        .task {
            if let operation = model.manifest.lifecycle?.onMount, operation != initialRun?.operationID { model.run(operation, mayRequestPermission: false) }
            if let interval = model.manifest.lifecycle?.refreshIntervalSeconds, let operation = model.manifest.lifecycle?.onRefresh {
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000)) } catch { break }
                    if !model.isRunning { model.run(operation, mayRequestPermission: false) }
                }
            }
        }
        .onDisappear {
            if let operation = model.manifest.lifecycle?.onUnmount { model.run(operation, mayRequestPermission: false) }
        }
    }
}

struct GizmoInputForm: View {
    @ObservedObject var model: GizmoSurfaceModel
    let operation: GizmoOperationV2

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.uncoveredInputs(operation), id: \.name) { port in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(port.label ?? port.name.capitalized).font(.system(size: 11, weight: .medium)).foregroundStyle(FlowTheme.inkSecondary)
                        Spacer()
                        Menu("Use saved result") {
                            ForEach(model.platform.artifacts.artifacts.reversed().filter { GizmoPlatform.compatible($0.type, with: port.type) && $0.multiple == port.multiple }, id: \.id) { artifact in
                                Button(artifact.producer.outputName + " · " + String(artifact.value.platformText.prefix(40))) {
                                    model.use(.init(id: artifact.id, revision: artifact.revision), operation: operation.id, port: port.name)
                                }
                            }
                        }.menuStyle(.borderlessButton).font(.system(size: 10)).fixedSize()
                    }
                    let binding = GizmoViewBindingV2(source: .input, operation: operation.id, name: port.name)
                    if [.file, .image, .video, .audio].contains(port.type) {
                        GizmoFilePickerButton(allowsMultipleSelection: port.multiple, onSelection: {
                            model.chooseFiles($0, operation: operation.id, port: port)
                        }) {
                            Text(fileLabel(port)).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                .background(FlowTheme.subtleFill, in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                        .dropDestination(for: URL.self) { urls, _ in model.chooseFiles(urls, operation: operation.id, port: port); return !urls.isEmpty }
                    } else {
                        GizmoControlView(model: model, control: .init(id: port.name,
                            kind: port.multiple ? .textarea : port.type == .boolean ? .toggle : port.type == .number ? .number : .textarea,
                            binding: binding, config: ["typedJSON": .bool(port.multiple || [.record, .table, .collection, .annotations].contains(port.type))]), item: nil)
                    }
                }
            }
        }
    }

    private func fileLabel(_ port: GizmoPortV2) -> String {
        if let value = model.inputValue(operation: operation.id, name: port.name) {
            if let name = value["name"]?.stringValue { return name }
            if let items = value.arrayValue { return "\(items.count) files selected" }
            if let path = value["path"]?.stringValue { return URL(fileURLWithPath: path).lastPathComponent }
        }
        return port.acquisition.isEmpty ? "Choose or drop files" : "Choose files, or capture when running"
    }
}

/// The reference is weak so a SwiftUI view cannot keep its hosting panel alive.
@MainActor
private final class GizmoOwningWindow: ObservableObject {
    weak var window: NSWindow?
}

private struct GizmoOwningWindowReader: NSViewRepresentable {
    let owner: GizmoOwningWindow

    final class ReaderView: NSView {
        weak var owner: GizmoOwningWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            owner?.window = window
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView(frame: .zero)
        view.owner = owner
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.owner = owner
        owner.window = view.window
    }
}

private struct GizmoFilePickerButton<Label: View>: View {
    let allowsMultipleSelection: Bool
    let onSelection: ([URL]) -> Void
    let label: Label
    @StateObject private var owner = GizmoOwningWindow()

    init(allowsMultipleSelection: Bool, onSelection: @escaping ([URL]) -> Void, @ViewBuilder label: () -> Label) {
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onSelection = onSelection
        self.label = label()
    }

    var body: some View {
        Button {
            guard let window = owner.window, window.attachedSheet == nil else { return }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = allowsMultipleSelection
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.beginSheetModal(for: window) { response in
                guard response == .OK else { return }
                onSelection(panel.urls)
            }
        } label: { label }
        .background(GizmoOwningWindowReader(owner: owner).frame(width: 0, height: 0))
    }
}

struct GizmoControlView: View {
    @ObservedObject var model: GizmoSurfaceModel
    let control: GizmoControlV2
    let item: GizmoValueV2?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let label = control.label { Text(label).font(.system(size: 11)).foregroundStyle(FlowTheme.inkSecondary) }
            if let binding = control.binding {
                switch control.kind {
                case .toggle:
                    Toggle(control.label ?? "Enabled", isOn: Binding(get: { model.value(binding, item: item)?.boolValue ?? false }, set: { model.set(binding, to: .bool($0)) })).toggleStyle(.switch).controlSize(.small)
                case .select:
                    Picker(control.label ?? "Choose", selection: Binding(get: { model.value(binding, item: item)?.platformText ?? "" }, set: { text in
                        if let value = control.options.first(where: { $0.platformText == text }) { model.set(binding, to: value) }
                    })) {
                        ForEach(Array(control.options.enumerated()), id: \.offset) { _, value in Text(value.platformText).tag(value.platformText) }
                    }.labelsHidden()
                case .file, .drop:
                    if let operation = binding.operation, let name = binding.name, let port = model.manifest.operation(id: operation)?.input(named: name) {
                        GizmoFilePickerButton(allowsMultipleSelection: port.multiple, onSelection: {
                            model.chooseFiles($0, operation: operation, port: port)
                        }) { Text("Choose files") }
                        .dropDestination(for: URL.self) { urls, _ in model.chooseFiles(urls, operation: operation, port: port); return !urls.isEmpty }
                    }
                case .number, .text, .textarea:
                    TextField(control.config["placeholder"]?.stringValue ?? "", text: Binding(
                        get: { model.editorText(control, item: item) },
                        set: { model.edit(control, text: $0, item: item) }
                    ), axis: control.kind == .textarea ? .vertical : .horizontal)
                    .textFieldStyle(.plain).lineLimit(1...5).font(.system(size: 12)).padding(10)
                    .background(FlowTheme.subtleFill, in: RoundedRectangle(cornerRadius: 7))
                    if let error = model.editorError(control, item: item) {
                        Text(error).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

struct GizmoComponentView: View {
    @ObservedObject var model: GizmoSurfaceModel
    let view: GizmoViewV2
    let ui: GizmoUIContext
    var item: GizmoValueV2? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = bound("title")?.stringValue, view.component != "button" {
                HStack {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Spacer()
                    reuse
                }
            }
            component
            if view.component != "button" { actionButtons }
            if bound("title") == nil { reuse }
        }
    }

    @ViewBuilder private var component: some View {
        switch view.component {
        case "stack", "card", "form":
            if let subtitle = bound("subtitle")?.stringValue { Text(subtitle).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary) }
            ForEach(view.controls, id: \.id) { control in GizmoControlView(model: model, control: control, item: item) }
            if let content = bound("content") { Text(content.platformText).font(.system(size: 12)).textSelection(.enabled) }
            children(item)
        case "button":
            Button(bound("title")?.stringValue ?? view.config["label"]?.stringValue ?? "Run") {
                if let action = view.actions.first { model.run(action: action, item: item) }
            }.buttonStyle(.bordered)
                .disabled(view.actions.first.map { !model.canRun($0.operation) } ?? true)
        case "list", "grid":
            let values = filteredItems
            if values.isEmpty { Text(view.config["emptyText"]?.stringValue ?? "Nothing here yet.").font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary) }
            if view.component == "grid" {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .topLeading)], alignment: .leading, spacing: 12) {
                    ForEach(GizmoSurfaceItem.identify(values)) { child in itemRow(child.value) }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(GizmoSurfaceItem.identify(values)) { child in
                        itemRow(child.value)
                        Divider()
                    }
                }
            }
        case "annotations":
            if let image = bound("image") { GizmoAnnotationImage(value: image, annotations: bound("content") ?? .array([])) }
            else { data(.annotations) }
        case "text": data(.text)
        case "markdown": data(.markdown)
        case "table":
            if !GizmoSurfaceActions.perItem(view).isEmpty, let value = bound("content"), let table = try? value.decode(GizmoTableValueV2.self) {
                selectableTable(table)
            } else { data(.table) }
        case "gallery":
            if !GizmoSurfaceActions.perItem(view).isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .topLeading)], alignment: .leading, spacing: 12) {
                    ForEach(GizmoSurfaceItem.identify(filteredItems)) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            if let typeName = entry.value["type"]?.stringValue, let type = GizmoDataTypeV2(rawValue: typeName), let value = entry.value["value"] {
                                GizmoDataView(value: value, type: type, reference: nil, platform: model.platform, ui: ui)
                            }
                            itemActions(entry.value)
                        }
                    }
                }
            } else { data(.collection, key: "items") }
        case "image": data(.image)
        case "file": data(.file)
        default: Text("This view needs a newer version of Gizmate.").font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary)
        }
    }

    private func itemRow(_ child: GizmoValueV2) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if view.children.isEmpty {
                Text(child[view.config["titleKey"]?.stringValue ?? "title"]?.platformText ?? child["label"]?.platformText ?? child.platformText)
                    .font(.system(size: 12)).lineLimit(4).textSelection(.enabled)
            } else { children(child) }
            itemActions(child)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }

    private func itemActions(_ child: GizmoValueV2) -> some View {
        HStack(spacing: 8) {
            ForEach(GizmoSurfaceActions.perItem(view), id: \.id) { action in
                Button(action.id.replacingOccurrences(of: "_", with: " ").capitalized) { model.run(action: action, item: child) }
                    .buttonStyle(.bordered).controlSize(.small).disabled(!model.canRun(action.operation))
            }
        }
    }

    private func selectableTable(_ table: GizmoTableValueV2) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    ForEach(table.columns, id: \.name) { column in Text(column.label ?? column.name).fontWeight(.medium) }
                    Text("Actions").fontWeight(.medium)
                }
                ForEach(table.rows, id: \.id) { row in
                    GridRow {
                        ForEach(table.columns, id: \.name) { column in Text(row.values[column.name]?.platformText ?? "").textSelection(.enabled) }
                        itemActions(.object(["id": .string(row.id), "values": .object(row.values)]))
                    }
                }
            }.font(.system(size: 12))
        }
    }

    private func bound(_ key: String) -> GizmoValueV2? { view.bindings[key].flatMap { model.value($0, item: item) } }
    private var filteredItems: [GizmoValueV2] {
        let items = bound("items")?.arrayValue ?? []
        let query = bound("query")?.stringValue ?? ""
        return query.isEmpty ? items : items.filter { $0.platformText.localizedCaseInsensitiveContains(query) }
    }
    private func children(_ item: GizmoValueV2?) -> some View {
        ForEach(view.children, id: \.id) { child in AnyView(GizmoComponentView(model: model, view: child, ui: ui, item: item)) }
    }
    @ViewBuilder private func data(_ type: GizmoDataTypeV2, key: String = "content") -> some View {
        if let value = bound(key) { GizmoDataView(value: value, type: type, reference: view.bindings[key].flatMap(model.reference), platform: model.platform, ui: ui) }
    }
    @ViewBuilder private var reuse: some View {
        if let binding = view.bindings["content"] ?? view.bindings["items"], let reference = model.reference(binding),
           let artifact = try? model.platform.artifacts.artifact(reference) {
            GizmoReuseMenu(reference: reference, type: artifact.type, multiple: artifact.multiple, platform: model.platform, ui: ui)
        }
    }
    private var actionButtons: some View {
        HStack(spacing: 10) {
            ForEach(GizmoSurfaceActions.global(view), id: \.id) { action in
                Button(action.id.replacingOccurrences(of: "_", with: " ").capitalized) { model.run(action: action, item: item) }
                    .buttonStyle(.bordered).controlSize(.small).disabled(!model.canRun(action.operation))
            }
        }
    }
}

enum GizmoAnnotationGeometry {
    static func imageRect(size image: CGSize, in canvas: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, canvas.width > 0, canvas.height > 0,
              image.width.isFinite, image.height.isFinite, canvas.width.isFinite, canvas.height.isFinite else { return .zero }
        let scale = min(canvas.width / image.width, canvas.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func point(_ geometry: GizmoValueV2, x: String = "x", y: String = "y", in image: CGRect) -> CGPoint? {
        guard let x = geometry[x]?.numberValue, let y = geometry[y]?.numberValue, x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: image.minX + min(1, max(0, x)) * image.width, y: image.minY + min(1, max(0, y)) * image.height)
    }

    static func rect(_ geometry: GizmoValueV2, in image: CGRect) -> CGRect? {
        guard let x = geometry["x"]?.numberValue, let y = geometry["y"]?.numberValue,
              let width = geometry["width"]?.numberValue, let height = geometry["height"]?.numberValue,
              x.isFinite, y.isFinite, width.isFinite, height.isFinite, width >= 0, height >= 0 else { return nil }
        let rect = CGRect(x: image.minX + x * image.width, y: image.minY + y * image.height,
                          width: width * image.width, height: height * image.height)
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite else { return nil }
        // Shapes may cross the image border. Preserve their location and size;
        // the shared Canvas clips paint instead of shifting the annotation.
        return rect
    }

    static func path(_ mark: GizmoAnnotationV2, in image: CGRect) -> Path? {
        switch mark.kind {
        case "rectangle": return rect(mark.geometry, in: image).map { Path($0) }
        case "ellipse": return rect(mark.geometry, in: image).map { Path(ellipseIn: $0) }
        case "arrow":
            guard let start = point(mark.geometry, x: "fromX", y: "fromY", in: image),
                  let end = point(mark.geometry, x: "toX", y: "toY", in: image) else { return nil }
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            guard length > 0 else { return nil }
            let head = min(12, length / 3)
            let direction = CGPoint(x: dx / length, y: dy / length)
            var path = Path()
            path.move(to: start)
            path.addLine(to: end)
            path.move(to: CGPoint(x: end.x - head * direction.x + head * 0.5 * direction.y,
                                 y: end.y - head * direction.y - head * 0.5 * direction.x))
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x - head * direction.x - head * 0.5 * direction.y,
                                    y: end.y - head * direction.y + head * 0.5 * direction.x))
            return path
        default: return nil
        }
    }
}

private struct GizmoAnnotationImage: View {
    let value: GizmoValueV2
    let annotations: GizmoValueV2
    var body: some View {
        if let path = value["path"]?.stringValue, let image = NSImage(contentsOfFile: path), image.size.width > 0, image.size.height > 0 {
            Canvas { context, size in
                let frame = GizmoAnnotationGeometry.imageRect(size: image.size, in: size)
                context.draw(Image(nsImage: image), in: frame)
                context.clip(to: Path(frame))
                for mark in (try? annotations.decode([GizmoAnnotationV2].self)) ?? [] {
                    let tint = AskAnnotationPalette.color(named: mark.data?["color"]?.stringValue)
                    if let path = GizmoAnnotationGeometry.path(mark, in: frame) {
                        context.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: 4)
                        context.stroke(path, with: .color(Color(nsColor: tint)), lineWidth: 2)
                    } else if mark.kind == "label", let label = mark.label,
                              let point = GizmoAnnotationGeometry.point(mark.geometry, in: frame) {
                        let text = context.resolve(Text(label).font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(nsColor: AskAnnotationPalette.ink(on: tint))))
                        let measured = text.measure(in: CGSize(width: max(1, frame.width - 12), height: max(1, frame.height - 8)))
                        let labelSize = CGSize(width: min(frame.width, measured.width + 12), height: min(frame.height, measured.height + 8))
                        let labelFrame = CGRect(x: min(point.x, frame.maxX - labelSize.width), y: min(point.y, frame.maxY - labelSize.height),
                                                width: labelSize.width, height: labelSize.height)
                        context.fill(Path(roundedRect: labelFrame, cornerRadius: 4), with: .color(Color(nsColor: tint)))
                        context.draw(text, in: labelFrame.insetBy(dx: 6, dy: 4))
                    }
                }
            }
            .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
            .frame(maxHeight: 320)
            .accessibilityLabel("Annotated image")
        }
    }
}

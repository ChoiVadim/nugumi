import AppKit
import SwiftUI
import GizmateToolAgentCore

/// What an `app` gizmo draws through, on an edge or in a window of its own,
/// and what a `tool` gizmo's run card is. An app is one of the panel's
/// residents and composes the kit the shipped residents use (DESIGN.md
/// §21): it draws no name of its own (its tab has it), no run plumbing and
/// no inset of its own, and it refreshes through a floated disc only when
/// its manifest declares something to refresh. A tool's run card keeps its
/// name, its Run and its results: it is a card in a window.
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

    private var isResident: Bool { model.manifest.experience == .app }

    /// What runs when the panel opens. There is no refresh disc: a person
    /// never asks a resident to be current, it is current (decided
    /// 2026-09-23), so an app that declares only onRefresh runs it here too
    /// rather than waiting for a tap nobody should have to make.
    private var openOperation: String? { model.manifest.lifecycle?.onMount ?? model.manifest.lifecycle?.onRefresh }

    var body: some View {
        // `OverlayScrollHost`, not a SwiftUI `ScrollView`: in the dock's
        // borderless panel AppKit reverts a set-by-property overlay scroller
        // to the wide legacy one whose track never hides (DESIGN.md §8), the
        // one Notes never shows because it reads through this host. Nothing
        // lazy sits inside it (§8), so the grids take their width from a
        // reader placed out here, where the container is already resolved.
        GeometryReader { proxy in
            OverlayScrollHost {
                // Exactly the panel's width, never more: a long link or title
                // wraps rather than widening the page into a sideways scroll
                // (2026-09-23, the Notion resident).
                content.environment(\.gizmoSurfaceWidth, max(proxy.size.width - 4, 0))
                    .frame(width: max(proxy.size.width, 0), alignment: .leading)
            }
        }
        .foregroundStyle(FlowTheme.ink)
        .background(GizmoOwningWindowReader(owner: model.permissionOwner).frame(width: 0, height: 0))
        .task {
            if let operation = openOperation, operation != initialRun?.operationID { model.run(operation, mayRequestPermission: false) }
            if let interval = model.manifest.lifecycle?.refreshIntervalSeconds, let operation = model.manifest.lifecycle?.onRefresh {
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000)) } catch { break }
                    if !model.isRunning { model.run(operation, mayRequestPermission: false, lifecycle: true) }
                }
            }
        }
        .onDisappear {
            if let operation = model.manifest.lifecycle?.onUnmount { model.run(operation, mayRequestPermission: false) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !isResident { runCardHeader }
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
            // A run's plumbing belongs to a run card; a resident shows
            // what it holds, the way Notes never lists its saves.
            if !isResident, !model.operationRuns.isEmpty {
                DisclosureGroup("Inputs and results") {
                    ForEach(model.operationRuns.values.sorted(by: { $0.operationID < $1.operationID }), id: \.id) { run in
                        ForEach((run.inputs.values.compactMap(\.artifact) + Array(run.outputs.values)), id: \.id) { reference in
                            if let artifact = try? platform.artifacts.artifact(reference) { GizmoArtifactView(artifact: artifact, platform: platform, ui: ui) }
                        }
                    }
                }.font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
            }
        }
        // Clear of the scroller, as every resident keeps; the panel or the
        // window holds the whole view off the glass (DESIGN.md §21).
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A tool's run card names itself: it is a card in a window, not a tab.
    private var runCardHeader: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.manifest.name).font(.system(size: 15, weight: .semibold))
                if !model.manifest.summary.isEmpty {
                    Text(model.manifest.summary).font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            // No cancel: the card closes like any window, and a run the
            // person is waiting on is shown by the spinner alone (2026-09-23).
            if model.isRunning {
                ProgressView().controlSize(.small)
            } else {
                SecondaryButton(title: "Run") { model.run() }
                    .disabled(!model.canRun())
            }
        }
    }
}

struct GizmoInputForm: View {
    @ObservedObject var model: GizmoSurfaceModel
    let operation: GizmoOperationV2

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(model.uncoveredInputs(operation), id: \.name) { port in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        KitSectionLabel(text: port.label ?? port.name.capitalized)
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
                        GizmoFilePickerButton(allowsMultipleSelection: port.multiple, allowsFolders: port.type == .file, onSelection: {
                            model.chooseFiles($0, operation: operation.id, port: port)
                        }) {
                            Text(fileLabel(port)).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                .modifier(KitFieldChrome())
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
    let allowsFolders: Bool
    let onSelection: ([URL]) -> Void
    let label: Label
    @StateObject private var owner = GizmoOwningWindow()

    init(allowsMultipleSelection: Bool, allowsFolders: Bool, onSelection: @escaping ([URL]) -> Void, @ViewBuilder label: () -> Label) {
        self.allowsMultipleSelection = allowsMultipleSelection
        self.allowsFolders = allowsFolders
        self.onSelection = onSelection
        self.label = label()
    }

    var body: some View {
        Button {
            guard let window = owner.window, window.attachedSheet == nil else { return }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = allowsMultipleSelection
            panel.canChooseDirectories = allowsFolders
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
    /// True inside a form: a state edit waits for the form's button.
    var holdsStateEdits = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label = control.label { KitSectionLabel(text: label) }
            if let binding = control.binding {
                switch control.kind {
                case .toggle:
                    Toggle(control.label ?? "Enabled", isOn: Binding(get: { model.displayValue(binding, item: item)?.boolValue ?? false },
                                                                     set: { model.set(binding, to: .bool($0), item: item, holdsUntilSubmit: holdsStateEdits) })).toggleStyle(.switch).controlSize(.small)
                case .select:
                    Picker(control.label ?? "Choose", selection: Binding(get: { model.displayValue(binding, item: item)?.platformText ?? "" }, set: { text in
                        if let value = control.options.first(where: { $0.platformText == text }) { model.set(binding, to: value, item: item, holdsUntilSubmit: holdsStateEdits) }
                    })) {
                        ForEach(Array(control.options.enumerated()), id: \.offset) { _, value in Text(value.platformText).tag(value.platformText) }
                    }.labelsHidden()
                case .file, .drop:
                    if let operation = binding.operation, let name = binding.name, let port = model.manifest.operation(id: operation)?.input(named: name) {
                        GizmoFilePickerButton(allowsMultipleSelection: port.multiple, allowsFolders: port.type == .file, onSelection: {
                            model.chooseFiles($0, operation: operation, port: port)
                        }) { SecondaryButtonLabel(title: "Choose files") }
                        .buttonStyle(.plain)
                        .dropDestination(for: URL.self) { urls, _ in model.chooseFiles(urls, operation: operation, port: port); return !urls.isEmpty }
                    }
                case .number, .text, .textarea:
                    KitTextField(placeholder: control.config["placeholder"]?.stringValue ?? "", text: Binding(
                        get: { model.editorText(control, item: item) },
                        set: { model.edit(control, text: $0, item: item, holdsUntilSubmit: holdsStateEdits) }
                    // A textarea grows with its text: a page edited in place
                    // scrolled inside five lines, a scroll inside the panel's
                    // own (DESIGN.md §8).
                    ), axis: control.kind == .textarea ? .vertical : .horizontal, lineLimit: control.kind == .textarea ? 3...10_000 : 1...5)
                    if let error = model.editorError(control, item: item) {
                        ChatProblemText(message: error)
                    }
                }
            }
        }
    }
}

/// The catalog's components as the renderer names them. `CaseIterable` is
/// what `EdgeKitParityTests` diffs against `GizmoComponentCatalog.components`,
/// and the exhaustive switch in `GizmoComponentView` is what keeps a case
/// from joining here without a drawing.
enum KitComponent: String, CaseIterable {
    case stack, text, markdown, table, list, grid, gallery, card, file, image, annotations, chart, meter, form, button, timer
}

/// One view of a manifest, drawn as the kit view its component names
/// (DESIGN.md §21). Nothing here reads a colour, a size or a padding from
/// the manifest; the catalog refuses such keys at staging.
struct GizmoComponentView: View {
    @ObservedObject var model: GizmoSurfaceModel
    let view: GizmoViewV2
    let ui: GizmoUIContext
    var item: GizmoValueV2? = nil
    /// Where the row lives in state, when this view draws a record of a list
    /// bound to state and the record has an id: a control bound to the row
    /// ({source: item, path: [title]}) writes there, so a card is edited in
    /// place (2026-09-23, a Notion page edited in its card).
    var rowPath: [String]? = nil
    @Environment(\.gizmoSurfaceWidth) private var surfaceWidth
    /// How many records of a list, grid or gallery are drawn. Nothing lazy
    /// may sit inside `OverlayScrollHost` (DESIGN.md §8), so every record is
    /// a real view with its own hover and cursor tracking: a clipboard
    /// history of 68 copies built 68 cards, and the panel took a moment to
    /// open and trailed the pointer once it had. A page is drawn and grows
    /// by one on a press, so a resident costs what the person asked to see
    /// rather than what its state holds.
    @State private var shown = Self.pageSize

    static let pageSize = 20

    private var title: String? { bound("title")?.stringValue }

    /// `when` and `unless` decide whether the view is here at all: a chat
    /// replaces the list of chats in the same panel by binding the key the
    /// list's row action writes.
    var body: some View {
        if view.isShown(resolving: { model.value($0, item: item) }) { component }
    }

    @ViewBuilder private var component: some View {
        switch KitComponent(rawValue: view.component) {
        case .button?: button
        case .card?: card
        case .stack?, .form?: labelled { group }
        case .list?: labelled { list }
        case .grid?: labelled { grid }
        case .gallery?: labelled { gallery }
        // A value view bound to nothing draws nothing at all, not an empty
        // group: inside a card each empty group still took the stack's
        // spacing, and a text child on a picture's card is bound to nothing.
        // An empty string is nothing too: a status line holding "" drew an
        // empty row and its spacing at the top of the panel.
        case .text?: if hasText { labelled { data(.text) } }
        case .markdown?: if hasText { labelled { data(.markdown) } }
        case .table?: labelled { table }
        case .image?: if bound("content") != nil { labelled { data(.image) } }
        case .file?: if bound("content") != nil { labelled { data(.file) } }
        case .annotations?: labelled { annotations }
        // A gauge whose value is not the shape it draws is drawn as
        // nothing, the way a value view bound to nothing is: staging
        // refuses the shapes it can see, and a run that later prints a
        // worse one leaves no line rather than a line nobody can defend.
        case .chart?: if bound("content") != nil { labelled { chart } }
        case .meter?: if bound("content") != nil { labelled { meter } }
        case .timer?: labelled { timer }
        case nil: Text("This view needs a newer version of Gizmate.").font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary)
        }
    }

    /// A titled view gets a section label, never a heading: a resident has
    /// one heading and it is its tab. The reuse menu rides on the label's
    /// line when there is one, and under the content when there is not.
    private func labelled<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack {
                    KitSectionLabel(text: title)
                    Spacer()
                    reuse
                }
            }
            content()
            actionButtons
            if title == nil { reuse }
        }
    }

    @ViewBuilder private var group: some View {
        if GizmoSurfaceModel.autosaves(view) {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: model.heldStateEdits) { _ in model.scheduleAutosave(view, item: item, rowPath: rowPath) }
                .onDisappear { model.saveNow(view, item: item, rowPath: rowPath) }
        }
        if let subtitle = bound("subtitle")?.stringValue { Text(subtitle).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary) }
        ForEach(view.controls, id: \.id) { control in
            GizmoControlView(model: model, control: GizmoSurfaceModel.control(control, inRow: rowPath), item: item, holdsStateEdits: isForm)
        }
        if let content = bound("content") { Text(content.platformText).font(.system(size: 13)).textSelection(.enabled) }
        children(item, rowPath: rowPath)
    }

    private var isForm: Bool { KitComponent(rawValue: view.component) == .form }

    /// The note card's chrome around a record: its title inside the frame,
    /// where a card's name lives, at the note card's 13.5pt.
    private var card: some View {
        SubCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if let title {
                    HStack {
                        Text(title).font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        reuse
                    }
                }
                group
                actionButtons
                if title == nil { reuse }
            }
        }
    }

    private var button: some View {
        SecondaryButton(title: title ?? view.config["label"]?.stringValue ?? "Run") {
            if let action = view.actions.first { model.run(action: action, item: item) }
        }
        .disabled(view.actions.first.map { !model.canRun($0.operation) } ?? true)
    }

    /// Records as note cards (DESIGN.md §21), 14pt apart and nothing ruled
    /// between: a clipboard history drew as hairlined rows with a capsule
    /// each, beside a Notes that draws the same kind of thing as cards.
    @ViewBuilder private var list: some View {
        let values = GizmoSurfaceItem.identify(filteredItems)
        let actions = GizmoSurfaceActions.perItem(view)
        let tap = GizmoSurfaceActions.onItemTap(view)
        if values.isEmpty { KitEmptyState(text: emptyText) }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(values.prefix(shown)) { child in
                KitRecordCard(title: rowTitle(child.value), subtitle: rowSubtitle(child.value),
                              hasActions: !actions.isEmpty, revealsActionsOnHover: actions.allSatisfy { $0.icon != nil },
                              onTap: tap.map { action in { model.run(action: action, item: child.value) } },
                              drag: dragProvider(for: child.value)) {
                    children(child.value, rowPath: rowPath(of: child.value))
                } actions: {
                    itemActions(child.value)
                }
            }
            showMore(values.count)
        }
    }

    /// What a page leaves behind, named so the person knows how much is
    /// there. A button, not a scroll trigger: a scroll view that grows as
    /// it is scrolled never reaches its end, and this one is the whole
    /// panel's.
    @ViewBuilder private func showMore(_ total: Int) -> some View {
        if total > shown {
            SecondaryButton(title: "Show \(total - shown) more") { shown += Self.pageSize }
        }
    }

    /// What a card drags out of the panel, from the list's `drag` binding
    /// read against the item: a text value as text, a file or image value as
    /// its file, so a copy lands in a field and a picture in a folder, as a
    /// gallery's files always did. Nil, and the card does not drag.
    private func dragProvider(for item: GizmoValueV2) -> (() -> NSItemProvider)? {
        guard let binding = view.bindings["drag"], let value = model.value(binding, item: item) else { return nil }
        if let path = value["path"]?.stringValue {
            return { NSItemProvider(contentsOf: URL(fileURLWithPath: path)) ?? NSItemProvider() }
        }
        guard let text = value.stringValue, !text.isEmpty else { return nil }
        return { NSItemProvider(object: text as NSString) }
    }

    @ViewBuilder private var grid: some View {
        let values = GizmoSurfaceItem.identify(filteredItems)
        if values.isEmpty { KitEmptyState(text: emptyText) }
        let tap = GizmoSurfaceActions.onItemTap(view)
        KitEagerGrid(Array(values.prefix(shown)), width: surfaceWidth) { child in
            KitGridCell(title: rowTitle(child.value), subtitle: rowSubtitle(child.value)) {
                children(child.value, rowPath: rowPath(of: child.value))
                itemActions(child.value)
            }
            .contentShape(Rectangle())
            .onTapGesture { if let tap { model.run(action: tap, item: child.value) } }
        }
        showMore(values.count)
    }

    @ViewBuilder private var gallery: some View {
        if !GizmoSurfaceActions.perItem(view).isEmpty {
            let values = GizmoSurfaceItem.identify(filteredItems)
            if values.isEmpty { KitEmptyState(text: emptyText) }
            KitEagerGrid(Array(values.prefix(shown)), width: surfaceWidth) { entry in
                KitGridCell(title: entry.value["label"]?.stringValue ?? "") {
                    if let typeName = entry.value["type"]?.stringValue, let type = GizmoDataTypeV2(rawValue: typeName), let value = entry.value["value"] {
                        GizmoDataView(value: value, type: type, reference: nil, platform: model.platform, ui: ui)
                    }
                    itemActions(entry.value)
                }
            }
            showMore(values.count)
        } else if filteredItems.isEmpty {
            KitEmptyState(text: emptyText)
        } else {
            data(.collection, key: "items")
        }
    }

    @ViewBuilder private var table: some View {
        if !GizmoSurfaceActions.perItem(view).isEmpty, let value = bound("content"), let table = try? value.decode(GizmoTableValueV2.self) {
            selectableTable(table)
        } else { data(.table) }
    }

    /// The kit's line, over the series the content binding holds.
    @ViewBuilder private var chart: some View {
        if let values = KitChart.series(from: bound("content")) { KitChart(values: values) }
    }

    /// The kit's bar, at the fraction the content binding holds.
    @ViewBuilder private var meter: some View {
        if let fraction = KitMeter.fraction(from: bound("content")) { KitMeter(fraction: fraction) }
    }

    /// The kit's readout, counting up from the instant startedAt holds or
    /// down to the one until holds; a null or absent startedAt is stopped,
    /// a non-number elapsed is none, and a null until is no countdown.
    private var timer: some View {
        KitTimer(startedAt: bound("startedAt")?.numberValue, elapsed: bound("elapsed")?.numberValue ?? 0, until: KitTimer.instant(from: bound("until")))
    }

    @ViewBuilder private var annotations: some View {
        if let image = bound("image") { GizmoAnnotationImage(value: image, annotations: bound("content") ?? .array([])) }
        else { data(.annotations) }
    }

    private var emptyText: String { view.config["emptyText"]?.stringValue ?? "Nothing here yet." }

    /// `titleKey` names the row's title; without one, a row whose content
    /// is its children has no title line, and a bare row shows what it can.
    private func rowTitle(_ child: GizmoValueV2) -> String {
        if let key = view.config["titleKey"]?.stringValue, let text = child[key]?.platformText { return text }
        if !view.children.isEmpty { return "" }
        return child["title"]?.platformText ?? child["label"]?.platformText ?? child.platformText
    }

    private func rowSubtitle(_ child: GizmoValueV2) -> String? {
        guard let key = view.config["subtitleKey"]?.stringValue, let text = child[key]?.platformText, !text.isEmpty else { return nil }
        return text
    }

    /// One action's control: the kit's icon button when the action names an
    /// icon, bare until hovered with its words in the tooltip, the way Notes
    /// draws a row's own actions (DESIGN.md §21); the labelled button
    /// otherwise. A symbol this Mac lacks shows sparkles, as a manifest's does.
    @ViewBuilder private func actionControl(_ action: GizmoActionV2, run: @escaping () -> Void) -> some View {
        let title = GizmoSurfaceActions.title(of: action, in: view)
        if let icon = action.icon {
            RowIconButton(symbol: NSImage(systemSymbolName: icon, accessibilityDescription: nil) == nil ? "sparkles" : icon, action: run)
                .help(title)
        } else {
            SecondaryButton(title: title, action: run)
        }
    }

    private func itemActions(_ child: GizmoValueV2) -> some View {
        HStack(spacing: 8) {
            ForEach(GizmoSurfaceActions.perItem(view), id: \.id) { action in
                actionControl(action) { model.run(action: action, item: child) }
                    .disabled(!model.canRun(action.operation))
            }
        }
    }

    /// The kit's table with a row's actions at its trailing end (DESIGN.md
    /// §21): columns share the width, cells wrap, nothing scrolls sideways.
    private func selectableTable(_ table: GizmoTableValueV2) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(table.columns, id: \.name) { column in
                    KitSectionLabel(text: column.label ?? column.name).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(.vertical, 6)
            KitHairline()
            ForEach(table.rows, id: \.id) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(table.columns, id: \.name) { column in
                        Text(row.values[column.name]?.platformText ?? "").font(.system(size: 12)).textSelection(.enabled)
                            .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    itemActions(.object(["id": .string(row.id), "values": .object(row.values)]))
                }.padding(.vertical, 8)
                KitHairline()
            }
        }
    }

    private var hasText: Bool { bound("content").map { $0 != .null && $0.stringValue?.isEmpty != true } ?? false }
    private func bound(_ key: String) -> GizmoValueV2? { view.bindings[key].flatMap { model.value($0, item: item) } }
    private var filteredItems: [GizmoValueV2] {
        let items = bound("items")?.arrayValue ?? []
        let query = bound("query")?.stringValue ?? ""
        return query.isEmpty ? items : items.filter { $0.platformText.localizedCaseInsensitiveContains(query) }
    }
    private func children(_ item: GizmoValueV2?, rowPath: [String]? = nil) -> some View {
        ForEach(view.children, id: \.id) { child in AnyView(GizmoComponentView(model: model, view: child, ui: ui, item: item, rowPath: rowPath)) }
    }
    /// A record's place in state: the list's items key, then the record's id.
    private func rowPath(of row: GizmoValueV2) -> [String]? {
        guard let items = view.bindings["items"], items.source == .state, let id = row["id"]?.stringValue else { return nil }
        return items.path + [id]
    }
    @ViewBuilder private func data(_ type: GizmoDataTypeV2, key: String = "content") -> some View {
        // An image inside a row is a thumbnail; a panel's own is the preview (DESIGN.md §21).
        if let value = bound(key) { GizmoDataView(value: value, type: type, thumbnail: item != nil, reference: view.bindings[key].flatMap(model.reference), platform: model.platform, ui: ui) }
    }
    @ViewBuilder private var reuse: some View {
        if let binding = view.bindings["content"] ?? view.bindings["items"], let reference = model.reference(binding),
           let artifact = try? model.platform.artifacts.artifact(reference) {
            GizmoReuseMenu(reference: reference, type: artifact.type, multiple: artifact.multiple, platform: model.platform, ui: ui)
        }
    }
    /// A form's button writes what its controls held before it runs the
    /// action; a form of state-bound controls with no action gets a Save
    /// button for the same reason. Forms submit explicitly.
    @ViewBuilder private var actionButtons: some View {
        let actions = GizmoSurfaceActions.global(view)
        if GizmoSurfaceModel.autosaves(view) {
            // Saves on its own; a button would be a second way to do it.
            EmptyView()
        } else if !actions.isEmpty {
            HStack(spacing: 10) {
                ForEach(actions, id: \.id) { action in
                    actionControl(action) {
                        if isForm { model.submit(view, action: action, item: item, rowPath: rowPath) } else { model.run(action: action, item: item) }
                    }
                    .disabled(!model.canRun(action.operation))
                }
            }
        } else if isForm, GizmoSurfaceModel.formNeedsSaveButton(view) {
            SecondaryButton(title: GizmoSurfaceActions.title(of: nil, in: view)) { model.submit(view, action: nil, item: item, rowPath: rowPath) }
                .disabled(!model.holdsStateEdits(in: view, item: item) || !model.canRun())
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

/// The width the surface was given, read outside the scroll host (DESIGN.md
/// §8) and passed down to the eager grids inside it.
private struct GizmoSurfaceWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    var gizmoSurfaceWidth: CGFloat {
        get { self[GizmoSurfaceWidthKey.self] }
        set { self[GizmoSurfaceWidthKey.self] = newValue }
    }
}

/// Rows of cells laid out eagerly, as many columns of at least 150pt as the
/// width allows: what `LazyVGrid(.adaptive)` drew, without the lazy container
/// that collapses to nothing inside `OverlayScrollHost` (DESIGN.md §8). The
/// width is the surface's, read outside the host; before its first frame
/// there is one column.
private struct KitEagerGrid<Item: Identifiable, Cell: View>: View {
    private let items: [Item]
    private let width: CGFloat
    private let cell: (Item) -> Cell
    private static var minimum: CGFloat { 150 }

    init(_ items: [Item], width: CGFloat, @ViewBuilder cell: @escaping (Item) -> Cell) {
        self.items = items
        self.width = width
        self.cell = cell
    }

    var body: some View {
        let columns = SurfaceGridMetrics.columns(available: width, minimum: Self.minimum)
        let cellWidth = SurfaceGridMetrics.columnWidth(available: width, minimum: Self.minimum)
        VStack(alignment: .leading, spacing: SurfaceGridMetrics.spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: SurfaceGridMetrics.spacing) {
                    ForEach(items[start..<min(start + columns, items.count)]) { item in
                        cell(item).frame(width: cellWidth, alignment: .top)
                    }
                }
            }
        }
    }
}

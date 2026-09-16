import AppKit
import SwiftUI
import GizmateToolAgentCore

struct GizmoArtifactView: View {
    let artifact: GizmoArtifactV2
    let platform: GizmoPlatform
    let ui: GizmoUIContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(artifact.producer.outputName.replacingOccurrences(of: "input.", with: "").replacingOccurrences(of: "_", with: " ").capitalized)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                GizmoReuseMenu(reference: .init(id: artifact.id, revision: artifact.revision), type: artifact.type,
                               multiple: artifact.multiple, platform: platform, ui: ui)
            }
            GizmoDataView(value: artifact.value, type: artifact.type, multiple: artifact.multiple,
                          reference: .init(id: artifact.id, revision: artifact.revision), platform: platform, ui: ui)
        }
        .foregroundStyle(FlowTheme.ink)
        .padding(.vertical, 8)
    }
}

struct GizmoReuseMenu: View {
    let reference: GizmoArtifactReferenceV2
    let type: GizmoDataTypeV2
    var multiple = false
    let platform: GizmoPlatform
    let ui: GizmoUIContext

    var body: some View {
        let selected = GizmoSelectionMetadata.resolve(reference, store: platform.artifacts)
        Menu {
            if let value = try? platform.artifacts.value(reference) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value.platformText, forType: .string)
                }
            }
            Divider()
            Section("Your gizmos") {
                destinations(platform.catalog.filter { !$0.id.hasPrefix("builtin.") }, selected: selected)
            }
            Section("Built-in actions") {
                destinations(platform.catalog.filter { $0.id.hasPrefix("builtin.") }, selected: selected)
            }
        } label: {
            Label("Use in…", systemImage: "arrow.up.forward")
                .font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    @ViewBuilder private func destinations(_ manifests: [GizmoManifestV2], selected: (type: GizmoDataTypeV2, multiple: Bool)?) -> some View {
        ForEach(manifests, id: \.id) { manifest in
            if let operation = manifest.operation(id: "run") ?? manifest.operations.first,
               let port = operation.inputs.first(where: { GizmoPlatform.compatible(selected?.type ?? type, with: $0.type) && $0.multiple == (selected?.multiple ?? multiple) }) {
                Button(manifest.name) { ui.open(manifest.id, [port.name: .artifact(reference)]) }
            }
        }
    }
}

struct GizmoDataView: View {
    let value: GizmoValueV2
    let type: GizmoDataTypeV2
    var multiple = false
    var reference: GizmoArtifactReferenceV2?
    let platform: GizmoPlatform
    let ui: GizmoUIContext

    var body: some View { content }

    @ViewBuilder private var content: some View {
        if multiple, let values = value.arrayValue {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    let child = reference.map { GizmoArtifactReferenceV2(id: $0.id, revision: $0.revision, path: $0.path + [String(index)]) }
                    AnyView(GizmoDataView(value: value, type: type, reference: child, platform: platform, ui: ui))
                    if let child { GizmoReuseMenu(reference: child, type: type, platform: platform, ui: ui) }
                }
            }
        } else {
            switch type {
            case .text, .markdown:
                // A number or a boolean bound to a text view is text too: a tap
                // counter's count drew nothing here for want of a string.
                ChatAnswerText(markdown: value.stringValue ?? value.platformText)
            case .image:
                GizmoFilePreview(value: value, showsImage: true)
            case .file, .audio, .video:
                GizmoFilePreview(value: value, showsImage: false)
            case .table:
                table
            case .collection:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240))], alignment: .leading, spacing: 12) {
                    ForEach((try? value.decode([GizmoCollectionItemV2].self)) ?? [], id: \.id) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            if let label = item.label { Text(label).font(.system(size: 12, weight: .medium)).lineLimit(2) }
                            let child = reference.map { GizmoArtifactReferenceV2(id: $0.id, revision: $0.revision, path: $0.path + [item.id, "value"]) }
                            AnyView(GizmoDataView(value: item.value, type: item.type, reference: child, platform: platform, ui: ui))
                            if let child { GizmoReuseMenu(reference: child, type: item.type, platform: platform, ui: ui) }
                        }
                    }
                }
            case .annotations:
                VStack(alignment: .leading, spacing: 4) {
                    ForEach((try? value.decode([GizmoAnnotationV2].self)) ?? [], id: \.id) { annotation in
                        Text(annotation.label ?? annotation.kind).font(.system(size: 12))
                    }
                }
            case .record:
                VStack(alignment: .leading, spacing: 6) {
                    ForEach((value.objectValue ?? [:]).keys.sorted(), id: \.self) { key in
                        HStack(alignment: .top) {
                            Text(key).foregroundStyle(FlowTheme.inkTertiary).frame(width: 100, alignment: .leading)
                            Text(value[key]?.platformText ?? "").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.font(.system(size: 12))
                    }
                }
            case .number, .boolean:
                Text(value.platformText).font(.system(size: 18, weight: .medium)).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var table: some View {
        if let table = try? value.decode(GizmoTableValueV2.self) {
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        ForEach(table.columns, id: \.name) { column in
                            Text(column.label ?? column.name).font(.system(size: 11, weight: .semibold)).frame(width: 140, alignment: .leading)
                        }
                    }.padding(.vertical, 8)
                    Divider()
                    // The parent scrolls horizontally and the transcript owns
                    // vertical scrolling. Lazy vertical estimates here feed
                    // back into the outer lazy list when text wraps/resizes.
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(table.rows, id: \.id) { row in
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(table.columns, id: \.name) { column in
                                    Text(row.values[column.name]?.platformText ?? "").font(.system(size: 12)).textSelection(.enabled)
                                        .frame(width: 140, alignment: .leading).lineLimit(4)
                                }
                                if let reference {
                                    GizmoReuseMenu(reference: .init(id: reference.id, revision: reference.revision, path: reference.path + ["rows", row.id, "values"]),
                                                   type: .record, platform: platform, ui: ui)
                                }
                            }.padding(.vertical, 8)
                            Divider().opacity(0.5)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct GizmoFilePreview: View {
    let value: GizmoValueV2
    var showsImage: Bool
    @State private var image: NSImage?
    private var url: URL? { value["path"]?.stringValue.map { URL(fileURLWithPath: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image, showsImage {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if let url {
                HStack(spacing: 8) {
                    Image(systemName: showsImage ? "photo" : "doc")
                    Text(value["name"]?.stringValue ?? url.lastPathComponent).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(.plain)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }.buttonStyle(.plain).help("Reveal in Finder")
                }.font(.system(size: 11)).foregroundStyle(FlowTheme.inkSecondary)
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            }
        }
        .task(id: url) {
            if showsImage, let url { image = NSImage(contentsOf: url) }
        }
    }
}

/// Metadata follows the selected value. A row or gallery item must not be
/// offered to tools as though it were the entire table/collection.
enum GizmoSelectionMetadata {
    @MainActor static func resolve(_ reference: GizmoArtifactReferenceV2, store: GizmoArtifactStore) -> (type: GizmoDataTypeV2, multiple: Bool)? {
        guard let artifact = try? store.artifact(reference) else { return nil }
        if reference.path.isEmpty { return (artifact.type, artifact.multiple) }
        guard let value = try? store.value(reference) else { return nil }
        var current = artifact.value
        var kind = artifact.type
        var multiple = artifact.multiple
        var path = reference.path[...]
        while let head = path.first {
            if multiple, let values = current.arrayValue {
                guard let index = Int(head), values.indices.contains(index) else { return infer(value) }
                current = values[index]; multiple = false; path = path.dropFirst(); continue
            }
            if kind == .collection, let values = current.arrayValue,
               let item = values.first(where: { $0["id"]?.stringValue == head }) ?? Int(head).flatMap({ values.indices.contains($0) ? values[$0] : nil }),
               path.dropFirst().first == "value", let typeName = item["type"]?.stringValue, let type = GizmoDataTypeV2(rawValue: typeName), let child = item["value"] {
                current = child; kind = type; path = path.dropFirst(2); continue
            }
            if kind == .table, head == "rows", path.count >= 3, let table = try? current.decode(GizmoTableValueV2.self) {
                let parts = Array(path)
                guard let row = table.rows.first(where: { $0.id == parts[1] }) ?? Int(parts[1]).flatMap({ table.rows.indices.contains($0) ? table.rows[$0] : nil }), parts[2] == "values" else { return infer(value) }
                if parts.count == 3 { return (.record, false) }
                guard let column = table.columns.first(where: { $0.name == parts[3] }), let cell = row.values[column.name] else { return infer(value) }
                current = cell; kind = column.type; path = path.dropFirst(4); continue
            }
            return infer(value)
        }
        return (kind, multiple)
    }

    static func infer(_ value: GizmoValueV2) -> (type: GizmoDataTypeV2, multiple: Bool)? {
        switch value {
        case .string: return (.text, false)
        case .number: return (.number, false)
        case .bool: return (.boolean, false)
        case .object:
            if value["path"]?.stringValue != nil {
                let media = value["mediaType"]?.stringValue ?? ""
                return (media.hasPrefix("image/") ? .image : media.hasPrefix("audio/") ? .audio : media.hasPrefix("video/") ? .video : .file, false)
            }
            if (try? value.decode(GizmoTableValueV2.self)) != nil { return (.table, false) }
            return (.record, false)
        case .array(let values):
            if !values.isEmpty, (try? value.decode([GizmoCollectionItemV2].self)) != nil { return (.collection, false) }
            guard let first = values.first, let metadata = infer(first), !metadata.multiple,
                  values.allSatisfy({ infer($0)?.type == metadata.type && infer($0)?.multiple == false }) else { return nil }
            return (metadata.type, true)
        case .null: return nil
        }
    }
}

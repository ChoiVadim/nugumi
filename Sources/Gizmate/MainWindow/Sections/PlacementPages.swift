import AppKit
import SwiftUI

/// Ring and Edges: where each gizmo lives, written to `~/Gizmos/layout.json`,
/// the same file the person's agent edits. Both pages redraw on every change
/// to the folder, whoever made it.
struct RingPage: View {
    @ObservedObject private var library = WebGizmos.shared
    private static let positions = ["Right", "Bottom", "Top right", "Bottom right", "Bottom left", "Left", "Top", "Top left"]

    private var ringGizmos: [WebGizmo] {
        library.gizmos.values.filter(\.onRing).sorted { $0.name < $1.name }
    }

    private var slots: [WebGizmoLayout.RingEntry] {
        let ring = library.layout.ring
        return (0..<RingLayout.slotCount).map { $0 < ring.count ? ring[$0] : .empty }
    }

    var body: some View {
        let _ = library.revision
        DetailContainer("Ring", subtitle: "What opens under the pointer, over selected text or with the ring shortcut. A folder fans out more; “Everything else” is where a new ring gizmo lands.") {
            SubCard {
                VStack(spacing: 0) {
                    ForEach(0..<RingLayout.slotCount, id: \.self) { index in
                        if index > 0 { Divider().background(FlowTheme.hairline).padding(.vertical, 8) }
                        slotRow(index)
                    }
                }
            }
            OffList(library: library)
        }
    }

    @ViewBuilder
    private func slotRow(_ index: Int) -> some View {
        let entry = slots[index]
        HStack(alignment: .top, spacing: 12) {
            Text(Self.positions[index])
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkTertiary)
                .frame(width: 84, alignment: .leading)
            switch entry {
            case .empty:
                Text("Empty").font(.system(size: 13)).foregroundStyle(FlowTheme.inkTertiary)
            case .gizmo(let id):
                GizmoLabel(gizmo: library.gizmos[id], id: id)
            case .folder(let name, let icon, let items):
                FolderEditor(name: name, icon: icon, items: items, candidates: ringGizmos, library: library) { next in
                    set(index, next)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button("Empty") { set(index, .empty) }
                Button("Folder") { set(index, .folder(name: "Folder", icon: "folder", items: [])) }
                Divider()
                ForEach(ringGizmos, id: \.id) { gizmo in
                    Button(gizmo.name) { set(index, .gizmo(gizmo.id)) }
                }
            } label: {
                MenuFieldLabel(text: "Change")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func set(_ index: Int, _ entry: WebGizmoLayout.RingEntry) {
        var layout = library.layout
        var ring = slots
        ring[index] = entry
        layout.ring = ring
        // A gizmo placed again is no longer taken off.
        let placed = layout.ringIDs
        layout.off.removeAll { placed.contains($0) }
        library.updateLayout(layout)
    }
}

/// A folder in a ring slot: its name, its items in order, and what may join it.
private struct FolderEditor: View {
    let name: String
    let icon: String
    let items: [String]
    let candidates: [WebGizmo]
    let library: WebGizmos
    let onChange: (WebGizmoLayout.RingEntry) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(FlowTheme.inkSecondary)
                TextField("Folder", text: $draft, onCommit: {
                    onChange(.folder(name: draft.isEmpty ? name : draft, icon: icon, items: items))
                })
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: 160)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { position, id in
                HStack(spacing: 6) {
                    if id == "*" {
                        Text("Everything else").font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
                    } else {
                        GizmoLabel(gizmo: library.gizmos[id], id: id, small: true)
                    }
                    Button {
                        var next = items
                        next.remove(at: position)
                        onChange(.folder(name: name, icon: icon, items: next))
                    } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(FlowTheme.inkTertiary)
                }
            }
            Menu {
                if !items.contains("*") {
                    Button("Everything else") { onChange(.folder(name: name, icon: icon, items: items + ["*"])) }
                }
                ForEach(candidates.filter { !items.contains($0.id) }, id: \.id) { gizmo in
                    Button(gizmo.name) { onChange(.folder(name: name, icon: icon, items: items + [gizmo.id])) }
                }
            } label: {
                Text("Add").font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .onAppear { draft = name }
    }
}

struct EdgesPage: View {
    @ObservedObject private var library = WebGizmos.shared
    @ObservedObject private var dock = WebGizmos.shared.app?.dockStore ?? DockStore()

    var body: some View {
        let _ = library.revision
        DetailContainer("Edges", subtitle: "What waits on your screen borders. Move the pointer to an edge to see its tabs.") {
            ForEach([DockEdge.left, .right, .top], id: \.self) { edge in
                SubCard { edgeCard(edge) }
            }
            OffList(library: library)
        }
    }

    private func edgeIDs(_ edge: DockEdge) -> [String] {
        library.dockItems(on: edge).map { String($0.id.dropFirst("web.".count)) }
    }

    @ViewBuilder
    private func edgeCard(_ edge: DockEdge) -> some View {
        let ids = edgeIDs(edge)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(edge.displayName).font(.system(size: 15, weight: .semibold)).foregroundStyle(FlowTheme.ink)
                Spacer()
                Menu {
                    ForEach(library.gizmos.values.filter { $0.edge != nil && !ids.contains($0.id) }.sorted { $0.name < $1.name }, id: \.id) { gizmo in
                        Button(gizmo.name) { move(gizmo.id, to: edge, at: ids.count) }
                    }
                } label: { MenuFieldLabel(text: "Add") }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            if ids.isEmpty {
                Text("Nothing here.").font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary)
            }
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                HStack(spacing: 10) {
                    GizmoLabel(gizmo: library.gizmos[id], id: id)
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { dock.dismissal(of: WebGizmos.dockID(id), on: edge) },
                        set: { dock.setDismissal($0, of: WebGizmos.dockID(id), on: edge) }
                    )) {
                        ForEach(DockDismissal.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Menu {
                        if index > 0 { Button("Move up") { move(id, to: edge, at: index - 1) } }
                        if index < ids.count - 1 { Button("Move down") { move(id, to: edge, at: index + 1) } }
                        ForEach([DockEdge.left, .right, .top].filter { $0 != edge }, id: \.self) { other in
                            Button("Move to \(other.displayName)") { move(id, to: other, at: edgeIDs(other).count) }
                        }
                        Divider()
                        Button("Take off the edges") { takeOff(id) }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
    }

    /// Writes all three edges out in full, so the order on screen is the order on disk.
    private func move(_ id: String, to edge: DockEdge, at index: Int) {
        var layout = library.layout
        for each in [DockEdge.left, .right, .top] {
            layout.setIDs(edgeIDs(each).filter { $0 != id }, on: each)
        }
        var target = layout.ids(on: edge)
        target.insert(id, at: min(max(index, 0), target.count))
        layout.setIDs(target, on: edge)
        layout.off.removeAll { $0 == id }
        library.updateLayout(layout)
    }

    private func takeOff(_ id: String) {
        var layout = library.layout
        for each in [DockEdge.left, .right, .top] {
            layout.setIDs(edgeIDs(each).filter { $0 != id }, on: each)
        }
        if !layout.off.contains(id) { layout.off.append(id) }
        library.updateLayout(layout)
    }
}

/// Gizmos taken off the ring and the edges: still in ~/Gizmos, reachable by a key or by putting them back.
private struct OffList: View {
    @ObservedObject var library: WebGizmos

    var body: some View {
        if !library.layout.off.isEmpty {
            SubCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Taken off").font(.system(size: 15, weight: .semibold)).foregroundStyle(FlowTheme.ink)
                    ForEach(library.layout.off, id: \.self) { id in
                        HStack {
                            GizmoLabel(gizmo: library.gizmos[id], id: id)
                            Spacer()
                            SecondaryButton(title: "Put back") {
                                var layout = library.layout
                                layout.off.removeAll { $0 == id }
                                library.updateLayout(layout)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A gizmo's icon and name, or its folder name when it no longer loads.
private struct GizmoLabel: View {
    let gizmo: WebGizmo?
    let id: String
    var small = false

    var body: some View {
        HStack(spacing: 8) {
            if let gizmo {
                Image(nsImage: gizmo.icon.image(pointSize: small ? 12 : 14, weight: .medium))
                    .renderingMode(gizmo.icon.isTemplate ? .template : .original)
                    .foregroundStyle(FlowTheme.inkSecondary)
                Text(gizmo.name).font(.system(size: small ? 12 : 13)).foregroundStyle(FlowTheme.ink)
            } else {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(FlowTheme.inkTertiary)
                Text("\(id) (not loaded)").font(.system(size: small ? 12 : 13)).foregroundStyle(FlowTheme.inkTertiary)
            }
        }
    }
}

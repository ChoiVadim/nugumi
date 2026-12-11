import SwiftUI

/// Every gizmo in ~/Gizmos as a gallery: what each one looks like (its own
/// `.gizmate/preview.png`), where it lives, and, on a click, everything that
/// can be done with it. The one place a background gizmo can be seen and
/// turned on. Writes `~/Gizmos/layout.json`, as Ring and Edges do.
///
/// A gallery and not a list (Vadim, 2026-12-09): 53 tall rows of a name and a
/// switch showed seven tools a screen, all alike, with nothing to do but a
/// switch whose state the graphite accent hid. Every gizmo already draws its
/// own picture, so the page shows it.
struct ToolsPage: View {
    @ObservedObject private var library = WebGizmos.shared
    @EnvironmentObject private var bridge: GizmateSettingsBridge
    @State private var kind: Kind = .all
    @State private var query = ""
    @State private var opened: WebGizmo?

    /// What a tool is, by where it can live. A gizmo with two places is under
    /// both (Note is a ring button and an edge tab). A new kind of place is a
    /// new case here, and the page shows it.
    enum Kind: String, CaseIterable {
        case all = "All", ring = "Ring", edges = "Edges", background = "Background"

        func holds(_ gizmo: WebGizmo) -> Bool {
            switch self {
            case .all: return true
            case .ring: return gizmo.onRing
            case .edges: return gizmo.edge != nil
            case .background: return gizmo.places.contains(.background)
            }
        }
    }

    private var shown: [WebGizmo] {
        let words = query.trimmingCharacters(in: .whitespaces)
        return library.gizmos.values
            .filter { kind.holds($0) && (words.isEmpty || $0.name.localizedCaseInsensitiveContains(words) || $0.id.localizedCaseInsensitiveContains(words)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let _ = library.revision
        let gizmos = shown
        let builtIn = Self.builtInIDs
        let yours = gizmos.filter { !builtIn.contains($0.id) }
        let shipped = gizmos.filter { builtIn.contains($0.id) }
        DetailContainer(
            "Tools",
            subtitle: "Everything your agent made, and the ones Gizmate ships.",
            accessory: SecondaryButton(title: "Show in Finder") { NSWorkspace.shared.open(library.root) }
        ) {
            HStack(spacing: 12) {
                SearchField(text: $query)
                PillPicker(options: Kind.allCases, selection: $kind) { $0.rawValue }
            }
            if gizmos.isEmpty {
                Text(query.isEmpty ? "No tools of this kind yet. Ask your agent on Home for one." : "No tool matches “\(query)”.")
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .padding(.top, 8)
            }
            if !yours.isEmpty { section("Made by your agent", yours) }
            if !shipped.isEmpty { section("Built in", shipped) }
        }
        .sheet(item: $opened) { gizmo in
            ToolSheet(id: gizmo.id) { opened = nil }
                .environmentObject(bridge)
        }
    }

    private func section(_ title: String, _ gizmos: [WebGizmo]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(title) · \(gizmos.count)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FlowTheme.inkSecondary)
            // A plain grid, not a lazy one: 53 cards are cheap, and LazyVGrid's
            // estimated row heights opened the page scrolled halfway down.
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(Array(stride(from: 0, to: gizmos.count, by: Self.columns)), id: \.self) { start in
                    GridRow {
                        ForEach(start..<start + Self.columns, id: \.self) { index in
                            if index < gizmos.count {
                                let gizmo = gizmos[index]
                                ToolCard(gizmo: gizmo, places: library.places(of: gizmo), on: library.isOn(gizmo)) { opened = gizmo }
                            } else {
                                Color.clear.frame(height: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    private static let columns = 3

    /// The shipped tools, by folder name: everything else in ~/Gizmos is the agent's.
    static let builtInIDs: Set<String> = {
        guard let bundled = WebGizmoLibrary.bundled,
              let names = try? FileManager.default.contentsOfDirectory(atPath: bundled.path) else { return [] }
        return Set(names.filter { !$0.hasPrefix(".") && !$0.contains(".") })
    }()
}

extension WebGizmo: Identifiable {}

extension WebGizmos {
    /// On means the gizmo's own `place` may put it somewhere; off takes it off
    /// the ring and every edge. A gizmo an edge names is on whatever `off` says.
    func isOn(_ gizmo: WebGizmo) -> Bool {
        !layout.off.contains(gizmo.id) || !places(of: gizmo).isEmpty
    }

    func setOn(_ gizmo: WebGizmo, _ value: Bool) {
        var layout = self.layout
        // Edges written out first, as Ring does: a default placement becomes a named one.
        for edge in DockEdge.allCases { layout.setIDs(edgeIDs(edge), on: edge) }
        layout.setOn(gizmo.id, value, slotCount: RingLayout.slotCount)
        // A tool just switched on is the one wanted on the ring. When the folder holding "*" is full it would
        // wait off the ring with nothing said, so it is named in that folder, before "*": named ones take room first.
        if value, gizmo.onRing, !layout.ringIDs.contains(gizmo.id),
           let slot = layout.ring.firstIndex(where: { if case .folder(_, _, let items) = $0 { return items.contains("*") }; return false }),
           case .folder(let name, let icon, let items) = layout.ring[slot] {
            let ring = gizmos.values.filter(\.onRing).sorted { $0.name < $1.name }
            let unnamed = ring.filter { !layout.ringIDs.contains($0.id) && !layout.off.contains($0.id) }.map(\.id)
            let shown = WebGizmos.fan(items, unnamed: unnamed, known: Set(ring.map(\.id)), capacity: RadialMenuLayoutPolicy.fanCapacity)
            if !shown.contains(gizmo.id), let star = items.firstIndex(of: "*") {
                var named = items
                named.insert(gizmo.id, at: star)
                layout.ring[slot] = .folder(name: name, icon: icon, items: named)
            }
        }
        updateLayout(layout)
    }
}

// MARK: - Card

private struct ToolCard: View {
    let gizmo: WebGizmo
    let places: [String]
    let on: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                ToolPreview(gizmo: gizmo)
                    .frame(height: 118)
                    .frame(maxWidth: .infinity)
                    .opacity(on ? 1 : 0.4)
                HStack(spacing: 8) {
                    ToolIcon(gizmo: gizmo, size: 15)
                        .foregroundStyle(on ? FlowTheme.ink : FlowTheme.inkTertiary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(gizmo.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(on ? FlowTheme.ink : FlowTheme.inkSecondary)
                            .lineLimit(1)
                        Text(on ? (places.isEmpty ? "Not placed" : places.joined(separator: " · ")) : "Off")
                            .font(.system(size: 11))
                            .foregroundStyle(FlowTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? FlowTheme.raised : FlowTheme.card))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(gizmo.name)
    }
}

/// A gizmo's own picture of itself, or its icon when it has none yet.
private struct ToolPreview: View {
    let gizmo: WebGizmo

    var body: some View {
        ZStack {
            FlowTheme.recess
            if let image = PreviewCache.image(for: gizmo) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            } else {
                ToolIcon(gizmo: gizmo, size: 28).foregroundStyle(FlowTheme.inkTertiary)
            }
        }
    }
}

private struct ToolIcon: View {
    let gizmo: WebGizmo
    let size: CGFloat

    var body: some View {
        Image(nsImage: gizmo.icon.image(pointSize: size))
            .renderingMode(gizmo.icon.isTemplate ? .template : .original)
            .frame(width: size + 4, height: size + 4)
    }
}

/// Previews are rewritten on every save; one is read again only when its file changed.
@MainActor
private enum PreviewCache {
    private static var images: [URL: (Date, NSImage?)] = [:]

    static func image(for gizmo: WebGizmo) -> NSImage? {
        let url = gizmo.folder.appending(path: ".gizmate/preview.png")
        guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        else { return nil }
        if let (cached, image) = images[url], cached == date { return image }
        guard let image = NSImage(contentsOf: url) else { return nil }
        // A page that draws nothing at rest (a ring tool before it runs) previews
        // as one flat colour; its icon says more than an empty rectangle.
        let shown = isFlat(image) ? nil : image
        images[url] = (date, shown)
        return shown
    }

    /// Whether every pixel of a 24×24 reduction is within a few levels of the first.
    static func isFlat(_ image: NSImage) -> Bool {
        let side = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return false }
        let first = (Int(data[0]), Int(data[1]), Int(data[2]))
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            if abs(Int(data[i]) - first.0) > 6 || abs(Int(data[i + 1]) - first.1) > 6 || abs(Int(data[i + 2]) - first.2) > 6 { return false }
        }
        return true
    }
}

private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(FlowTheme.inkTertiary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(FlowTheme.inkTertiary)
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(maxWidth: 260)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(FlowTheme.card))
    }
}

// MARK: - Sheet

/// One tool: its picture, where it lives, its switch and key, and what can be
/// done with it. Read by id from the library, so a save or a layout change
/// shows here at once.
private struct ToolSheet: View {
    let id: String
    let close: () -> Void
    @ObservedObject private var library = WebGizmos.shared
    @EnvironmentObject private var bridge: GizmateSettingsBridge

    var body: some View {
        let _ = library.revision
        if let gizmo = library.gizmos[id] {
            content(gizmo)
        } else {
            // Deleted while open.
            Color.clear.frame(width: 1, height: 1).onAppear(perform: close)
        }
    }

    private func content(_ gizmo: WebGizmo) -> some View {
        let on = library.isOn(gizmo)
        let places = library.places(of: gizmo)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ToolIcon(gizmo: gizmo, size: 20).foregroundStyle(FlowTheme.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(gizmo.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(FlowTheme.ink)
                    Text("~/Gizmos/\(gizmo.id)").font(.system(size: 11)).foregroundStyle(FlowTheme.inkSecondary)
                }
                Spacer()
                // Seen, and Esc on it: the hidden zero-size Esc button alone left the sheet with no way out.
                RowIconButton(symbol: "xmark", action: close)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }
            ToolPreview(gizmo: gizmo)
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            SubCard {
                VStack(spacing: 12) {
                    SettingRow(on ? "On" : "Off", subtitle: on
                               ? (places.isEmpty ? "Not placed anywhere yet" : places.joined(separator: " · "))
                               : "Not on the ring or an edge, and not running. It stays in ~/Gizmos.") {
                        Toggle("", isOn: Binding(get: { on }, set: { switchOn(gizmo, $0) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    Divider()
                    SettingRow("Shortcut") {
                        HStack(spacing: 8) {
                            if let key = bridge.settings.gizmoShortcuts[gizmo.id] {
                                KeyCap(text: key.displayString)
                                SecondaryButton(title: "Clear") { bridge.perform(.clearGizmoShortcut(gizmo.id)) }
                            }
                            SecondaryButton(title: bridge.settings.gizmoShortcuts[gizmo.id] == nil ? "Set" : "Change") {
                                bridge.perform(.recordGizmoShortcut(gizmo.id))
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                SecondaryButton(title: "Delete", destructive: true) { delete(gizmo) }
                Spacer()
                SecondaryButton(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([gizmo.folder]) }
                SecondaryButton(title: "Edit with Agent") { edit(gizmo) }
                Button(action: { open(gizmo) }) { Text("Open").frame(minWidth: 56) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canOpen(gizmo))
                    .help(canOpen(gizmo) ? "Open it now" : "It lives on the desktop or in the background, with no window to open")
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    /// A tool that calls treg or Composio asks for the person's key before it goes on; cancelled, it stays off.
    private func switchOn(_ gizmo: WebGizmo, _ value: Bool) {
        let missing = gizmo.needs.compactMap(MCPPreset.named).filter { MCPConnection.all()[$0.name]?.auth == nil }
        guard value, !missing.isEmpty else { return library.setOn(gizmo, value) }
        Task { @MainActor in
            for preset in missing { guard await preset.askForKey() else { return } }
            library.setOn(gizmo, true)
        }
    }

    private func canOpen(_ gizmo: WebGizmo) -> Bool { gizmo.onRing || gizmo.edge != nil }

    private func open(_ gizmo: WebGizmo) {
        close()
        if gizmo.onRing { library.press(gizmo) } else { _ = library.show(gizmo) }
    }

    /// Home, with a request about this gizmo in the composer for the person to finish.
    private func edit(_ gizmo: WebGizmo) {
        close()
        AgentChat.shared.draftRequest = "Change the \(gizmo.name) gizmo (~/Gizmos/\(gizmo.id)): "
        bridge.section = .home
    }

    private func delete(_ gizmo: WebGizmo) {
        let alert = NSAlert()
        alert.messageText = "Delete \(gizmo.name)?"
        alert.informativeText = Self.builtInNote(gizmo)
            + "Its folder goes to the Trash, so it can be put back from there."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: gizmo.folder, resultingItemURL: nil)
            close()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private static func builtInNote(_ gizmo: WebGizmo) -> String {
        ToolsPage.builtInIDs.contains(gizmo.id) ? "Gizmate does not bring a deleted built-in tool back. " : ""
    }
}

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
            .filter { kind.holds($0) && (words.isEmpty || [$0.name, $0.id, $0.summary].contains { $0.localizedCaseInsensitiveContains(words) }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let _ = library.revision
        let gizmos = shown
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
            // One grid by name: whether Gizmate shipped a tool or the agent made it changes nothing
            // about using it (Vadim, 2026-12-15), and a shipped one is the person's to edit too.
            grid(gizmos)
        }
        .sheet(item: $opened) { gizmo in
            ToolSheet(id: gizmo.id) { opened = nil }
                .environmentObject(bridge)
        }
    }

    private func grid(_ gizmos: [WebGizmo]) -> some View {
        // A plain grid, not a lazy one: 53 cards are cheap, and LazyVGrid's
        // estimated row heights opened the page scrolled halfway down.
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            ForEach(Array(stride(from: 0, to: gizmos.count, by: Self.columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<start + Self.columns, id: \.self) { index in
                        if index < gizmos.count {
                            let gizmo = gizmos[index]
                            // Its identity is the gizmo's, not the cell's: by position, a filter left each
                            // card showing the picture of whatever tool had been in that cell before.
                            ToolCard(gizmo: gizmo, places: library.places(of: gizmo), on: library.isOn(gizmo)) { opened = gizmo }
                                .id(gizmo.id)
                        } else {
                            Color.clear.frame(height: 1)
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
                    Text(gizmo.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(on ? FlowTheme.ink : FlowTheme.inkSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(on ? (places.isEmpty ? "Not placed" : places.joined(separator: " · ")) : "Off")
                        .font(.system(size: 11))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.top, 9)
                // Two lines kept for every card, so a row's cards end level.
                Text(gizmo.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
            }
            // As tall as the row: a card with no description still ends level with the others.
            .frame(maxHeight: .infinity, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? FlowTheme.raised : FlowTheme.card))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(gizmo.summary.isEmpty ? gizmo.name : gizmo.summary)
    }
}

/// A gizmo's own picture of itself, or its icon when it has none yet.
/// Read and scaled off the main thread: opening the page decoded a hundred
/// full-size PNGs on it, and kept every one.
private struct ToolPreview: View {
    let gizmo: WebGizmo
    /// The most pixels it is shown at: a card's, or the sheet's larger one.
    var pixels = CGSize(width: 560, height: 240)
    @ObservedObject private var library = WebGizmos.shared
    @State private var image: NSImage?

    init(gizmo: WebGizmo, pixels: CGSize = CGSize(width: 560, height: 240)) {
        self.gizmo = gizmo
        self.pixels = pixels
        _image = State(initialValue: PreviewCache.last(gizmo, pixels))
    }

    var body: some View {
        ZStack {
            FlowTheme.recess
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            } else {
                ToolIcon(gizmo: gizmo, size: 28).foregroundStyle(FlowTheme.inkTertiary)
            }
        }
        // On appear and on each reload: a save draws a new picture.
        .task(id: "\(gizmo.id)#\(library.revision)") { image = await PreviewCache.image(for: gizmo, pixels) }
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
enum PreviewCache {
    private static var images: [String: (date: Date, image: NSImage?)] = [:]

    private static func key(_ gizmo: WebGizmo, _ pixels: CGSize) -> String { "\(gizmo.id)@\(Int(pixels.height))" }

    /// What was last read, without touching the disk: a card shows it at once.
    static func last(_ gizmo: WebGizmo, _ pixels: CGSize) -> NSImage? { images[key(gizmo, pixels)]?.image }

    static func image(for gizmo: WebGizmo, _ pixels: CGSize) async -> NSImage? {
        let key = key(gizmo, pixels)
        let url = gizmo.folder.appending(path: ".gizmate/preview.png")
        let known = images[key]?.date
        let read = await Task.detached(priority: .userInitiated) { () -> Read in
            guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return .missing }
            if date == known { return .unchanged }
            // A page that draws nothing at rest (a ring tool before it runs) previews
            // as one flat colour; its icon says more than an empty rectangle.
            return .read(date, thumbnail(url, fitting: pixels).flatMap { isFlat($0) ? nil : $0 })
        }.value
        switch read {
        case .missing: images[key] = nil
        case .unchanged: break
        case .read(let date, let picture): images[key] = (date, picture.map { NSImage(cgImage: $0, size: .zero) })
        }
        return images[key]?.image
    }

    private enum Read: @unchecked Sendable { case missing, unchanged, read(Date, CGImage?) }

    /// Decoded straight at the size it is shown, not at the page's full Retina size.
    nonisolated static func thumbnail(_ url: URL, fitting box: CGSize) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat, let height = info[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return nil }
        let scale = min(1, box.width / width, box.height / height)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(1, Int(max(width, height) * scale)),
                                        kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Whether every pixel of a 24×24 reduction is within a few levels of the first.
    nonisolated static func isFlat(_ image: CGImage) -> Bool {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        let first = (Int(pixels[0]), Int(pixels[1]), Int(pixels[2]))
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            if abs(Int(pixels[i]) - first.0) > 6 || abs(Int(pixels[i + 1]) - first.1) > 6 || abs(Int(pixels[i + 2]) - first.2) > 6 { return false }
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
            if !gizmo.summary.isEmpty {
                Text(gizmo.summary)
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ToolPreview(gizmo: gizmo, pixels: CGSize(width: 1200, height: 440))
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

import Combine
import Foundation

/// The folders the built-in folder hub offers, and which one it last showed.
///
/// No `onChange` callback the way `DockStore` carries one: `DockStore`'s
/// consumers are `EdgeDockController`s, plain `NSView` code outside SwiftUI's
/// observation tree, so they need an explicit hook to know when to rebuild.
/// `FolderHubView` is a SwiftUI view holding this store as `@ObservedObject`,
/// so `@Published folders` already redraws it on its own — a second callback
/// here would have no caller.
@MainActor
final class FolderHubStore: ObservableObject {
    @Published private(set) var folders: [URL]

    static let defaultsKey = "com.gizmate.app.folderHub.v1"
    static let lastShownKey = "com.gizmate.app.folderHub.lastShown.v1"

    private let defaults: UserDefaults
    private let rowLoader: @Sendable (URL) async -> [SurfaceRow]
    private var rowSnapshots: [String: [SurfaceRow]] = [:]
    private var rowRequests: [String: UUID] = [:]
    private var snapshotOrder: [String] = []

    /// Read-only snapshots keep a hover from waiting for the filesystem. The
    /// visible view refreshes after appearing; hidden hubs do no polling.
    func cachedRows(in folder: URL) -> [SurfaceRow] {
        rowSnapshots[folder.path] ?? []
    }

    /// A watch event can overtake an earlier refresh. Only the newest request
    /// for this folder may update its snapshot or the view awaiting it.
    func refreshRows(in folder: URL) async -> [SurfaceRow]? {
        let request = UUID()
        rowRequests[folder.path] = request
        let fresh = await rowLoader(folder)
        guard rowRequests[folder.path] == request else { return nil }
        rowRequests.removeValue(forKey: folder.path)
        rowSnapshots[folder.path] = fresh
        snapshotOrder.removeAll { $0 == folder.path }
        snapshotOrder.append(folder.path)
        // Browsing descendants must not retain every directory ever visited.
        // Twelve recent listings are at most 960 lightweight rows.
        while snapshotOrder.count > 12 {
            rowSnapshots.removeValue(forKey: snapshotOrder.removeFirst())
        }
        return fresh
    }

    /// The chip the hub last showed, so the next open lands where the last one
    /// left off rather than on the first folder every time. Resolved through
    /// `folders` on every read: a folder removed since it was shown falls
    /// through to the first one, and nothing has to remember to clear the key.
    var lastShown: URL? {
        get {
            let path = defaults.string(forKey: Self.lastShownKey)
            return folders.first { $0.path == path } ?? folders.first
        }
        set { defaults.set(newValue?.path, forKey: Self.lastShownKey) }
    }

    /// Injectable so tests run against a scratch suite rather than the user's
    /// real folder list — the pattern `DockStore` already uses.
    init(
        defaults: UserDefaults = .standard,
        rowLoader: @escaping @Sendable (URL) async -> [SurfaceRow] = { folder in
            await Task.detached(priority: .userInitiated) {
                FolderHubRows.rows(in: folder, limit: FolderHubRows.defaultLimit)
            }.value
        }
    ) {
        self.defaults = defaults
        self.rowLoader = rowLoader
        folders = Self.load(from: defaults)
    }

    /// No-op on a folder already offered. Compared by `.path` rather than
    /// `URL` equality: a directory URL's string form gains or loses a
    /// trailing slash depending on how it was minted — `NSOpenPanel` versus
    /// `FileManager.urls(for:in:)` versus reloading a saved path — and `.path`
    /// is the one representation that reads the same regardless.
    func add(_ url: URL) {
        guard !folders.contains(where: { $0.path == url.path }) else { return }
        folders.append(url)
        save()
    }

    /// Removing the last folder leaves the list empty rather than reviving
    /// the Downloads default — the user just said no to that folder, and
    /// bringing a default back the moment the list goes empty would make
    /// "remove" feel like it silently failed.
    func remove(_ url: URL) {
        folders.removeAll { $0.path == url.path }
        // Invalidate pending answers too, so removing a folder cannot refill
        // its snapshot after it has gone away.
        let knownPaths = Set(rowRequests.keys).union(rowSnapshots.keys)
        for path in knownPaths where path == url.path || path.hasPrefix(url.path + "/") {
            rowRequests.removeValue(forKey: path)
            rowSnapshots.removeValue(forKey: path)
            snapshotOrder.removeAll { $0 == path }
        }
        save()
    }

    // MARK: - Persistence

    /// `array(forKey:)` returning nil means "never saved" — the one case that
    /// falls back to Downloads. Once anything has been saved, even `[]`, that
    /// array is the answer, or the fallback would reappear on every launch
    /// after the user removed their last folder.
    private static func load(from defaults: UserDefaults) -> [URL] {
        let raw: [URL]
        if let paths = defaults.array(forKey: defaultsKey) as? [String] {
            raw = paths.map(URL.init(fileURLWithPath:))
        } else {
            raw = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
        }
        // Lenient: a folder deleted, unmounted, or permission-revoked since it
        // was added is dropped quietly rather than kept as a chip that opens
        // nothing.
        return raw.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func save() {
        defaults.set(folders.map(\.path), forKey: Self.defaultsKey)
    }
}

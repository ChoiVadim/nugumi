import XCTest
@testable import Gizmate

/// The store's job is "which folders, remembered across launches, without
/// ever silently reviving a default the user removed" — so that is what is
/// worth pinning: the Downloads default, the add/remove round trip, and that
/// an explicitly-emptied list stays empty rather than snapping back.
final class FolderHubStoreTests: XCTestCase {

    @MainActor
    private func store() -> (UserDefaults, () -> Void) {
        let suiteName = "FolderHubStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderHubStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    func testFreshStoreDefaultsToDownloads() {
        let (defaults, cleanup) = store()
        defer { cleanup() }

        let expected = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).map(\.path)
        let sut = FolderHubStore(defaults: defaults)

        XCTAssertEqual(sut.folders.map(\.path), expected)
    }

    @MainActor
    func testAddPersistsAcrossReload() throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        // Start from "already saved, empty" so the Downloads default doesn't
        // leak into what this test is actually checking.
        defaults.set([String](), forKey: FolderHubStore.defaultsKey)
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sut = FolderHubStore(defaults: defaults)
        sut.add(dir)
        let reloaded = FolderHubStore(defaults: defaults)

        XCTAssertEqual(reloaded.folders.map(\.path), [dir.path])
    }

    @MainActor
    func testRemovingLastFolderStaysEmptyAcrossReload() throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        defaults.set([dir.path], forKey: FolderHubStore.defaultsKey)

        let sut = FolderHubStore(defaults: defaults)
        XCTAssertEqual(sut.folders.map(\.path), [dir.path])
        sut.remove(dir)
        XCTAssertTrue(sut.folders.isEmpty)

        let reloaded = FolderHubStore(defaults: defaults)
        XCTAssertTrue(
            reloaded.folders.isEmpty,
            "removing the user's last folder must not fall back to the Downloads default"
        )
    }

    @MainActor
    func testAddIgnoresATrailingSlashDuplicate() throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        defaults.set([String](), forKey: FolderHubStore.defaultsKey)
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sut = FolderHubStore(defaults: defaults)
        sut.add(dir)
        sut.add(URL(fileURLWithPath: dir.path + "/"))

        XCTAssertEqual(sut.folders.count, 1, "the same directory named two ways is still one folder")
    }

    @MainActor
    func testAddingAnAlreadyOfferedFolderDoesNothing() throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        defaults.set([String](), forKey: FolderHubStore.defaultsKey)
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sut = FolderHubStore(defaults: defaults)
        sut.add(dir)
        sut.add(dir)

        XCTAssertEqual(sut.folders.count, 1)
    }

    @MainActor
    func testLastShownSurvivesReloadAndFallsBackWhenRemoved() throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let first = try makeTempDir()
        let second = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        defaults.set([first.path, second.path], forKey: FolderHubStore.defaultsKey)

        let sut = FolderHubStore(defaults: defaults)
        XCTAssertEqual(sut.lastShown?.path, first.path, "never shown anything: the first folder")

        sut.lastShown = second
        XCTAssertEqual(
            FolderHubStore(defaults: defaults).lastShown?.path, second.path,
            "the next open lands on the chip the last one ended on"
        )

        sut.remove(second)
        XCTAssertEqual(
            sut.lastShown?.path, first.path,
            "a removed folder is not something the hub can reopen on"
        )
    }

    @MainActor
    func testLoadDropsAPathThatNoLongerExists() {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let missing = "/private/tmp/FolderHubStoreTests-missing-\(UUID().uuidString)"
        defaults.set([missing], forKey: FolderHubStore.defaultsKey)

        let sut = FolderHubStore(defaults: defaults)

        XCTAssertTrue(sut.folders.isEmpty)
    }
    @MainActor
    func testSnapshotsStayAvailableUntilRefreshAndRemainFolderSpecific() async throws {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let first = try makeTempDir()
        let second = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let old = first.appendingPathComponent("old.txt")
        try Data().write(to: old)
        try Data().write(to: second.appendingPathComponent("other.txt"))
        let sut = FolderHubStore(defaults: defaults)
        XCTAssertTrue(sut.cachedRows(in: first).isEmpty)
        _ = await sut.refreshRows(in: first)
        _ = await sut.refreshRows(in: second)
        try FileManager.default.removeItem(at: old)
        try Data().write(to: first.appendingPathComponent("new.txt"))
        XCTAssertEqual(sut.cachedRows(in: first).map { $0.values["name"] }, ["old.txt"])
        _ = await sut.refreshRows(in: first)
        XCTAssertEqual(sut.cachedRows(in: first).map { $0.values["name"] }, ["new.txt"])
        XCTAssertEqual(sut.cachedRows(in: second).map { $0.values["name"] }, ["other.txt"])
    }

    @MainActor
    func testBrowsingManyFoldersEvictsOlderSnapshots() async {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let sut = FolderHubStore(defaults: defaults, rowLoader: {
            [SurfaceRow(id: $0.path, values: [:])]
        })
        let folders = (0..<24).map { URL(fileURLWithPath: "/tmp/cache-folder-\($0)") }
        for folder in folders { _ = await sut.refreshRows(in: folder) }
        XCTAssertTrue(sut.cachedRows(in: folders[0]).isEmpty)
        XCTAssertEqual(sut.cachedRows(in: folders[23]).map(\.id), [folders[23].path])
    }

    @MainActor
    func testRemovingFolderInvalidatesPendingRefresh() async {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let loader = ControlledFolderRows()
        let sut = FolderHubStore(defaults: defaults, rowLoader: { await loader.load($0) })
        let folder = URL(fileURLWithPath: "/tmp/removed-root")
        let child = folder.appendingPathComponent("child")
        let refresh = Task { await sut.refreshRows(in: child) }
        await loader.waitForRequests(1)
        sut.remove(folder)
        loader.complete(0, rows: [SurfaceRow(id: "removed", values: [:])])
        let result = await refresh.value
        XCTAssertNil(result)
        XCTAssertTrue(sut.cachedRows(in: child).isEmpty)
    }

    @MainActor
    func testOlderRefreshCannotOverwriteNewerSnapshot() async {
        let (defaults, cleanup) = store()
        defer { cleanup() }
        let loader = ControlledFolderRows()
        let sut = FolderHubStore(defaults: defaults, rowLoader: { await loader.load($0) })
        let folder = URL(fileURLWithPath: "/tmp/refresh-order")
        let older = Task { await sut.refreshRows(in: folder) }
        await loader.waitForRequests(1)
        let newer = Task { await sut.refreshRows(in: folder) }
        await loader.waitForRequests(2)
        loader.complete(1, rows: [SurfaceRow(id: "new", values: [:])])
        _ = await newer.value
        loader.complete(0, rows: [SurfaceRow(id: "old", values: [:])])
        let stale = await older.value
        XCTAssertNil(stale)
        XCTAssertEqual(sut.cachedRows(in: folder).map(\.id), ["new"])
    }

}


@MainActor
private final class ControlledFolderRows {
    private var pending: [CheckedContinuation<[SurfaceRow], Never>] = []
    private var waiting: (Int, CheckedContinuation<Void, Never>)?

    func load(_ folder: URL) async -> [SurfaceRow] {
        await withCheckedContinuation { continuation in
            pending.append(continuation)
            if let (count, waiter) = waiting, pending.count >= count {
                waiting = nil
                waiter.resume()
            }
        }
    }

    func waitForRequests(_ count: Int) async {
        if pending.count >= count { return }
        await withCheckedContinuation { waiting = (count, $0) }
    }

    func complete(_ index: Int, rows: [SurfaceRow]) {
        pending[index].resume(returning: rows)
    }
}

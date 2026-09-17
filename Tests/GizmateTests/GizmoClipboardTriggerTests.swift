import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3, request 7: "everything I copy today" was built as a
/// two-second poller that missed copies and stopped when the edge collapsed.
/// A copy is now an event a placed resident reacts to, shown or not.
@MainActor
final class GizmoClipboardTriggerTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-clipboard-\(UUID().uuidString)"))
    }

    /// A "copied today" resident: python, one state object, `capture` on
    /// every clipboard change.
    private func resident(id: String = "user.copied") -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Copied today", origin: .user, experience: .app,
              operations: [.init(id: "capture", inputs: [], outputs: [], execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onClipboardChange: "capture"),
              state: .init(defaultValue: .object(["count": .number(0)])))
    }

    func testAPlacedResidentRunsOnAProgrammaticPasteboardWriteAndAnUnplacedOneDoesNot() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(resident(), files: ["main.py": Data("print('captures')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        // Approved once already; a run nobody is watching never asks.
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a background run must not raise a card"); return false }
        var operations: [String] = []
        platform.pythonExecutor = { context in
            operations.append(context.operation.id)
            let count = (context.state?.value["count"]?.numberValue ?? 0) + 1
            return .init(outputs: [:], state: .object(["count": .number(count)]))
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-trigger-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        var placed = true
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in placed }

        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, ["user.copied"])
        XCTAssertTrue(watcher.isWatching)

        pasteboard.clearContents()
        pasteboard.setString("hunter2", forType: .string)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.copied")
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(1) }
        XCTAssertEqual(operations, ["capture"])
        XCTAssertEqual(try platform.states.state(instanceID: instance).revision, 1, "the instance the edge and state_read show")

        // A second copy is a second run, on the state the first one left.
        pasteboard.clearContents()
        pasteboard.setString("correct horse", forType: .string)
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(2) }
        XCTAssertEqual(operations, ["capture", "capture"])

        // Unplaced: nobody listens, and nothing reads the pasteboard any more.
        placed = false
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        XCTAssertFalse(watcher.isWatching)
    }

    /// tester1 round 8 N1: a watcher that kept only URLs still left every
    /// copy on disk, in its run records, and showed the last one back in its
    /// window. An input without retain is gone once the run ends.
    func testACopyAWatcherDoesNotKeepIsNowhereUnderTheDataRootAfterItsRun() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var watcher = resident(id: "user.urls")
        watcher.name = "URL titles (passwords you copy pass through it)"
        watcher.operations = [.init(id: "capture", inputs: [.init(name: "text", type: .text), .init(name: "changeCount", type: .number)],
                                    outputs: [], execution: .init(runtime: .python, entry: "main.py"))]
        let draft = try platform.packages.stage(watcher, files: ["main.py": Data("print('keeps urls only')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        var seen: [String] = []
        platform.pythonExecutor = { context in
            seen.append(context.inputs["text"]?.stringValue ?? "")
            return .init(outputs: [:], state: .object(["count": .number(Double(seen.count))]))
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-private-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let clipboard = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: clipboard) { _ in true }
        trigger.refresh()

        let secret = "hunter2-\(UUID().uuidString)"
        pasteboard.clearContents()
        pasteboard.setString(secret, forType: .string)
        try await waitUntil { platform.runs.runs.contains { $0.status == .succeeded } }
        XCTAssertEqual(seen, [secret], "the script was given the copy")

        var holders: [String] = []
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = files?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: url) else { continue }
            if data.range(of: Data(secret.utf8)) != nil { holders.append(url.path.replacingOccurrences(of: directory.path, with: "")) }
        }
        XCTAssertEqual(holders, [], "no file under the data root holds the copy")
        let run = try XCTUnwrap(platform.runs.runs.last)
        let file = directory.appendingPathComponent("Runs").appendingPathComponent(GizmoDisk.key(run.id) + ".json")
        let recorded = try XCTUnwrap(try GizmoDisk.read(GizmoRunV2.self, from: file).inputs["text"]?.value?["notKept"])
        XCTAssertEqual(recorded["bytes"], .number(Double(secret.utf8.count)), "the record keeps its size")
        XCTAssertEqual(recorded["sha256"]?.stringValue?.count, 64, "and its hash")

        let model = GizmoSurfaceModel(platform: platform, manifest: watcher, initialRun: platform.runs.runs.last)
        XCTAssertNil(model.inputValue(operation: "capture", name: "text"), "the resident's window has nothing of the copy to show")
    }

    func testAResidentWithoutTheTriggerLeavesThePasteboardUnread() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var quiet = resident(id: "user.quiet")
        quiet.lifecycle = nil
        let draft = try platform.packages.stage(quiet, files: ["main.py": Data("print('x')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-quiet-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()
        XCTAssertEqual(trigger.gizmoIDs, [])
        XCTAssertFalse(watcher.isWatching, "the fixture discriminates: only the trigger makes the pasteboard worth reading")
    }

    /// A "copied today" resident that declares the two inputs the trigger
    /// fills: the copied text and the pasteboard's change count.
    private func listener(id: String = "user.every-copy") -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Every copy", origin: .user, experience: .app,
              operations: [.init(id: "capture",
                                 inputs: [.init(name: "text", type: .text, required: false), .init(name: "changeCount", type: .number, required: false)],
                                 outputs: [], execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "main", component: "text")],
              lifecycle: .init(onClipboardChange: "capture"),
              state: .init(defaultValue: .object(["items": .array([])])))
    }

    private func installListener(_ platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(listener(), files: ["main.py": Data("print('captures')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a background run must not raise a card"); return false }
    }

    /// tester1 round 5, N2: "probe B", copied 0.3 s before "probe C", never
    /// reached state, because the run read the pasteboard when it ran. Each
    /// change is a run of its own, with that change's text as its input.
    func testTwoQuickCopiesAreTwoRunsEachWithItsOwnText() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installListener(platform)
        var received: [(String?, Double?)] = []
        platform.pythonExecutor = { context in
            received.append((context.inputs["text"]?.stringValue, context.inputs["changeCount"]?.numberValue))
            try await Task.sleep(nanoseconds: 150_000_000)  // slower than the copies, so the second queues
            return .init(outputs: [:])
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-quick-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.02)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()

        pasteboard.clearContents(); pasteboard.setString("probe B", forType: .string)
        let first = pasteboard.changeCount
        try await Task.sleep(nanoseconds: 100_000_000)
        pasteboard.clearContents(); pasteboard.setString("probe C", forType: .string)
        let second = pasteboard.changeCount
        try await waitUntil { received.count == 2 }
        XCTAssertEqual(received.map(\.0), ["probe B", "probe C"])
        XCTAssertEqual(received.map(\.1), [Double(first), Double(second)])
    }

    /// tester1 round 5, N3: a run fired with the text unchanged, from
    /// Gizmate's own copy-and-restore selection read. A change count that
    /// did not move is no change, and a write of Gizmate's own is no copy.
    func testAStandingClipboardAndGizmatesOwnWritesProduceNoRun() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installListener(platform)
        var received: [String?] = []
        platform.pythonExecutor = { context in received.append(context.inputs["text"]?.stringValue); return .init(outputs: [:]) }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-own-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents(); pasteboard.setString("r5 gap 0.6 #3", forType: .string)
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.02)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()

        // Ticks with the count unchanged: nothing.
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(received, [])

        // The selection reader's synthetic ⌘C lands the selection, then the
        // snapshot is put back: two writes, neither a copy the person made.
        watcher.beginOwnWrites()
        pasteboard.clearContents(); pasteboard.setString("the selection", forType: .string)
        try await Task.sleep(nanoseconds: 60_000_000)
        pasteboard.clearContents(); pasteboard.setString("r5 gap 0.6 #3", forType: .string)
        watcher.endOwnWrites()
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(received, [], "Gizmate's own writes are not copies")

        // A real copy after that is still seen.
        pasteboard.clearContents(); pasteboard.setString("probe D", forType: .string)
        try await waitUntil { received.count == 1 }
        XCTAssertEqual(received, ["probe D"])
    }

    /// tester1 round 7, N4: copies closer together than the watcher's poll
    /// were lost, and the gizmo saw the gap in changeCount. Every count the
    /// watcher sees pass is a change: a copy the poll missed runs too, with
    /// its count and no text, since the pasteboard no longer holds it.
    func testTwoCopiesFiftyMillisecondsApartAreTwoRunsEvenWhenThePollMissesOne() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try installListener(platform)
        var received: [(text: String?, count: Double?)] = []
        platform.pythonExecutor = { context in
            received.append((context.inputs["text"]?.stringValue, context.inputs["changeCount"]?.numberValue))
            return .init(outputs: [:])
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-burst-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.4)  // slower than the copies, so one poll sees both
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()

        pasteboard.clearContents(); pasteboard.setString("first", forType: .string)
        let first = pasteboard.changeCount
        try await Task.sleep(nanoseconds: 50_000_000)
        pasteboard.clearContents(); pasteboard.setString("second", forType: .string)
        let second = pasteboard.changeCount
        XCTAssertEqual(second, first + 1, "the fixture discriminates: two copies, two counts")
        try await waitUntil { received.count == 2 }
        XCTAssertEqual(received.map(\.count), [Double(first), Double(second)], "both counts ran, in order")
        XCTAssertEqual(received.map(\.text), [nil, "second"], "the copy the poll missed keeps its count; its text is gone")
    }

    /// 2026-09-17: a clipboard history's rows had nowhere to show a copied
    /// picture. An operation that declares `image` is handed the copy as a
    /// PNG file under Inputs, gone once the run is over; with retain the
    /// picture is the run's input artifact, which the next copy's run, the
    /// one that replaces this run's records, leaves in place.
    func testACopiedPictureReachesTheScriptAsAnImageAndLastsWhenRetained() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = resident()
        definition.operations[0].inputs = [.init(name: "text", type: .text, required: false), .init(name: "image", type: .image, required: false, retain: true)]
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('captures')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a background run must not raise a card"); return false }
        var pictures: [(path: String, bytes: Int)] = []
        platform.pythonExecutor = { context in
            if let image = context.inputs["image"], let path = image["path"]?.stringValue {
                pictures.append((path, (try? Data(contentsOf: URL(fileURLWithPath: path)).count) ?? -1))
            }
            let count = (context.state?.value["count"]?.numberValue ?? 0) + 1
            return .init(outputs: [:], state: .object(["count": .number(count)]))
        }
        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-picture-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.copied")
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(1) }
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(pictures.first?.bytes, png.count, "the script read the copied PNG whole")
        XCTAssertTrue(pictures.first?.path.hasPrefix(platform.artifacts.directory.path) ?? false, "retained: the script is given the artifact's copy")
        let retained = platform.artifacts.artifacts.filter { $0.producer.outputName == "input.image" }
        XCTAssertEqual(retained.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: platform.inputsRoot.appendingPathComponent("clipboard").path)
                       && !((try? FileManager.default.contentsOfDirectory(atPath: platform.inputsRoot.appendingPathComponent("clipboard").path)) ?? []).isEmpty,
                       "the temp file under Inputs/clipboard is gone once the run is over")

        // The next copy's run replaces this run's records; the retained
        // picture is an input artifact, and stays.
        pasteboard.clearContents()
        pasteboard.setString("a second copy", forType: .string)
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(2) }
        XCTAssertEqual(pictures.count, 1, "a text copy binds no picture")
        XCTAssertEqual(platform.artifacts.artifacts.filter { $0.producer.outputName == "input.image" }.map(\.id), retained.map(\.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(pictures.first?.path)), "the retained copy survives the replacement")
    }

    /// A file copied in Finder is a file, not the word Finder puts beside it:
    /// a screen recording landed in the history as "Screen Recording.mov" and
    /// dragged back out as that text (2026-09-17).
    func testACopiedFileReachesTheScriptAsItsOwnPathBesideTheNameFinderCopies() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = resident()
        definition.operations[0].inputs = [.init(name: "text", type: .text, required: false), .init(name: "file", type: .record, required: false)]
        let draft = try platform.packages.stage(definition, files: ["main.py": Data("print('keeps')\n".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.approvedPackageCapabilities = { _ in ["execution.trusted-local"] }
        platform.authorizePackage = { _, _ in XCTFail("a background run must not raise a card"); return false }
        var seen: [(file: GizmoValueV2?, text: String?)] = []
        platform.pythonExecutor = { context in
            seen.append((context.inputs["file"], context.inputs["text"]?.stringValue))
            let count = (context.state?.value["count"]?.numberValue ?? 0) + 1
            return .init(outputs: [:], state: .object(["count": .number(count)]))
        }
        let movie = directory.appendingPathComponent("Screen Recording.mov")
        try Data("not really a movie".utf8).write(to: movie)

        let pasteboard = NSPasteboard(name: .init("gizmate-clipboard-file-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.05)
        let trigger = GizmoClipboardTrigger(platform: platform, watcher: watcher) { _ in true }
        trigger.refresh()

        // What Finder puts on the pasteboard: the file, and its name as text.
        pasteboard.clearContents()
        pasteboard.writeObjects([movie as NSURL])
        pasteboard.setString(movie.lastPathComponent, forType: .string)
        let instance = GizmoPlatform.installedInstanceID(gizmoID: "user.copied")
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(1) }
        XCTAssertEqual(seen.first?.file?["path"]?.stringValue, movie.path, "the person's own file, not a copy of it")
        XCTAssertEqual(seen.first?.file?["name"]?.stringValue, "Screen Recording.mov")
        XCTAssertEqual(seen.first?.file?["mediaType"]?.stringValue, "video/quicktime")
        XCTAssertEqual(seen.first?.file?["byteCount"]?.numberValue, 18)
        XCTAssertEqual(seen.first?.text, movie.lastPathComponent, "the name Finder copies still arrives; the gizmo prefers the file")
        XCTAssertNil(platform.artifacts.artifacts.first { $0.producer.outputName == "input.file" }, "a record port copies nothing: a 3 GB video is not duplicated per copy")

        // A text copy after it binds no file.
        pasteboard.clearContents()
        pasteboard.setString("plain words", forType: .string)
        try await waitUntil { (try? platform.states.state(instanceID: instance).value["count"]) == .number(2) }
        XCTAssertNil(seen.last?.file)
    }

    /// The guide says what a missed copy looks like to the gizmo.
    func testTheGuideSaysAMissedCopyRunsWithItsCountAndNoText() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("a copy that came and went between two polls still runs, with its changeCount and no text"), guide)
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting for the resident to run"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

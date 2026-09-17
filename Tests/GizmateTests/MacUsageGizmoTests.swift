import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The shipped reading. It was a legacy GizmateTool until the kit could draw
/// a meter and a chart, and it is the one bundled gizmo whose views read keys
/// a python script chooses, so the two can drift apart with nothing failing:
/// a renamed key leaves a card with a title and no bar under it, which stages,
/// seeds and runs.
@MainActor
final class MacUsageGizmoTests: XCTestCase {
    private func shipped() throws -> GizmoExamples.Package {
        try XCTUnwrap(try GizmoExamples.packages().first { $0.manifest.id == "bundled.mac-usage-v2" })
    }

    /// Every key the views read off a row is a key the script writes. The
    /// preview cannot catch this: a list's children resolve against an item,
    /// and a render with no run has no items to resolve against.
    func testTheShippedScriptWritesEveryKeyTheViewsRead() throws {
        let package = try shipped()
        let script = String(decoding: try XCTUnwrap(package.files["mac-usage.py"]), as: UTF8.self)

        var keys: Set<String> = []
        func walk(_ views: [GizmoViewV2]) {
            for view in views {
                for binding in view.bindings.values where binding.source == .item {
                    keys.formUnion(binding.path)
                }
                for key in ["titleKey", "subtitleKey"] {
                    if let name = view.config[key]?.stringValue { keys.insert(name) }
                }
                walk(view.children)
            }
        }
        walk(package.manifest.views)
        XCTAssertEqual(keys, ["name", "detail", "fraction", "series"], "the four a row can carry")
        for key in keys.sorted() {
            XCTAssertTrue(script.contains("\"\(key)\""), "the script writes no \"\(key)\", which a view reads")
        }
        // The fixture discriminates: these are what the legacy surface read,
        // and finding one would mean the port left a key behind rather than
        // that this check is vacuous.
        for gone in ["detail1", "meter", "chart", "icon"] {
            XCTAssertFalse(script.contains("\"\(gone)\":"), "\"\(gone)\" is a legacy row key, not a V2 one")
        }
    }

    /// The gauges are the whole reason it came back as a package.
    func testTheReadingsListDrawsABarAndALine() throws {
        let manifest = try shipped().manifest
        let list = try XCTUnwrap(manifest.views.first { $0.component == "list" })
        let components = list.children.map(\.component)
        XCTAssertEqual(Set(components), ["text", "meter", "chart"], "the detail line under the title, then the gauge")
        for child in list.children {
            XCTAssertEqual(child.bindings["content"]?.source, .item, "a gauge draws the row it sits on")
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
    }

    /// onRefresh, not onInterval: onRefresh runs only while the panel is
    /// open, and the measurement is a one second window plus psutil, diskutil
    /// and ioreg. Measuring this Mac every second forever, to keep a number
    /// nobody is looking at, is a cost the person did not ask for. The price
    /// is that its edge tab carries no badge, since a badge only stays
    /// current if something runs while the panel is shut.
    func testItMeasuresOnlyWhileItsPanelIsOpen() throws {
        let manifest = try shipped().manifest
        let lifecycle = try XCTUnwrap(manifest.lifecycle)
        XCTAssertEqual(lifecycle.onRefresh, "measure")
        XCTAssertEqual(lifecycle.onMount, "measure", "the first reading comes with the panel, not a second later")
        XCTAssertEqual(lifecycle.refreshIntervalSeconds, 1)
        XCTAssertNil(lifecycle.onInterval, "nothing measures this Mac while nobody is looking")
        XCTAssertNil(manifest.badge, "a badge with nothing running behind it would freeze at its first reading")
    }
}

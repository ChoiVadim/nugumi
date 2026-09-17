import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// 2026-09-17, a Shottr-like tool asked for over MCP: the whole display and
/// an area the person draws on were holes in the model. `screen` is the
/// display under the pointer at native pixels, asking nobody, so a lifecycle
/// run may take it; `drawnScreenshot` waits on the person's drag and pen.
/// Both keep what the screen shows, so a stateful app that takes them says
/// "passwords", as a clipboard watcher must.
@MainActor
final class GizmoScreenAcquisitionTests: XCTestCase {
    private func resident(acquisition: String, lifecycle: GizmoLifecycleV2? = .init(onInterval: "shoot", intervalSeconds: 300),
                          summary: String = "Keeps what it captures from your screen, passwords included.") -> GizmoManifestV2 {
        .init(id: "user.shots", revision: "1", name: "Shots", summary: summary, origin: .user, experience: .app, operations: [
            .init(id: "shoot", inputs: [.init(name: "image", type: .image, acquisition: [acquisition])],
                  execution: .init(runtime: .python, entry: "main.py")),
        ], views: [.init(id: "last", component: "text", bindings: ["content": .init(source: .state, path: ["line"])])],
        lifecycle: lifecycle, state: .init(defaultValue: .object(["line": .string("")])))
    }

    func testBothAreInTheCatalogAndNeitherIsReadHeadless() throws {
        for name in ["screen", "drawnScreenshot"] {
            XCTAssertTrue(GizmoComponentCatalog.acquisitions.contains(name), name)
            XCTAssertTrue(GizmoComponentCatalog.screenAcquisitions.contains(name), "\(name) keeps what the screen shows")
            XCTAssertFalse(GizmoPlatform.headlessAcquisitions.contains(name), "\(name) is the person's screen; a run over MCP passes an image itself")
            XCTAssertNotNil(GizmoComponentCatalog.permissions["input." + name], name)
        }
        XCTAssertFalse(GizmoComponentCatalog.personAcquisitions.contains("screen"), "asks nobody")
        XCTAssertTrue(GizmoComponentCatalog.personAcquisitions.contains("drawnScreenshot"), "waits for the drag and the pen")
    }

    func testALifecycleRunMayTakeTheScreenAndNotADrawnArea() {
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(resident(acquisition: "screen")), "screenshot my screen every five minutes")
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(resident(acquisition: "drawnScreenshot"))) { error in
            XCTAssertTrue(error.localizedDescription.contains("acquires drawnScreenshot, which waits for the person"), error.localizedDescription)
        }
    }

    func testAStatefulAppThatKeepsTheScreenMustSayPasswords() {
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(resident(acquisition: "screen", summary: "Every five minutes."))) { error in
            XCTAssertTrue(error.localizedDescription.contains("what it captures from your screen"), error.localizedDescription)
        }
    }

    func testTheGuideSaysWhatEachIs() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("screen = the display under the pointer as one image at its native pixels, asking nothing, so an operation onInterval runs may take it"), guide)
        XCTAssertTrue(guide.contains("drawnScreenshot = an area the person drags, then draws on, cut to that area, as an image"), guide)
        XCTAssertTrue(guide.contains("an image {path} for screenshot, screen, drawnScreen and drawnScreenshot"), guide)
    }
}

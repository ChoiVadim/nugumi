import XCTest
@testable import Gizmate

/// The default ring's bottom-left slot points at the "Shots" folder by id, and
/// the two are persisted under different UserDefaults keys. That split is the whole risk
/// here: get it wrong and the slot silently draws nothing, which looks like the
/// ring lost a button rather than like a bug.
final class RingDefaultLayoutTests: XCTestCase {

    @MainActor
    private func store() -> (RingLayoutStore, () -> Void) {
        let suiteName = "RingDefaultLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (RingLayoutStore(defaults: defaults), {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    /// `RingFolder.shotsID` force-unwraps a string literal. This is what fails
    /// when someone mistypes it, instead of the app trapping at launch.
    func testShotsFolderIDIsAWellFormedFixedUUID() {
        XCTAssertEqual(
            RingFolder.shotsID.uuidString.lowercased(),
            "53686f74-0000-4000-8000-000000000001"
        )
    }

    /// Vadim's arrangement of 2026-09-17: Shots where Capture was, Note where
    /// the More folder was.
    func testDefaultLayoutIsTheArrangementOf20260917() {
        XCTAssertEqual(RingLayout.default.content(at: 4), .folder(RingFolder.shotsID))
        XCTAssertEqual(RingLayout.default.content(at: 5), .builtIn(.saveNote))
        XCTAssertEqual(RingLayout.default.slots.count, 8)
    }

    /// The indices are angles, not order: this orbit has sixteen positions at
    /// 22.5° each, counter-clockwise from "right". The folder sits on the ring's
    /// left side, so its contents belong from 180° — slot 8 — onward, and
    /// anything at slot 0 would fan out on the far side of the ring.
    func testShotsFolderOpensOnTheSameSideAsItsButton() {
        XCTAssertEqual(RingFolder.shots.layout.content(at: 8), .tool(GizmoPresentation.toolID("bundled.shot-marked-v2")))
        XCTAssertEqual(RingFolder.shots.layout.content(at: 11), .tool(GizmoPresentation.toolID("bundled.shot-area-v2")))
        XCTAssertEqual(
            RingFolder.shots.layout.content(at: 0), .empty,
            "slot 0 is dead right — the opposite side from the folder's button"
        )
    }

    /// Guards the geometry claim the slot numbers above rest on, so a change to
    /// the orbit's capacity or winding shows up here rather than as a folder
    /// that quietly opens across the ring.
    func testSlotEightIsTheLeftOfADepthOneOrbit() {
        let centers = RadialMenuLayoutPolicy.orbitSlotCenters(
            radius: 100,
            count: RingLayout.capacity(atDepth: 1)
        )
        XCTAssertEqual(centers[8].x, -100, accuracy: 0.001)
        XCTAssertEqual(centers[8].y, 0, accuracy: 0.001)
    }

    @MainActor
    func testFirstLaunchSeedsTheFolderTheDefaultLayoutReferences() {
        let (store, cleanup) = store()
        defer { cleanup() }

        XCTAssertEqual(store.layout, .default)
        XCTAssertNotNil(
            store.folder(RingFolder.shotsID),
            "the default layout references this folder; nothing else supplies it"
        )
    }

    /// The end-to-end version: build the ring the way a presenter does and check
    /// the left slot actually produced a button.
    @MainActor
    func testDefaultRingBuildsAButtonInTheFolderSlot() {
        let (store, cleanup) = store()
        defer { cleanup() }

        let slots = RingBuilder.slots(
            configuration: RingConfiguration(
                layout: store.layout,
                tools: [],
                folders: store.folders
            ),
            handlers: RingActionHandlers(
                explain: {}, rewrite: {}, reply: {}, ask: {},
                capture: {}, dictate: {}, live: {},
                saveNote: RingSaveNoteOption(tags: []) { _ in }
            ),
            dismiss: {}
        )

        let folderSlot = slots[4]
        XCTAssertNotNil(folderSlot, "the Shots folder slot must not come back empty")
        XCTAssertEqual(folderSlot?.label, "Shots")
        // Its four tools are packages the platform seeds; with none supplied
        // here the folder fans out to nothing, and still draws.
        XCTAssertEqual(folderSlot?.subItems.compactMap { $0?.label }, [])
    }

    /// Note ships on the root ring since 2026-09-17; before that it was inside
    /// the More folder, and its click had to survive the trip through the
    /// orbit's sub-button path. `firesOnClick` is what files on a click rather
    /// than only opening the tags.
    @MainActor
    func testNoteOnTheRingFilesOnClick() {
        let (store, cleanup) = store()
        defer { cleanup() }

        var filed: [NoteTag?] = []
        let slots = RingBuilder.slots(
            configuration: RingConfiguration(
                layout: store.layout,
                tools: [],
                folders: store.folders
            ),
            handlers: RingActionHandlers(
                explain: {}, rewrite: {}, reply: {}, ask: {},
                capture: {}, dictate: {}, live: {},
                saveNote: RingSaveNoteOption(tags: NoteTag.defaults) { filed.append($0) }
            ),
            dismiss: {}
        )

        let note = slots[5]
        XCTAssertEqual(note?.label, "Note")
        XCTAssertEqual(note?.firesOnClick, true)
        note?.handler()
        XCTAssertEqual(filed.map { $0?.id }, [NoteTag.otherID])
    }

    @MainActor
    func testResetKeepsTheFolderTheDefaultLayoutNeeds() {
        let (store, cleanup) = store()
        defer { cleanup() }

        // Arrange the ring away from the default: the folder record itself
        // survives an overwritten slot, so what reset has to restore is the
        // slot pointing back at it.
        store.assign(.builtIn(.explain), to: 4)
        XCTAssertEqual(store.layout.content(at: 4), .builtIn(.explain))

        store.resetToDefault()
        XCTAssertEqual(store.layout, .default)
        XCTAssertNotNil(store.folder(RingFolder.shotsID))
    }

    @MainActor
    func testALayoutWithoutTheFolderIsNotGivenOne() {
        let suiteName = "RingDefaultLayoutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // A ring the user already arranged, with no folder in it.
        let saved = RingLayout(slots: [
            .builtIn(.explain), .builtIn(.rewrite), .builtIn(.reply), .builtIn(.ask),
            .builtIn(.capture), .builtIn(.summarize), .builtIn(.dictate), .builtIn(.live),
        ])
        defaults.set(try! JSONEncoder().encode(saved), forKey: "ringLayout")

        let store = RingLayoutStore(defaults: defaults)
        XCTAssertEqual(store.layout, saved)
        XCTAssertTrue(store.folders.isEmpty, "seeding is for layouts that ask for the folder")
    }
}

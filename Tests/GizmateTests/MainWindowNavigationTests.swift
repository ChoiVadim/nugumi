import XCTest
@testable import Gizmate

final class MainWindowNavigationTests: XCTestCase {
    /// Nothing restores the sidebar selection across launches today (see the
    /// enum's doc comment) — but raw values are cheap to keep stable, and
    /// free now is not free forever, so pin `.home`'s against a drive-by
    /// rename.
    func testHomeRawValueStaysStable() {
        XCTAssertEqual(MainWindowSection.home.rawValue, "home")
    }

    /// The root sidebar is exactly the three places, in this order. Home stays
    /// first: it is the front door.
    func testPrimaryIsTheThreePlaces() {
        XCTAssertEqual(MainWindowSection.primary, [.home, .ring, .edges])
    }

    /// Every case has to answer both, or the sidebar renders a blank row.
    func testEveryCaseHasATitleAndASymbol() {
        for section in MainWindowSection.allCases {
            XCTAssertFalse(section.title.isEmpty, "\(section.rawValue) has no title")
            XCTAssertFalse(section.symbol.isEmpty, "\(section.rawValue) has no symbol")
        }
    }

    /// Parity: every case is reachable from exactly one sidebar list. A page
    /// that is in neither is a page nobody can open; one in both is listed
    /// twice. `testSettingsGroupsAreTheExpectedPages` below pins the lists'
    /// contents independently, so this one cannot pass by accident.
    func testEveryCaseIsListedExactlyOnce() {
        let listed = MainWindowSection.primary
            + MainWindowSection.settingsGroups.flatMap(\.pages)
        XCTAssertEqual(Set(listed).count, listed.count, "a section is listed twice: \(listed)")
        XCTAssertEqual(Set(listed), Set(MainWindowSection.allCases),
                       "unlisted: \(Set(MainWindowSection.allCases).subtracting(listed))")
    }

    func testSettingsGroupsAreTheExpectedPages() {
        XCTAssertEqual(
            MainWindowSection.settingsGroups.map(\.pages),
            [
                [.general, .models, .providers, .agents, .shortcuts],
                [.style, .languages, .aboutYou, .dictionary, .snippets],
                [.insights, .help],
            ]
        )
        XCTAssertEqual(MainWindowSection.settingsGroups.map(\.title), ["Gizmate", "Voice", nil])
    }

    /// `isSettingsPage` is the one predicate the sidebar branches on.
    func testIsSettingsPageSplitsPrimaryFromTheRest() {
        for section in MainWindowSection.primary {
            XCTAssertFalse(section.isSettingsPage, "\(section.rawValue)")
        }
        for section in MainWindowSection.allCases where !MainWindowSection.primary.contains(section) {
            XCTAssertTrue(section.isSettingsPage, "\(section.rawValue)")
        }
    }

    // MARK: - Navigation state

    func testStartsAtHomeAndSettingsOpensOnGeneral() {
        var nav = MainWindowNavigationState()
        XCTAssertEqual(nav.section, .home)
        nav.openSettings()
        XCTAssertEqual(nav.section, .general)
    }

    /// Back returns to where Settings was opened from, not to Home.
    func testLeaveSettingsReturnsToTheLastPlace() {
        var nav = MainWindowNavigationState()
        nav.select(.ring)
        nav.openSettings()
        nav.select(.providers)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .ring)
    }

    /// Reopening Settings lands on the page last visited, the way System
    /// Settings does.
    func testReopeningSettingsRemembersThePage() {
        var nav = MainWindowNavigationState()
        nav.openSettings()
        nav.select(.snippets)
        nav.leaveSettings()
        nav.openSettings()
        XCTAssertEqual(nav.section, .snippets)
    }

    /// A deep link straight to a settings page (Providers, from the setup
    /// flow) counts as a visit: Back still works, and the memory updates.
    func testSelectingASettingsPageDirectlyUpdatesBothMemories() {
        var nav = MainWindowNavigationState()
        nav.select(.edges)
        nav.select(.providers)
        XCTAssertEqual(nav.lastPrimarySection, .edges)
        XCTAssertEqual(nav.lastSettingsPage, .providers)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .edges)
    }

    /// Leaving settings while not in them is a no-op that lands on the last
    /// place, which is where you already are.
    func testLeaveSettingsFromAPlaceStaysPut() {
        var nav = MainWindowNavigationState()
        nav.select(.ring)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .ring)
    }
}

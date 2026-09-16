import SwiftUI
import XCTest
@testable import Gizmate

/// DESIGN.md §21: every edge resident, shipped or agent-built, composes one
/// kit. The chip carries the kit's one rule with an order to it (§9: a
/// background is a state, not a shape), so that order is pinned here.
final class EdgeKitTests: XCTestCase {
    func testAChipRestsBareAndTakesAFillOnlyForAState() {
        XCTAssertEqual(KitChip.fill(isSelected: false, isArmed: false, hovering: false), .clear, "bare at rest")
        XCTAssertEqual(KitChip.fill(isSelected: false, isArmed: false, hovering: true), FlowTheme.subtleFill, "the pointer is on it")
        XCTAssertEqual(KitChip.fill(isSelected: true, isArmed: false, hovering: true), FlowTheme.raised, "selected beats hovered")
        XCTAssertEqual(KitChip.fill(isSelected: true, isArmed: true, hovering: true), FlowTheme.danger.opacity(0.18), "armed beats everything")
    }

    func testAChipsInkFollowsTheSameOrder() {
        XCTAssertEqual(KitChip.ink(isSelected: false, isArmed: false), FlowTheme.inkSecondary)
        XCTAssertEqual(KitChip.ink(isSelected: true, isArmed: false), FlowTheme.ink)
        XCTAssertEqual(KitChip.ink(isSelected: true, isArmed: true), FlowTheme.danger)
    }
}

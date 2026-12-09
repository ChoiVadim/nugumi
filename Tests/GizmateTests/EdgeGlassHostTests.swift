import AppKit
import XCTest
@testable import Gizmate

@MainActor
final class EdgeGlassHostTests: XCTestCase {
    func testGlassContentFollowsRepeatedResizes() {
        let host = GlassHostView(frame: NSRect(x: 0, y: 0, width: 380, height: 580),
                                 cornerRadius: 22, tintColor: nil, style: .regular,
                                 liquidGlass: true)
        for size in [NSSize(width: 40, height: 180), NSSize(width: 318, height: 556),
                     NSSize(width: 380, height: 580)] {
            host.setFrameSize(size)
            XCTAssertEqual(host.contentView.frame.size, size)
            XCTAssertEqual(host.subviews.first?.frame.size, size)
        }
        if let glassClass = NSClassFromString("NSGlassEffectView") {
            XCTAssertTrue(host.subviews.first?.isKind(of: glassClass) == true)
        } else {
            XCTAssertTrue(host.subviews.first is NSVisualEffectView)
        }
    }

    /// A bezel panel's flare is a concave shape `NSGlassEffectView` cannot
    /// round itself, so the host masks the glass and re-cuts it on every resize.
    func testLiquidGlassTakesTheFlareAsAMaskThatFollowsResizes() throws {
        guard NSClassFromString("NSGlassEffectView") != nil else {
            throw XCTSkip("Native Liquid Glass requires macOS 26")
        }
        let host = GlassHostView(frame: NSRect(x: 0, y: 0, width: 46, height: 150),
                                 cornerRadius: 12, tintColor: nil, style: .regular,
                                 cornerPath: { CGPath(rect: $0.insetBy(dx: 2, dy: 2), transform: nil) },
                                 liquidGlass: true)
        let mask = try XCTUnwrap(host.layer?.mask as? CAShapeLayer)
        host.setFrameSize(NSSize(width: 46, height: 300))
        XCTAssertEqual(mask.path?.boundingBox, CGRect(x: 2, y: 2, width: 42, height: 296))
    }

    func testEdgeSurfaceUsesOnlyNativeRegularGlass() throws {
        guard NSClassFromString("NSGlassEffectView") != nil else {
            throw XCTSkip("Native Liquid Glass requires macOS 26")
        }
        let host = GlassHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 400),
                                 cornerRadius: 12, tintColor: nil, style: .regular,
                                 liquidGlass: true)
        XCTAssertEqual(host.subviews.count, 1)
        let glass = try XCTUnwrap(host.subviews.first)
        XCTAssertEqual(glass.value(forKey: "style") as? Int, 0)
        XCTAssertNil(glass.value(forKey: "tintColor"))
        XCTAssertNil(glass.appearance)
        XCTAssertFalse(host.layer?.masksToBounds ?? false)
        host.setFrameSize(NSSize(width: 480, height: 500))
        XCTAssertEqual(glass.frame, host.bounds)
    }

    func testToolbarAndSurfaceShareAdaptiveBackdrop() throws {
        for edge: DockEdge in [.left, .right] {
            for toolbar in [false, true] {
                let host = GlassHostView(frame: NSRect(x: 0, y: 0, width: 46, height: 242),
                                         cornerRadius: 10, tintColor: nil, style: .regular,
                                         cornerPath: toolbar ? { DockGeometry.toolbarPath(for: edge, in: $0) } : nil,
                                         materialAppearance: NSAppearance(named: .darkAqua))
                let effect = try XCTUnwrap(host.subviews.first as? NSVisualEffectView)
                XCTAssertEqual(effect.material, .hudWindow)
                XCTAssertEqual(effect.blendingMode, .behindWindow)
                XCTAssertEqual(effect.appearance?.name, .darkAqua)
                for width: CGFloat in [14, 30, 46, 380] {
                    host.setFrameSize(NSSize(width: width, height: 242))
                    XCTAssertEqual(effect.frame, host.bounds)
                    XCTAssertEqual(host.contentView.frame, effect.bounds)
                }
            }
        }
    }

    func testSeparatedSurfacesHaveNoOuterBackdrop() {
        let host = GlassHostView(frame: .zero, cornerRadius: 22, tintColor: nil,
                                 style: .regular, transparent: true)
        host.setFrameSize(NSSize(width: 380, height: 580))
        XCTAssertEqual(host.subviews.count, 1)
        XCTAssertTrue(host.subviews.first === host.contentView)
        XCTAssertEqual(host.contentView.frame, host.bounds)
    }
}

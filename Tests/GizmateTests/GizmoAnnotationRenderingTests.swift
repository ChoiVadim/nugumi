import Foundation
import SwiftUI
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoAnnotationRenderingTests: XCTestCase {
    func testImageAndGeometryShareAspectFitFrameWithLetterboxing() throws {
        let wide = GizmoAnnotationGeometry.imageRect(size: CGSize(width: 400, height: 200), in: CGSize(width: 300, height: 300))
        XCTAssertEqual(wide, CGRect(x: 0, y: 75, width: 300, height: 150))
        let tall = GizmoAnnotationGeometry.imageRect(size: CGSize(width: 200, height: 400), in: CGSize(width: 300, height: 300))
        XCTAssertEqual(tall, CGRect(x: 75, y: 0, width: 150, height: 300))
        let geometry: GizmoValueV2 = .object(["x": .number(0.25), "y": .number(0.5), "width": .number(0.5), "height": .number(0.25)])
        XCTAssertEqual(GizmoAnnotationGeometry.rect(geometry, in: wide), CGRect(x: 75, y: 150, width: 150, height: 37.5))
        XCTAssertEqual(GizmoAnnotationGeometry.point(geometry, in: tall), CGPoint(x: 112.5, y: 150))
    }

    func testRectanglesEllipsesArrowsAndLabelsUseTheirOwnGeometry() throws {
        let frame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let geometry: GizmoValueV2 = .object(["x": .number(0.1), "y": .number(0.2), "width": .number(0.4), "height": .number(0.5)])
        let rectangle = try XCTUnwrap(GizmoAnnotationGeometry.path(.init(id: "rect", kind: "rectangle", geometry: geometry), in: frame))
        let ellipse = try XCTUnwrap(GizmoAnnotationGeometry.path(.init(id: "ellipse", kind: "ellipse", geometry: geometry), in: frame))
        XCTAssertEqual(rectangle.boundingRect, CGRect(x: 30, y: 40, width: 80, height: 50))
        XCTAssertEqual(ellipse.boundingRect, rectangle.boundingRect)
        XCTAssertNotEqual(rectangle.cgPath, ellipse.cgPath)
        let arrowGeometry: GizmoValueV2 = .object(["fromX": .number(0.1), "fromY": .number(0.5), "toX": .number(0.9), "toY": .number(0.5)])
        let arrow = try XCTUnwrap(GizmoAnnotationGeometry.path(.init(id: "arrow", kind: "arrow", geometry: arrowGeometry), in: frame))
        XCTAssertEqual(arrow.boundingRect.minX, 30)
        XCTAssertEqual(arrow.boundingRect.maxX, 190)
        XCTAssertTrue(arrow.boundingRect.minY < 70 && arrow.boundingRect.maxY > 70)
        let label = GizmoAnnotationV2(id: "label", kind: "label", geometry: geometry, label: "Target", data: .object(["color": .string("yellow")]))
        XCTAssertNil(GizmoAnnotationGeometry.path(label, in: frame))
        XCTAssertEqual(GizmoAnnotationGeometry.point(label.geometry, in: frame), CGPoint(x: 30, y: 40))
    }

    func testInvalidGeometryIsRejectedAndCrossBorderShapesKeepTheirGeometry() throws {
        let frame = CGRect(x: 50, y: 25, width: 100, height: 200)
        XCTAssertNil(GizmoAnnotationGeometry.point(.object(["x": .number(.infinity), "y": .number(0)]), in: frame))
        XCTAssertNil(GizmoAnnotationGeometry.rect(.object(["x": .number(0), "y": .number(0), "width": .number(-1), "height": .number(1)]), in: frame))
        let oversized: GizmoValueV2 = .object(["x": .number(0.9), "y": .number(-1), "width": .number(2), "height": .number(2)])
        XCTAssertEqual(GizmoAnnotationGeometry.rect(oversized, in: frame), CGRect(x: 140, y: -175, width: 200, height: 400))
        XCTAssertEqual(GizmoAnnotationGeometry.imageRect(size: .zero, in: frame.size), .zero)
    }
}

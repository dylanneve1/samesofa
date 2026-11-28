import XCTest
@testable import SameSofaCore

final class TileGeometryTests: XCTestCase {
    let limits = 160.0...600.0

    func testCornersGrowOutwardsAndShrinkInwards() {
        let a = 4.0 / 3
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: a, grip: .bottomRight, dx: 50, dy: 0, limits: limits), 350)
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: a, grip: .topLeft, dx: 50, dy: 0, limits: limits), 250)
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: a, grip: .topLeft, dx: -40, dy: -10, limits: limits), 340)
        // The larger pull wins: 30 down is 40 wide at 4:3.
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: a, grip: .bottomLeft, dx: 0, dy: 30, limits: limits), 340, accuracy: 1e-9)
    }

    func testEdgesOnlyCountThePullAcross() {
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: 2, grip: .right, dx: 20, dy: 500, limits: limits), 320)
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: 2, grip: .top, dx: 500, dy: -20, limits: limits), 340)
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: 2, grip: .left, dx: 0, dy: 0, limits: limits), 300)
    }

    func testLimits() {
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: 1, grip: .bottomRight, dx: 5000, dy: 0, limits: limits), 600)
        XCTAssertEqual(TileGeometry.resizedWidth(start: 300, aspect: 1, grip: .bottomRight, dx: -5000, dy: 0, limits: limits), 160)
        let l = TileGeometry.widthLimits(containerWidth: 1200, containerHeight: 700, aspect: 4.0 / 3)
        XCTAssertEqual(l.lowerBound, 160)
        XCTAssertEqual(l.upperBound, 560, accuracy: 1e-9)   // 60% of the height, as a 4:3 width
        // A tiny window: the limits stay a valid range.
        let tiny = TileGeometry.widthLimits(containerWidth: 200, containerHeight: 100, aspect: 4.0 / 3)
        XCTAssertLessThanOrEqual(tiny.lowerBound, tiny.upperBound)
    }

    func testOppositeCornerStaysPut() {
        let a = 16.0 / 9
        let shift = TileGeometry.centerShift(from: 300, to: 400, aspect: a, grip: .topLeft)
        // The tile grew 100 x 56.25 towards the top left: its centre moved half of that.
        XCTAssertEqual(shift.dx, -50)
        XCTAssertEqual(shift.dy, -28.125, accuracy: 1e-9)
        // Bottom-right corner before and after.
        let before = (x: 0.0 + 150, y: 0.0 + 300 / a / 2)
        let after = (x: shift.dx + 200, y: shift.dy + 400 / a / 2)
        XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
        XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
        let edge = TileGeometry.centerShift(from: 300, to: 340, aspect: a, grip: .right)
        XCTAssertEqual(edge.dx, 20)
        XCTAssertEqual(edge.dy, 0)
    }

    func testCorners() {
        XCTAssertEqual(TileGeometry.nearestCorner(x: 10, y: 10, containerWidth: 100, containerHeight: 100), .topLeft)
        XCTAssertEqual(TileGeometry.nearestCorner(x: 90, y: 60, containerWidth: 100, containerHeight: 100), .bottomRight)
        XCTAssertEqual(Set(TileGeometry.Grip.facingAway(from: .bottomRight)), [.topLeft, .top, .left])
        XCTAssertEqual(Set(TileGeometry.Grip.facingAway(from: .topLeft)), [.bottomRight, .bottom, .right])
    }
}

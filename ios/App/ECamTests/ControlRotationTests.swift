import XCTest
@testable import ECam

final class ControlRotationTests: XCTestCase {
    func testTargetForEachOrientation() {
        // Back camera horizon-level capture angles.
        XCTAssertEqual(ControlRotation.target(forCaptureAngle: 90), 0)    // portrait
        XCTAssertEqual(ControlRotation.target(forCaptureAngle: 0), 90)    // top of phone to the left
        XCTAssertEqual(ControlRotation.target(forCaptureAngle: 180), -90) // top of phone to the right
        XCTAssertEqual(ControlRotation.target(forCaptureAngle: 270), 180) // upside down
    }

    func testNormalizeRange() {
        for d in stride(from: -1080.0, through: 1080.0, by: 15) {
            let n = ControlRotation.normalize(d)
            XCTAssertTrue(n > -180 && n <= 180, "\(d) -> \(n)")
            XCTAssertEqual((d - n).truncatingRemainder(dividingBy: 360), 0, accuracy: 1e-9)
        }
    }

    func testTakesTheShortWayRound() {
        // From top-right landscape (-90) to upside down (180): turn -90, not +270.
        XCTAssertEqual(ControlRotation.next(from: -90, toward: 180), -180)
        // From top-left landscape (90) to upside down: +90.
        XCTAssertEqual(ControlRotation.next(from: 90, toward: 180), 180)
        // Accumulated values beyond one turn still move at most 180 degrees.
        XCTAssertEqual(ControlRotation.next(from: 450, toward: 0), 360)
        XCTAssertEqual(ControlRotation.next(from: -360, toward: -90), -450)
        // No change when already there.
        XCTAssertEqual(ControlRotation.next(from: 720, toward: 0), 720)
    }

    func testEveryStepIsAtMostHalfATurn() {
        var current = 0.0
        let angles: [CGFloat] = [90, 0, 270, 180, 90, 270, 0, 180, 0, 90]
        for a in angles {
            let next = ControlRotation.next(from: current, toward: ControlRotation.target(forCaptureAngle: a))
            XCTAssertLessThanOrEqual(abs(next - current), 180)
            XCTAssertEqual(ControlRotation.normalize(next), ControlRotation.target(forCaptureAngle: a), accuracy: 1e-9)
            current = next
        }
    }
}

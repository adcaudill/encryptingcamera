import XCTest
@testable import ECam

final class LensOptionsTests: XCTestCase {
    func testTripleCamera() {
        // e.g. iPhone 13 Pro: ultra wide → wide at 2, wide → 3× telephoto at 6.
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2, 6], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.options.map(\.factor), [1, 2, 6])
        XCTAssertEqual(lenses.options.map(\.display), [0.5, 1, 3])
        XCTAssertEqual(lenses.defaultFactor, 2, "starts on the wide camera (1×)")
        XCTAssertEqual(lenses.display(for: lenses.maxFactor), 15, "3× telephoto allows 15× total")
    }

    func testTripleCameraWithFiveTimesTelephoto() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2, 10], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.options.map(\.display), [0.5, 1, 5])
        XCTAssertEqual(lenses.display(for: lenses.maxFactor), 25)
    }

    func testDualWideCamera() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.options.map(\.display), [0.5, 1])
        XCTAssertEqual(lenses.defaultFactor, 2)
        XCTAssertEqual(lenses.display(for: lenses.maxFactor), 5)
    }

    func testDualCameraWideAndTelephoto() {
        let lenses = LensOptions(ultraWideFirst: false, switchOverFactors: [2], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.options.map(\.display), [1, 2])
        XCTAssertEqual(lenses.defaultFactor, 1)
    }

    func testSingleLens() {
        let lenses = LensOptions(ultraWideFirst: false, switchOverFactors: [], deviceMaxFactor: 16)
        XCTAssertEqual(lenses.options.map(\.display), [1])
        XCTAssertEqual(lenses.defaultFactor, 1)
        XCTAssertEqual(lenses.maxFactor, 5)
        XCTAssertEqual(LensOptions.single.options.count, 1)
    }

    func testMaxFactorRespectsDeviceLimit() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2, 6], deviceMaxFactor: 10)
        XCTAssertEqual(lenses.maxFactor, 10)
    }

    func testIgnoresBogusSwitchOvers() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [6, 1, 2, 0.5], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.options.map(\.factor), [1, 2, 6])
    }

    func testActiveOption() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2, 6], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.activeOption(for: 1)?.display, 0.5)
        XCTAssertEqual(lenses.activeOption(for: 1.9)?.display, 0.5)
        XCTAssertEqual(lenses.activeOption(for: 2)?.display, 1)
        XCTAssertEqual(lenses.activeOption(for: 5.99)?.display, 3, "within rounding of the switch-over")
        XCTAssertEqual(lenses.activeOption(for: 4)?.display, 1)
        XCTAssertEqual(lenses.activeOption(for: 30)?.display, 3)
    }

    func testClamp() {
        let lenses = LensOptions(ultraWideFirst: true, switchOverFactors: [2, 6], deviceMaxFactor: 123)
        XCTAssertEqual(lenses.clamp(0.2), 1)
        XCTAssertEqual(lenses.clamp(500), lenses.maxFactor)
        XCTAssertEqual(lenses.clamp(3), 3)
    }

    func testLabels() {
        XCTAssertEqual(LensOptions.label(0.5), "0.5")
        XCTAssertEqual(LensOptions.label(1), "1")
        XCTAssertEqual(LensOptions.label(3), "3")
        XCTAssertEqual(LensOptions.label(2.44), "2.4")
        XCTAssertEqual(LensOptions.label(2.96), "3")
        XCTAssertEqual(LensOptions.label(14.99), "15")
    }
}

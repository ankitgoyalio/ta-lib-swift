import TALib
import XCTest

final class HATests: XCTestCase {
    // First two rows of the pinned upstream haSeedOracle.
    func testHeikinAshiUsesTheReferenceSeedAndPriceOrder() throws {
        let context = CalculationContext.default
        let result = try context.ha(
            open: [100, 101.625], high: [102, 103.75], low: [98, 99.5], close: [99, 102.375]
        )
        XCTAssertEqual(result.outputOffset, 0)
        XCTAssertEqual(result.values.open, [99.5, 99.625])
        XCTAssertEqual(result.values.high, [102, 103.75])
        XCTAssertEqual(result.values.low, [98, 99.5])
        XCTAssertEqual(result.values.close, [99.75, 101.8125])
    }

    func testHeikinAshiStabilizationChangesAlignmentAndCapturesSettings() throws {
        let fixed = CalculationContext(stabilization: [.ha: try Stabilization(bars: 1)])
        XCTAssertEqual(fixed.haLookback(), 1)
        XCTAssertEqual(fixed.haDisplayShift(), 0)
        XCTAssertEqual(CalculationContext(stabilization: [.ha: .automaticPrecision4]).haLookback(), 15)
        XCTAssertEqual(CalculationContext(stabilization: [.ha: .automaticPrecision8]).haLookback(), 28)

        let result = try fixed.ha(open: [100, 101.625], high: [102, 103.75], low: [98, 99.5], close: [99, 102.375])
        XCTAssertEqual(result.outputOffset, 1)
        XCTAssertEqual(result.values.open, [99.625])
        let filled = try fixed.openHAAndFill(
            open: [100, 101.625], high: [102, 103.75], low: [98, 99.5], close: [99, 102.375]
        )
        XCTAssertEqual(filled.result, result)
        var stream = filled.stream
        XCTAssertEqual(stream.outputRange, 1...1)
        let next = try stream.peek(open: 103.25, high: 105.5, low: 101, close: 103.5)
        XCTAssertEqual(next.open, 100.71875)
        XCTAssertEqual(next.low, 100.71875)
        XCTAssertEqual(try stream.update(open: 103.25, high: 105.5, low: 101, close: 103.5), next)
        XCTAssertEqual(stream.outputRange, 1...2)
        XCTAssertEqual(CalculationContext.default.haLookback(), 0)
    }
}

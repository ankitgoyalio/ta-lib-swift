import TALib
import XCTest

final class HikkakeTests: XCTestCase {
    // The bullish detection and confirmation tape comes from test_hikkake_predicate_coverage in C.
    func testHikkakeConfirmsAfterOpeningOnTheDetection() throws {
        let context = CalculationContext.default
        let open = [100.0, 100, 100, 100, 100, 100, 100, 100, 96]
        let high = [101.0, 101, 101, 101, 101, 101, 120, 115, 112]
        let low = [99.0, 99, 99, 99, 99, 99, 80, 85, 80]
        XCTAssertEqual(context.cdlhikkakeLookback(), 5)
        XCTAssertEqual(context.cdlhikkakeDisplayShift(), 0)
        let history = try context.openCDLHIKKAKEAndFill(open: open, high: high, low: low, close: open)
        XCTAssertEqual(history.result.outputOffset, 5)
        XCTAssertEqual(history.result.values, [0, 0, 0, 100])
        var stream = history.stream
        var copy = stream
        XCTAssertEqual(try stream.peek(open: 115, high: 116, low: 114, close: 115), 0)
        XCTAssertEqual(try stream.peek(open: 117, high: 118, low: 116, close: 117), 200)
        XCTAssertThrowsError(try stream.update(open: 117, high: .infinity, low: 116, close: 117)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inHigh", index: 9))
        }
        XCTAssertEqual(stream.outputRange, 5...8)
        XCTAssertEqual(try stream.update(open: 117, high: 118, low: 116, close: 117), 200)
        XCTAssertEqual(try copy.update(open: 115, high: 116, low: 114, close: 115), 0)
        XCTAssertEqual(try copy.update(open: 117, high: 118, low: 116, close: 117), 200)
    }

    func testModifiedHikkakeSeedsConfirmationWithZeroPeriodNear() throws {
        let near = try CandleSetting(range: .highLow, averagePeriod: 0, factor: 0)
        let context = CalculationContext(candleSettings: CandleSettings(near: near))
        XCTAssertEqual(CalculationContext.default.cdlhikkakemodLookback(), 10)
        XCTAssertEqual(context.cdlhikkakemodLookback(), 6)
        XCTAssertEqual(context.cdlhikkakemodDisplayShift(), 0)

        let open = [100.0, 100, 100, 100, 100, 100, 93.5, 117]
        let high = [101.0, 101, 101, 130, 120, 115, 112, 118]
        let low = [99.0, 99, 99, 70, 80, 85, 75, 116]
        let close = [100.0, 100, 100, 100, 80, 100, 93.5, 117]
        XCTAssertThrowsError(try context.openCDLHIKKAKEMOD(
            open: Array(open.prefix(6)), high: Array(high.prefix(6)),
            low: Array(low.prefix(6)), close: Array(close.prefix(6))
        )) {
            XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: 7, actual: 6))
        }

        let batch = try context.cdlhikkakemod(open: open, high: high, low: low, close: close, range: 7...7)
        XCTAssertEqual(batch.outputOffset, 7)
        XCTAssertEqual(batch.values, [200])
        var stream = try context.openCDLHIKKAKEMOD(
            open: Array(open.dropLast()), high: Array(high.dropLast()),
            low: Array(low.dropLast()), close: Array(close.dropLast())
        )
        XCTAssertEqual(stream.value, 100)
        XCTAssertEqual(try stream.update(open: 117, high: 118, low: 116, close: 117), 200)
    }
}

import TALib
import XCTest

final class CandlePatternTests: XCTestCase {
    // Adapted from build_engulfing in the pinned test_candlestick.c.
    func testEngulfingDistinguishesStrictEngulfingFromAOneEndTie() throws {
        let context = CalculationContext.default
        let cases: [(Double, Double, Double, Double, Int)] = [
            (110, 100, 99, 111, 100),
            (100, 110, 111, 99, -100),
            (110, 100, 99, 110, 80),
            (110, 100, 100, 111, 80),
            (100, 110, 110, 99, -80),
            (100, 110, 111, 100, -80),
            (110, 100, 100, 110, 0),
        ]
        for (previousOpen, previousClose, open, close, expected) in cases {
            let batch = try context.cdlengulfing(
                open: [100, previousOpen, open], high: [101, 111, 112],
                low: [99, 99, 98], close: [100, previousClose, close]
            )
            XCTAssertEqual(batch.outputOffset, 2)
            XCTAssertEqual(batch.values, [expected])

            var stream = try context.openCDLENGULFING(
                open: [100, 100, previousOpen], high: [101, 101, 111],
                low: [99, 99, 99], close: [100, 100, previousClose]
            )
            XCTAssertEqual(try stream.peek(open: open, high: 112, low: 98, close: close), expected)
            XCTAssertEqual(stream.outputRange, 2...2)
            XCTAssertEqual(try stream.update(open: open, high: 112, low: 98, close: close), expected)
            XCTAssertEqual(stream.outputRange, 2...3)
        }
    }

    // The detection and nearby-low boundary come from build_hammer in test_candlestick.c.
    func testHammerUsesThePriorCandleForNearThresholdAndKeepsStreamSettings() throws {
        let near = try CandleSetting(range: .highLow, averagePeriod: 0, factor: 0)
        let strict = CalculationContext(candleSettings: CandleSettings(near: near))
        let standard = CalculationContext.default
        let open = (0..<12).map { $0.isMultiple(of: 2) ? 102.0 : 100 } + [100]
        let close = (0..<12).map { $0.isMultiple(of: 2) ? 100.0 : 102 } + [102]
        let high = Array(repeating: 106.0, count: open.count)
        let low = Array(repeating: 96.0, count: open.count)
        let inputs: [String: NumericSeries] = [
            "inOpen": .real(open + [98]), "inHigh": .real(high + [98.5]),
            "inLow": .real(low + [94]), "inClose": .real(close + [97.5]),
        ]
        let offset = open.count
        XCTAssertEqual(standard.cdlhammerLookback(), 11)
        XCTAssertEqual(strict.cdlhammerLookback(), 11)
        let longNear = try CandleSetting(range: .shadows, averagePeriod: 24, factor: 0.2)
        XCTAssertEqual(CalculationContext(candleSettings: CandleSettings(near: longNear)).cdlhammerLookback(), 25)
        for (context, expected) in [(standard, 100), (strict, 0)] {
            let batch = try context.calculate("CDLHAMMER", inputs: inputs, range: offset...offset)
            XCTAssertEqual(batch.outputOffset, offset)
            XCTAssertEqual(batch.values, ["outInteger": .integer([expected])])
            var stream = try context.openCDLHAMMER(open: open, high: high, low: low, close: close)
            let copy = stream
            XCTAssertThrowsError(try stream.update(open: 98, high: .infinity, low: 94, close: 97.5)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inHigh", index: offset))
            }
            XCTAssertEqual(stream.outputRange, copy.outputRange)
            XCTAssertEqual(try stream.peek(open: 98, high: 98.5, low: 94, close: 97.5), expected)
            XCTAssertEqual(try stream.update(open: 98, high: 98.5, low: 94, close: 97.5), expected)
            XCTAssertEqual(try copy.peek(open: 98, high: 98.5, low: 94, close: 97.5), expected)
            XCTAssertEqual(copy.outputRange.upperBound, offset - 1)
        }
    }

    func testEveningStarPenetrationMetadataAndValidation() throws {
        let context = CalculationContext.default
        let metadata = try XCTUnwrap(context.metadata(for: "CDLEVENINGSTAR"))
        XCTAssertEqual(metadata.inputs.map(\.name), ["inOpen", "inHigh", "inLow", "inClose"])
        XCTAssertEqual(metadata.outputs.map(\.kind), [.integer])
        XCTAssertEqual(metadata.parameters.first?.name, "optInPenetration")
        XCTAssertEqual(metadata.parameters.first?.defaultValue, .real(0.3))
        XCTAssertEqual(metadata.parameters.first?.bounds, .real(0...3e37))
        XCTAssertTrue(metadata.supportsStreaming)
        XCTAssertEqual(try context.cdleveningstarLookback(penetration: 0), 12)
        XCTAssertEqual(try context.cdleveningstarLookback(penetration: 3e37), 12)
        XCTAssertEqual(try context.cdleveningstarDisplayShift(), 0)
        for invalid in [-1, 4e37, .nan, .infinity] {
            XCTAssertThrowsError(try context.cdleveningstar(
                open: [], high: [], low: [], close: [], penetration: invalid
            )) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInPenetration"))
            }
        }
    }
}

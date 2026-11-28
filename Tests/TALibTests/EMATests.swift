import TALib
import XCTest

final class EMATests: XCTestCase {
    func testExplicitRangeReseedsEMAAtItsLookback() throws {
        let context = CalculationContext.default
        let input: [Double] = [100, 10, 12, 20, 11]
        let full = try context.ema(input, period: 3)
        let late = try context.ema(input, period: 3, range: 3...4)

        XCTAssertEqual(full.outputOffset, 2)
        XCTAssertEqual(late.outputOffset, 3)
        XCTAssertEqual(late.values, [14, 12.5])
        XCTAssertNotEqual(full.values.last, late.values.last)
    }

    func testConfiguredAndAutomaticStabilizationDelayTheirOwnContexts() throws {
        let input = (0..<100).map { Double(($0 * 17) % 23) }
        let baseline = try CalculationContext.default.ema(input, period: 3)
        let configured = try Stabilization(bars: 2)

        for (setting, bars) in [(configured, 2), (.automaticPrecision4, 15), (.automaticPrecision8, 29)] {
            let context = CalculationContext(emaStabilization: setting)
            XCTAssertEqual(try context.emaLookback(period: 3), 2 + bars)
            let result = try context.ema(input, period: 3)
            XCTAssertEqual(result.outputOffset, 2 + bars)
            XCTAssertEqual(result.values.map(\.bitPattern), baseline.values.dropFirst(bars).map(\.bitPattern))
        }
        XCTAssertEqual(try CalculationContext.default.emaLookback(period: 3), 2)
    }

    func testConfiguredStreamKeepsWarmupRangeAndRecoversAfterRejectedUpdate() throws {
        let history: [Double] = [10, 12, 20, 8, 10]
        let configured = CalculationContext(emaStabilization: try Stabilization(bars: 2))
        let baseline = try CalculationContext.default.openEMA(history: history, period: 3)
        let filled = try configured.openEMAAndFill(history: history, period: 3)
        var stream = try configured.openEMA(history: history, period: 3)
        var copy = stream

        XCTAssertEqual(baseline.outputRange, 2...4)
        XCTAssertEqual(stream.outputRange, 4...4)
        XCTAssertEqual(filled.stream.outputRange, stream.outputRange)
        XCTAssertEqual(filled.result.outputOffset, 4)
        XCTAssertEqual(filled.result.values, [10.5])
        XCTAssertEqual(stream.value, 10.5)
        XCTAssertEqual(try stream.peek(17), 13.75)
        XCTAssertEqual(try stream.peek(9), 9.75)
        XCTAssertEqual(try stream.peek(17), 13.75)
        for observation in [Double.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try stream.update(observation)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 5))
            }
            XCTAssertThrowsError(try stream.peek(observation)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 5))
            }
        }
        XCTAssertEqual(stream.value, 10.5)
        XCTAssertEqual(stream.outputRange, 4...4)
        XCTAssertEqual(try stream.update(17), 13.75)
        XCTAssertEqual(try copy.update(9), 9.75)
        XCTAssertEqual(try stream.update(5), 9.375)
        XCTAssertEqual(copy.value, 9.75)

        XCTAssertThrowsError(try configured.openEMA(history: Array(history.prefix(4)), period: 3)) {
            XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: 5, actual: 4))
        }
    }

    func testDynamicEMAUsesCanonicalMetadataAndTheContextSettings() throws {
        let context = CalculationContext(emaStabilization: try Stabilization(bars: 1))
        let metadata = try XCTUnwrap(context.metadata(for: "EMA"))
        XCTAssertEqual(metadata.name, "Exponential Moving Average")
        XCTAssertEqual(metadata.inputs.map(\.name), ["inReal"])
        XCTAssertEqual(metadata.outputs.map(\.name), ["outReal"])
        XCTAssertEqual(metadata.parameters.first?.defaultValue, .integer(30))
        XCTAssertEqual(metadata.parameters.first?.bounds, .integer(1...100_000))
        XCTAssertTrue(metadata.supportsStreaming)
        XCTAssertNil(context.metadata(for: "ema"))
        XCTAssertEqual(try context.emaDisplayShift(period: 3), 0)

        let input: [Double] = [10, 12, 20, 8, 10]
        let result = try context.calculate(
            "EMA", inputs: ["inReal": .real(input)], parameters: ["optInTimePeriod": .integer(3)]
        )
        XCTAssertEqual(result.outputOffset, 3)
        XCTAssertEqual(result.values, ["outReal": .real([11, 10.5])])
    }

    // The period-one identity in upstream test_period_boundary.c and test_auto_stabilization.c.
    func testPeriodOnePreservesSignedZeroWithFixedAndAutomaticWarmup() throws {
        let input: [Double] = [4, -0.0, 7]
        let fixed = CalculationContext(emaStabilization: try Stabilization(bars: 1))
        XCTAssertEqual(try fixed.emaLookback(period: 1), 1)
        let result = try fixed.ema(input, period: 1)
        XCTAssertEqual(result.outputOffset, 1)
        XCTAssertEqual(result.values.map(\.bitPattern), input.dropFirst().map(\.bitPattern))
        var stream = try fixed.openEMA(history: Array(input.prefix(2)), period: 1)
        XCTAssertEqual(stream.value.bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try stream.peek(0).bitPattern, 0)
        XCTAssertEqual(try stream.update(-0.0).bitPattern, (-0.0).bitPattern)

        for stabilization in [Stabilization.automaticPrecision4, .automaticPrecision8] {
            let context = CalculationContext(emaStabilization: stabilization)
            XCTAssertEqual(try context.emaLookback(period: 1), 0)
            let filled = try context.openEMAAndFill(history: input, period: 1)
            XCTAssertEqual(filled.stream.outputRange, 0...2)
            XCTAssertEqual(filled.result.values.map(\.bitPattern), input.map(\.bitPattern))
        }
    }

    func testDefaultLookbackAndInvalidEMAInput() throws {
        let context = CalculationContext.default
        XCTAssertEqual(try context.emaLookback(), 29)
        XCTAssertEqual(try context.emaLookback(period: 100_000), 99_999)
        let ceiling = CalculationContext(emaStabilization: try Stabilization(bars: 100_000_000))
        XCTAssertEqual(try ceiling.emaLookback(period: 100_000), 100_099_999)
        for count in [-1, 100_000_001] {
            XCTAssertThrowsError(try Stabilization(bars: count)) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "stabilization"))
            }
        }
        for period in [0, 100_001] {
            XCTAssertThrowsError(try context.emaLookback(period: period)) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
            }
        }
        XCTAssertNil(try context.ema([]).outputOffset)
        XCTAssertTrue(try context.ema([1, 2], period: 3).values.isEmpty)
        XCTAssertThrowsError(try context.ema([1, 2], range: -1...1)) {
            XCTAssertEqual($0 as? CalculationError, .invalidStartIndex(-1))
        }
        XCTAssertThrowsError(try context.ema([1, 2], range: 0...2)) {
            XCTAssertEqual($0 as? CalculationError, .invalidEndIndex(2))
        }
        XCTAssertThrowsError(try context.openEMA(history: [1, .nan, 3], period: 3)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 1))
        }
    }
}

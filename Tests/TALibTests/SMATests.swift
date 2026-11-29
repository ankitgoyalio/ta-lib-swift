import TALib
import XCTest

final class SMATests: XCTestCase {
    let context = CalculationContext.default

    func testDefaultPeriodAndOffset() throws {
        let result = try context.sma((1...31).map(Double.init))
        XCTAssertEqual(result.outputOffset, 29)
        XCTAssertEqual(result.values, [15.5, 16.5])
    }

    func testStreamPeeksCopiesAndRetries() throws {
        var stream = try context.openSMA(history: [1, 2, 3, 4], period: 3)
        XCTAssertEqual(stream.value, 3)
        XCTAssertEqual(try stream.peek(11), 6)
        XCTAssertEqual(try stream.peek(5), 4)
        XCTAssertEqual(stream.value, 3)

        var copy = stream
        XCTAssertThrowsError(try stream.update(.infinity)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 4))
        }
        XCTAssertEqual(try stream.update(5), 4)
        XCTAssertEqual(try copy.update(11), 6)
        XCTAssertEqual(try stream.update(6), 5)
    }

    func testCanonicalMetadataAndDynamicBatch() throws {
        let metadata = try XCTUnwrap(context.metadata(for: "SMA"))
        XCTAssertEqual(metadata.identifier, "SMA")
        XCTAssertEqual(metadata.parameters.first?.defaultValue, .integer(30))
        XCTAssertEqual(metadata.parameters.first?.bounds, .integer(1...100_000))
        XCTAssertTrue(metadata.supportsStreaming)
        let series: [Double] = [1, 2, 3, 4]
        let typed = try context.sma(series, period: 2, range: 2...3)
        let dynamic = try context.calculate(
            "SMA", inputs: ["inReal": .real(series)],
            parameters: ["optInTimePeriod": .integer(2)], range: 2...3
        )
        XCTAssertEqual(dynamic.outputOffset, typed.outputOffset)
        XCTAssertEqual(dynamic.values, ["outReal": .real(typed.values)])
        XCTAssertThrowsError(try context.sma(series, period: 0)) {
            XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
        }
        XCTAssertThrowsError(try context.calculate(
            "SMA", inputs: ["inReal": .real(series)], parameters: ["optInTimePeriod": .integer(0)]
        )) {
            XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
        }
    }

    func testExplicitRangeUsesPrecedingObservations() throws {
        let input: [Double] = [12, 3, 9, 21, 6]
        let result = try context.sma(input, period: 3, range: 3...4)
        XCTAssertEqual(result.outputOffset, 3)
        XCTAssertEqual(result.values, [11, 12])
    }

    func testValidEmptyBatchHasNoOffset() throws {
        for result in [
            try context.sma([]),
            try context.sma([1, 2], period: 3),
            try context.sma([1, 2, 3, 4], period: 3, range: 0...1),
        ] {
            XCTAssertNil(result.outputOffset)
            XCTAssertTrue(result.values.isEmpty)
        }
    }

    func testLookbackDisplayShiftAndPeriodBounds() throws {
        XCTAssertEqual(try context.smaLookback(), 29)
        XCTAssertEqual(try context.smaLookback(period: 1), 0)
        XCTAssertEqual(try context.smaLookback(period: 100_000), 99_999)
        XCTAssertEqual(try context.smaDisplayShift(), 0)
        XCTAssertEqual(try context.sma([3, 7, 2], period: 1).values, [3, 7, 2])
        XCTAssertThrowsError(try context.smaDisplayShift(period: 100_001)) {
            XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
        }
    }

    func testExplicitRangeAndObservationValidation() throws {
        XCTAssertThrowsError(try context.sma([1, 2], range: -1...1)) {
            XCTAssertEqual($0 as? CalculationError, .invalidStartIndex(-1))
        }
        XCTAssertThrowsError(try context.sma([1, 2], range: 0...2)) {
            XCTAssertEqual($0 as? CalculationError, .invalidEndIndex(2))
        }
        XCTAssertThrowsError(try context.sma([1, .nan], period: 1, range: 0...0)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 1))
        }
    }

    func testOpeningRequiresFiniteWarmupHistory() throws {
        XCTAssertThrowsError(try context.openSMA(history: [1, 2], period: 3)) {
            XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: 3, actual: 2))
        }
        XCTAssertThrowsError(try context.openSMA(history: [1, .nan, 3], period: 3)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 1))
        }
    }

    // Adapted from sf_sma in the pinned reference's test_stream_finite.c.
    func testStreamRejectsNonFiniteUpdateAndPeekWithoutChangingFollowingResult() throws {
        let history = (0..<40).map { 100 + Double($0) / 3 }
        for observation in [Double.nan, .infinity, -.infinity] {
            var subject = try context.openSMA(history: history, period: 10)
            var control = try context.openSMA(history: history, period: 10)
            let expectedError = CalculationError.nonFiniteInput(series: "inReal", index: 40)

            XCTAssertThrowsError(try subject.update(observation)) {
                XCTAssertEqual($0 as? CalculationError, expectedError)
            }
            XCTAssertThrowsError(try subject.peek(observation)) {
                XCTAssertEqual($0 as? CalculationError, expectedError)
            }
            XCTAssertEqual(subject.outputRange, control.outputRange)
            XCTAssertEqual(try subject.update(115).bitPattern, try control.update(115).bitPattern)
        }
    }
}

import TALib
import XCTest

final class StatisticalTests: XCTestCase {
    private let context = CalculationContext.default

    func testStandardDeviationRetainsSmallSpreadAndReanchorsAfterAnOutlierExpires() throws {
        let input = [1e8, 1e8 + 0.0001, 1e8 - 0.0001, 1e14, 1e8, 1e8, 1e8, 1e8 + 0.0001]
        let result = try context.calculate(
            "STDDEV", inputs: ["inReal": .real(input)],
            parameters: ["optInTimePeriod": .integer(3), "optInNbDev": .real(-2)],
            range: 2...7
        )
        // Hexadecimal results from TA_STDDEV in the pinned C reference.
        let expected: [Double] = [
            -0x1.5678230a278dep-13, -0x1.56fdd8ba3cd8bp+46,
            -0x1.56fdd8ba3cd8bp+46, -0x1.56fdd8ba3cd8bp+46,
            -0x0p+0, -0x1.8b73104b4b9b1p-14,
        ]
        guard case .real(let values) = result.values["outReal"] else {
            return XCTFail("Expected real-valued standard deviations")
        }
        XCTAssertEqual(result.outputOffset, 2)
        XCTAssertEqual(values.map(\.bitPattern), expected.map(\.bitPattern))
    }
}

extension StatisticalTests {
    func testStandardDeviationStreamKeepsItsVarianceStateOnPeekAndRejection() throws {
        let history = [1e8, 1e8 + 0.0001, 1e8 - 0.0001, 1e14, 1e8, 1e8]
        let opened = try context.openSTDDEVAndFill(history: history, period: 3, nbDev: -2)
        var stream = opened.stream
        var copy = stream
        let expected: [Double] = [
            -0x1.5678230a278dep-13, -0x1.56fdd8ba3cd8bp+46,
            -0x1.56fdd8ba3cd8bp+46, -0x1.56fdd8ba3cd8bp+46,
        ]
        XCTAssertEqual(opened.result.outputOffset, 2)
        XCTAssertEqual(opened.result.values.map(\.bitPattern), expected.map(\.bitPattern))
        XCTAssertEqual(try stream.peek(1e8).bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try stream.peek(1e8).bitPattern, (-0.0).bitPattern)
        XCTAssertThrowsError(try stream.update(.infinity)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 6))
        }
        XCTAssertEqual(stream.outputRange, 2...5)
        XCTAssertEqual(stream.value.bitPattern, expected.last?.bitPattern)
        XCTAssertEqual(try stream.update(1e8).bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try stream.update(1e8 + 0.0001).bitPattern, (-0x1.8b73104b4b9b1p-14).bitPattern)
        XCTAssertEqual(try copy.update(1e14).bitPattern, (-0x1.56fdd8ba3cd8bp+46).bitPattern)
        XCTAssertEqual(copy.outputRange, 2...6)
    }

    func testPercentileNearestRankAtExactFractionsAndSignedZeroTies() throws {
        // Pinned test_percentile.c separates ceil((P * N) / 100) from ceil((P / 100) * N).
        let ascending = (1...102).map(Double.init)
        let result = try context.percentile(ascending, period: 100, percentile: 7, range: 100...101)
        XCTAssertEqual(result.outputOffset, 100)
        XCTAssertEqual(result.values, [8, 9])

        let ties: [Double] = [-0.0, 0.0, 0.0, -0.0, 0.0]
        let batch = try context.percentile(ties, period: 3, percentile: 0)
        XCTAssertEqual(batch.outputOffset, 2)
        XCTAssertEqual(batch.values.map(\.bitPattern), [-0.0, 0.0, 0.0].map(\.bitPattern))

        var stream = try context.openPERCENTILE(history: [-0.0, 0.0, 0.0], period: 3, percentile: 0)
        XCTAssertEqual(stream.value.bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try stream.peek(-0.0).bitPattern, 0.0.bitPattern)
        XCTAssertEqual(try stream.update(-0.0).bitPattern, 0.0.bitPattern)
        XCTAssertEqual(try stream.update(0.0).bitPattern, 0.0.bitPattern)
        XCTAssertEqual(try stream.update(0.0).bitPattern, (-0.0).bitPattern)
    }

    func testMedianSelectsOddRankAndAveragesEvenRanks() throws {
        let input: [Double] = [8, 1, 5, 3, 7]
        let even = try context.median(input, period: 4, range: 3...4)
        XCTAssertEqual(even.outputOffset, 3)
        XCTAssertEqual(even.values, [4, 4])

        let largest = Double.greatestFiniteMagnitude
        XCTAssertEqual(try context.median([largest, largest, largest], period: 3).values, [largest])
        XCTAssertEqual(try context.median([largest, largest], period: 2).values, [.infinity])
    }

    func testPercentRankUsesThePrecedingWindowAndCountsOnlyStrictlyLowerValues() throws {
        let result = try context.percentrank(upstreamDailyClose, period: 3, range: 3...5)
        XCTAssertEqual(result.outputOffset, 3)
        // The rounded ta4j oracle adopted in pinned test_percentrank.c.
        XCTAssertEqual(result.values, [100, 0, 66.666666666666657])

        let equal = try context.percentrank([0.0, -0.0, 0.0, -0.0], period: 3)
        XCTAssertEqual(equal.outputOffset, 3)
        XCTAssertEqual(equal.values, [0.0])
    }

    func testRegressionVariantsKeepTheRequestedOffset() throws {
        let input: [Double] = [1e16, 3, 5, 7, 9, 11]
        XCTAssertEqual(try context.linearreg(input, period: 3, range: 3...5).outputOffset, 3)
        XCTAssertEqual(try context.linearreg(input, period: 3, range: 3...5).values, [7, 9, 11])
        XCTAssertEqual(try context.linearreg_slope(input, period: 3, range: 3...5).values, [2, 2, 2])
        XCTAssertEqual(try context.linearreg_intercept(input, period: 3, range: 3...5).values, [3, 5, 7])
        XCTAssertEqual(try context.tsf(input, period: 3, range: 3...5).values, [9, 11, 13])
        let angle = try context.linearreg_angle(input, period: 3, range: 3...5)
        XCTAssertEqual(angle.values.count, 3)
        for value in angle.values {
            XCTAssertEqual(value, 63.43494882292201, accuracy: 1e-13)
        }
        XCTAssertEqual(try context.tsfDisplayShift(period: 3), 0)
    }

    func testBetaUsesReturnsWhileCorrelationUsesLevels() throws {
        let x: [Double] = [0, 2, 6, 12, 24, 48]
        let beta = try context.beta(x, x, period: 3, range: 4...5)
        XCTAssertEqual(beta.outputOffset, 4)
        XCTAssertEqual(beta.values, [1, 0])

        let small: [Double] = [1e-8, 2e-8, 3e-8, 4e-8, 5e-8]
        let correl = try context.correl(small, small.map(-), period: 3, range: 3...4)
        XCTAssertEqual(correl.outputOffset, 3)
        XCTAssertEqual(correl.values, [-1, -1])
        XCTAssertThrowsError(try context.correl(small, [0, 1], period: 3, range: 2...4)) {
            XCTAssertEqual($0 as? CalculationError,
                           .misalignedInput(series: "inReal1", expectedCount: 5, actualCount: 2))
        }
    }

    func testKurtosisMatchesExcelExampleAndProducesNaNOnFlatInput() throws {
        let result = try context.kurtosis([3, 4, 5, 2, 3, 4, 5, 6, 4, 7], period: 10)
        XCTAssertEqual(result.outputOffset, 9)
        XCTAssertEqual(try XCTUnwrap(result.values.first), -0.151799637, accuracy: 5e-10)

        let flat = try context.openKURTOSISAndFill(history: [7, 7, 7, 7, 7], period: 4)
        XCTAssertEqual(flat.result.outputOffset, 3)
        XCTAssertEqual(flat.result.values.count, 2)
        XCTAssertTrue(flat.result.values.allSatisfy(\.isNaN))
        XCTAssertTrue(flat.stream.value.isNaN)
        XCTAssertTrue(try flat.stream.peek(7).isNaN)
    }

    func testStatisticsAreDiscoverableByCanonicalIdentifier() throws {
        let identifiers = [
            "BETA", "CORREL", "KURTOSIS", "LINEARREG", "LINEARREG_ANGLE", "LINEARREG_INTERCEPT",
            "LINEARREG_SLOPE", "MEDIAN", "PERCENTILE", "PERCENTRANK", "STDDEV", "TSF", "VAR",
        ]
        for identifier in identifiers {
            let metadata = try XCTUnwrap(context.metadata(for: identifier))
            XCTAssertEqual(metadata.group, "Statistic Functions")
            XCTAssertTrue(metadata.supportsStreaming)
        }
        XCTAssertEqual(try context.varLookback(period: 1), 0)
        XCTAssertEqual(try context.stddevLookback(period: 5), 4)
        let variance = try context.var([1, 2, 3], period: 1)
        XCTAssertEqual(variance.outputOffset, 0)
        XCTAssertEqual(variance.values, [0, 0, 0])
        XCTAssertThrowsError(try context.stddevLookback(period: 1)) {
            XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
        }
    }
}

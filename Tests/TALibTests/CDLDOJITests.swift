import TALib
import XCTest

final class CDLDOJITests: XCTestCase {
    let context = CalculationContext.default

    // Adapted from build_doji in the pinned test_candlestick.c.
    func testDefaultThresholdIncludesEquality() throws {
        let open = Array(repeating: 100.0, count: 11)
        let high = Array(repeating: 105.0, count: 11)
        let low = Array(repeating: 95.0, count: 11)
        let primer = Array(repeating: 102.0, count: 10)
        for (close, expected) in [(100.0, 100), (102.0, 0), (101.0, 100)] {
            let result = try context.cdldoji(open: open, high: high, low: low, close: primer + [close])
            XCTAssertEqual(result.outputOffset, 10)
            XCTAssertEqual(result.values, [expected])
        }
    }

    // Adapted from test_candle_precision in the pinned test_variants.c.
    func testHighLowThresholdUsesDoublePrecision() throws {
        var open = Array(repeating: 1_000.0, count: 11)
        var high = open, low = open, close = open
        high[9] = 1_073_741_824
        low[9] = 31
        open[10] = 0
        low[10] = 0
        high[10] = 10_737_418
        close[10] = 10_737_418

        let result = try context.cdldoji(open: open, high: high, low: low, close: close, range: 10...10)
        XCTAssertEqual(result.outputOffset, 10)
        XCTAssertEqual(result.values, [0])
    }

    func testMetadataAndDynamicBatchExposeCanonicalIntegerOutput() throws {
        let metadata = try XCTUnwrap(context.metadata(for: "CDLDOJI"))
        XCTAssertEqual(metadata.identifier, "CDLDOJI")
        XCTAssertEqual(metadata.group, "Pattern Recognition")
        XCTAssertEqual(metadata.inputs.map(\.name), ["inOpen", "inHigh", "inLow", "inClose"])
        XCTAssertEqual(metadata.inputs.map(\.kind), [.real, .real, .real, .real])
        XCTAssertEqual(metadata.outputs.map(\.name), ["outInteger"])
        XCTAssertEqual(metadata.outputs.map(\.kind), [.integer])
        XCTAssertEqual(metadata.parameters, [])
        XCTAssertTrue(metadata.supportsStreaming)
        XCTAssertEqual(context.cdldojiLookback(), 10)
        XCTAssertEqual(context.cdldojiDisplayShift(), 0)

        let prices = Array(repeating: 100.0, count: 11)
        let inputs = Dictionary(uniqueKeysWithValues: metadata.inputs.map { ($0.name, NumericSeries.real(prices)) })
        let result = try context.calculate("CDLDOJI", inputs: inputs)
        XCTAssertEqual(result.outputOffset, 10)
        XCTAssertEqual(result.values, ["outInteger": .integer([100])])
        XCTAssertThrowsError(try context.calculate("CDLDOJI", inputs: inputs.filter { $0.key != "inLow" })) {
            XCTAssertEqual($0 as? CalculationError, .invalidInput(name: "inLow"))
        }
    }

    func testExplicitRangeAllowsUnequalTrailingLengthsAndUsesPrecedingCandles() throws {
        let setting = try CandleSetting(range: .highLow, averagePeriod: 2, factor: 0.5)
        let context = CalculationContext(candleSettings: CandleSettings(bodyDoji: setting))
        let open = [100.0, 100, 100, 100, 100]
        let high = [105.0, 101, 103, 105]
        let low = [95.0, 99, 97, 95]
        let close = [100.0, 100, 100, 102, 100, 100]
        XCTAssertThrowsError(try context.cdldoji(open: open, high: high, low: low, close: close)) {
            XCTAssertEqual($0 as? CalculationError, .misalignedInput(series: "inHigh", expectedCount: 5, actualCount: 4))
        }
        let result = try context.cdldoji(open: open, high: high, low: low, close: close, range: 3...3)
        XCTAssertEqual(result.outputOffset, 3)
        XCTAssertEqual(result.values, [100])
        XCTAssertThrowsError(try context.cdldoji(open: open, high: high, low: low, close: close, range: 3...4)) {
            XCTAssertEqual($0 as? CalculationError, .misalignedInput(series: "inHigh", expectedCount: 5, actualCount: 4))
        }
    }

    func testEmptyBatchAndInvalidHistory() throws {
        let empty = try context.cdldoji(open: [], high: [], low: [], close: [])
        let short = try context.cdldoji(open: [100], high: [101], low: [99], close: [100])
        XCTAssertNil(empty.outputOffset)
        XCTAssertEqual(empty.values, [])
        XCTAssertEqual(short, empty)
        XCTAssertThrowsError(try context.openCDLDOJI(open: [100], high: [101], low: [99], close: [100])) {
            XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: 11, actual: 1))
        }
        XCTAssertThrowsError(try context.openCDLDOJI(open: [100], high: [101], low: [99], close: [])) {
            XCTAssertEqual($0 as? CalculationError, .misalignedInput(series: "inClose", expectedCount: 1, actualCount: 0))
        }
    }

    func testBatchAndHistoryIdentifyNonFiniteSeriesAndIndex() throws {
        let prices = Array(repeating: 100.0, count: 11)
        var low = prices
        low[3] = .nan
        XCTAssertThrowsError(try context.cdldoji(open: prices, high: prices, low: low, close: prices, range: 10...10)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inLow", index: 3))
        }
        low[3] = -.infinity
        XCTAssertThrowsError(try context.openCDLDOJI(open: prices, high: prices, low: low, close: prices)) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inLow", index: 3))
        }
    }

    func testCandleSettingValidatesPeriodAndFactor() throws {
        for period in [-1, 100_000_001] {
            XCTAssertThrowsError(try CandleSetting(range: .highLow, averagePeriod: period, factor: 0.1)) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "averagePeriod"))
            }
        }
        for factor in [-1, .nan, .infinity] {
            XCTAssertThrowsError(try CandleSetting(range: .highLow, averagePeriod: 10, factor: factor)) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "factor"))
            }
        }
        let limit = try CandleSetting(range: .highLow, averagePeriod: 100_000_000, factor: .greatestFiniteMagnitude)
        XCTAssertEqual(CalculationContext(candleSettings: CandleSettings(bodyDoji: limit)).cdldojiLookback(), 100_000_000)
    }

    // Adapted from sf_cdldoji in the pinned test_stream_finite.c.
    func testRejectedBarsPreserveTheFollowingStreamResult() throws {
        let prices = Array(repeating: 100.0, count: 40)
        for invalid in [Double.nan, .infinity, -.infinity] {
            var subject = try context.openCDLDOJI(open: prices, high: prices, low: prices, close: prices)
            var control = subject
            XCTAssertThrowsError(try subject.update(open: invalid, high: 105, low: 95, close: 100)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inOpen", index: 40))
            }
            XCTAssertThrowsError(try subject.peek(open: 100, high: 105, low: 95, close: invalid)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inClose", index: 40))
            }
            XCTAssertEqual(subject.outputRange, control.outputRange)
            XCTAssertEqual(subject.value, control.value)
            XCTAssertEqual(
                try subject.update(open: 100, high: 105, low: 95, close: 100),
                try control.update(open: 100, high: 105, low: 95, close: 100)
            )
        }
    }

    @MainActor
    func testSettingsCanRunConcurrentlyAndStayWithOpenStreams() async throws {
        let standard = context
        let bodyDoji = try CandleSetting(range: .shadows, averagePeriod: 0, factor: 0.25)
        let custom = CalculationContext(candleSettings: CandleSettings(bodyDoji: bodyDoji))
        let prices = Array(repeating: 100.0, count: 11)
        async let standardStream = standard.openCDLDOJI(open: prices, high: prices, low: prices, close: prices)
        async let customStream = custom.openCDLDOJI(open: prices, high: prices, low: prices, close: prices)
        var (a, b) = try await (standardStream, customStream)

        XCTAssertEqual(a.outputRange, 10...10)
        XCTAssertEqual(b.outputRange, 0...10)
        XCTAssertEqual(try a.peek(open: 100, high: 105, low: 95, close: 101), 0)
        XCTAssertEqual(try b.peek(open: 100, high: 105, low: 95, close: 101), 100)
        XCTAssertEqual(try b.peek(open: 100, high: 105, low: 95, close: 102), 0)
        XCTAssertEqual(try b.update(open: 100, high: 105, low: 95, close: 101), 100)
        XCTAssertEqual(try a.update(open: 100, high: 105, low: 95, close: 101), 0)
        let nextClose = Array(prices.dropLast()) + [101]
        async let standardBatch = standard.cdldoji(open: prices, high: prices, low: prices, close: nextClose)
        async let customBatch = custom.cdldoji(open: prices, high: [105], low: [95], close: [101], range: 0...0)
        let (first, second) = try await (standardBatch, customBatch)
        XCTAssertEqual(first.values, [0])
        XCTAssertEqual(second.values, [100])
    }

    func testStreamCopyKeepsItsOwnRollingHistory() throws {
        let setting = try CandleSetting(range: .highLow, averagePeriod: 1, factor: 0.1)
        let context = CalculationContext(candleSettings: CandleSettings(bodyDoji: setting))
        var stream = try context.openCDLDOJI(open: [100, 100], high: [105, 105], low: [95, 95], close: [100, 100])
        var copy = stream
        XCTAssertEqual(try stream.update(open: 100, high: 110, low: 90, close: 100), 100)
        XCTAssertEqual(try copy.update(open: 100, high: 101, low: 99, close: 100), 100)
        XCTAssertEqual(try stream.peek(open: 100, high: 105, low: 95, close: 101), 100)
        XCTAssertEqual(try copy.peek(open: 100, high: 105, low: 95, close: 101), 0)
    }
}

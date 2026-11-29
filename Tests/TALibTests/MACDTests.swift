import TALib
import XCTest

final class MACDTests: XCTestCase {
    // Classic MACD rows from the pinned test_macd.c.
    func testDefaultMACDAlignsAllThreeSeriesAndAcceptsInvertedPeriods() throws {
        let context = CalculationContext.default
        let result = try context.macd(upstreamDailyClose)
        XCTAssertEqual(try context.macdLookback(), 33)
        XCTAssertEqual(result.outputOffset, 33)
        XCTAssertEqual(result.values.line.count, 219)
        XCTAssertEqual(result.values.signal.count, 219)
        XCTAssertEqual(result.values.histogram.count, 219)
        XCTAssertEqual(try XCTUnwrap(result.values.line.first), -1.9738, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result.values.signal.first), -2.7071, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(result.values.histogram.first), 0.7333, accuracy: 0.0001)
        XCTAssertEqual(result, try context.macd(upstreamDailyClose, fastPeriod: 26, slowPeriod: 12))
    }

    // Signed-zero probe from the pinned test_period_boundary.c.
    func testSignalPeriodOneCopiesTheLineAndStreamCopiesAdvanceIndependently() throws {
        let context = CalculationContext.default
        var input = Array(repeating: 0.0, count: 65)
        input[60] = 5 * Double.leastNonzeroMagnitude
        input[61] = -input[60]
        let result = try context.macd(input, signalPeriod: 1)
        let offset = try XCTUnwrap(result.outputOffset)
        XCTAssertEqual(offset, 25)
        XCTAssertEqual(result.values.line[61 - offset].bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(result.values.signal.map(\.bitPattern), result.values.line.map(\.bitPattern))
        XCTAssertTrue(result.values.histogram.allSatisfy { $0.bitPattern == 0 })

        let history = Array(input.prefix(61))
        let filled = try context.openMACDAndFill(history: history, signalPeriod: 1)
        var stream = try context.openMACD(history: history, signalPeriod: 1)
        var copy = stream
        XCTAssertEqual(filled.result, try context.macd(history, signalPeriod: 1))
        XCTAssertEqual(filled.stream.value, stream.value)
        XCTAssertEqual(stream.outputRange, 25...60)
        let before = stream.value
        let preview = try stream.peek(input[61])
        XCTAssertEqual(preview.signal.bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(preview.histogram.bitPattern, 0)
        XCTAssertNotEqual(try stream.peek(1), preview)
        XCTAssertEqual(try stream.peek(input[61]).signal.bitPattern, preview.signal.bitPattern)

        for observation in [Double.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try stream.update(observation)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 61))
            }
            XCTAssertThrowsError(try stream.peek(observation)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 61))
            }
        }
        XCTAssertEqual(stream.outputRange, 25...60)
        XCTAssertEqual(stream.value, before)
        XCTAssertEqual(try stream.update(input[61]).signal.bitPattern, preview.signal.bitPattern)
        XCTAssertEqual(stream.outputRange, 25...61)
        XCTAssertEqual(copy.outputRange, 25...60)
        XCTAssertNotEqual(try copy.update(1), stream.value)
    }

    func testSignalPeriodOneAlignsWithTheSmoothedMACDLine() throws {
        let context = CalculationContext.default
        let unsmoothed = try context.macd(upstreamDailyClose, signalPeriod: 1)
        let smoothed = try context.macd(upstreamDailyClose, signalPeriod: 2)
        XCTAssertEqual(unsmoothed.outputOffset, 25)
        XCTAssertEqual(smoothed.outputOffset, 26)
        XCTAssertEqual(unsmoothed.values.line.dropFirst().map(\.bitPattern), smoothed.values.line.map(\.bitPattern))

        let stabilized = CalculationContext(emaStabilization: try Stabilization(bars: 3))
        let full = try stabilized.macd(upstreamDailyClose, signalPeriod: 1)
        let ranged = try stabilized.macd(upstreamDailyClose, signalPeriod: 1, range: 120...125)
        XCTAssertEqual(full.outputOffset, 31)
        XCTAssertEqual(ranged.outputOffset, 120)
        for result in [unsmoothed, full, ranged] {
            XCTAssertEqual(result.values.signal.map(\.bitPattern), result.values.line.map(\.bitPattern))
            XCTAssertTrue(result.values.histogram.allSatisfy { $0.bitPattern == 0 })
        }
    }

    func testPeriodOneSignalPreservesTheReferenceSeedAtNegativeZero() throws {
        let context = CalculationContext.default
        var input = Array(repeating: 0.0, count: 26)
        input[0] = Double.leastNonzeroMagnitude
        input[25] = -input[0]
        let result = try context.macd(input, signalPeriod: 1)
        let stream = try context.openMACD(history: input, signalPeriod: 1)
        XCTAssertEqual(result.outputOffset, 25)
        for (batch, streamed, expected) in [
            (result.values.line, stream.value.line, -0.0),
            (result.values.signal, stream.value.signal, 0.0),
            (result.values.histogram, stream.value.histogram, -0.0),
        ] {
            XCTAssertEqual(batch.map(\.bitPattern), [expected.bitPattern])
            XCTAssertEqual(streamed.bitPattern, expected.bitPattern)
        }
    }

    func testDynamicMACDExposesCanonicalNamesAndSharesTypedValidation() throws {
        let context = CalculationContext(emaStabilization: try Stabilization(bars: 3))
        let metadata = try XCTUnwrap(context.metadata(for: "MACD"))
        XCTAssertTrue(CalculationContext.functions.contains(metadata))
        XCTAssertNil(context.metadata(for: "macd"))
        XCTAssertEqual(metadata.name, "Moving Average Convergence/Divergence")
        XCTAssertEqual(metadata.group, "Momentum Indicators")
        XCTAssertEqual(metadata.inputs.map(\.name), ["inReal"])
        XCTAssertEqual(metadata.inputs.map(\.kind), [.real])
        XCTAssertEqual(metadata.outputs.map(\.name), ["outMACD", "outMACDSignal", "outMACDHist"])
        XCTAssertEqual(metadata.outputs.map(\.kind), [.real, .real, .real])
        XCTAssertEqual(metadata.parameters.map(\.name), ["optInFastPeriod", "optInSlowPeriod", "optInSignalPeriod"])
        XCTAssertEqual(metadata.parameters.map(\.displayName), ["Fast Period", "Slow Period", "Signal Period"])
        XCTAssertEqual(metadata.parameters.map(\.defaultValue), [.integer(12), .integer(26), .integer(9)])
        XCTAssertEqual(metadata.parameters.map(\.bounds), [
            .integer(2...100_000), .integer(2...100_000), .integer(1...100_000),
        ])
        XCTAssertTrue(metadata.supportsStreaming)
        XCTAssertEqual(try context.macdDisplayShift(), 0)

        let inputs: [String: NumericSeries] = ["inReal": .real(upstreamDailyClose)]
        let typed = try context.macd(upstreamDailyClose, range: 70...85)
        let dynamic = try context.calculate("MACD", inputs: inputs, range: 70...85)
        XCTAssertEqual(typed.outputOffset, 70)
        XCTAssertEqual(dynamic.outputOffset, typed.outputOffset)
        XCTAssertEqual(dynamic.values, [
            "outMACD": .real(typed.values.line),
            "outMACDSignal": .real(typed.values.signal),
            "outMACDHist": .real(typed.values.histogram),
        ])
        let swapped = try context.calculate(
            "MACD", inputs: inputs, parameters: ["optInFastPeriod": .integer(26), "optInSlowPeriod": .integer(12)],
            range: 70...85
        )
        XCTAssertEqual(swapped, dynamic)

        let badSignal = CalculationError.invalidParameter(name: "optInSignalPeriod")
        XCTAssertThrowsError(try context.macd(upstreamDailyClose, signalPeriod: 0)) {
            XCTAssertEqual($0 as? CalculationError, badSignal)
        }
        for invalid in [ParameterValue.integer(0), .integer(100_001), .real(9)] {
            XCTAssertThrowsError(try context.calculate("MACD", inputs: inputs, parameters: ["optInSignalPeriod": invalid])) {
                XCTAssertEqual($0 as? CalculationError, badSignal)
            }
        }
        XCTAssertThrowsError(try context.calculate("MACD", inputs: ["inReal": .integer([1, 2])])) {
            XCTAssertEqual($0 as? CalculationError, .invalidInput(name: "inReal"))
        }
    }

    // Exact samples from pinned TA_MACD, on the reference close series.
    func testStabilizationAndExplicitRangeMatchPinnedSeedPlacement() throws {
        let settings: [(Stabilization, Int, [Double], [Double])] = [
            (.none, 7,
             [-0x1.0c8e627fc19p-1, -0x1.8740da740d98p-2, -0x1.23b7d516eb1p-3],
             [0x1.2a5ca5ca5ca8p-1, 0x1.277777777778p-1, 0x1.7297297298p-8]),
            (try Stabilization(bars: 3), 13,
             [-0x1.8e0828cd851p+0, -0x1.7243d86d0a218p-2, -0x1.317732b24287ap+0],
             [0x1.0148f475d99cp+0, 0x1.29dae628ab75cp+0, -0x1.448f8d968ecep-3]),
            (.automaticPrecision4, 52,
             [-0x1.263e95351dcp+1, -0x1.9c0952bec42eap+0, -0x1.60e7af56eea2cp-1],
             [0x1.e2e2102af3cp-1, 0x1.14758ca003a19p+0, -0x1.182424544e0c8p-3]),
            (.automaticPrecision8, 93,
             [0x1.741ea7f8fbd4p+1, 0x1.b06280a26dd87p+1, -0x1.e21ec54b90238p-2],
             [0x1.e2e218d4708p-1, 0x1.14759a97e2d22p+0, -0x1.1824716d5491p-3]),
        ]
        let input = Array(upstreamDailyClose.prefix(122))
        for (stabilization, offset, first, rangedFirst) in settings {
            let context = CalculationContext(emaStabilization: stabilization)
            XCTAssertEqual(try context.macdLookback(fastPeriod: 2, slowPeriod: 7, signalPeriod: 2), offset)
            let batch = try context.macd(input, fastPeriod: 2, slowPeriod: 7, signalPeriod: 2)
            let ranged = try context.macd(input, fastPeriod: 2, slowPeriod: 7, signalPeriod: 2, range: 120...121)
            XCTAssertEqual(batch.outputOffset, offset)
            XCTAssertEqual(ranged.outputOffset, 120)
            XCTAssertEqual(ranged.values.line.count, 2)
            for (series, expected) in [(batch.values, first), (ranged.values, rangedFirst)] {
                let point = try [series.line, series.signal, series.histogram].map { try XCTUnwrap($0.first).bitPattern }
                XCTAssertEqual(point, expected.map(\.bitPattern))
            }
            let shortHistory = Array(input.prefix(offset))
            XCTAssertThrowsError(try context.openMACD(history: shortHistory, fastPeriod: 2, slowPeriod: 7, signalPeriod: 2)) {
                XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: offset + 1, actual: offset))
            }
            let filled = try context.openMACDAndFill(history: input, fastPeriod: 2, slowPeriod: 7, signalPeriod: 2)
            XCTAssertEqual(filled.result, batch)
            XCTAssertEqual(filled.stream.outputRange, offset...121)
        }
    }

    func testEmptyResultsAndInvalidMACDInputs() throws {
        let context = CalculationContext.default
        XCTAssertEqual(try context.macdLookback(fastPeriod: 2, slowPeriod: 7, signalPeriod: 1), 6)
        XCTAssertEqual(try context.macdLookback(fastPeriod: 100_000, signalPeriod: 100_000), 199_998)
        for result in [
            try context.macd([]),
            try context.macd([1, 2, 3]),
            try context.macd(upstreamDailyClose, range: 1...3),
        ] {
            XCTAssertNil(result.outputOffset)
            XCTAssertEqual(result.values.line, [])
            XCTAssertEqual(result.values.signal, [])
            XCTAssertEqual(result.values.histogram, [])
        }
        for (fast, slow, signal, name) in [
            (1, 26, 9, "optInFastPeriod"), (12, 100_001, 9, "optInSlowPeriod"), (12, 26, 0, "optInSignalPeriod"),
        ] {
            XCTAssertThrowsError(try context.macdLookback(fastPeriod: fast, slowPeriod: slow, signalPeriod: signal)) {
                XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: name))
            }
        }
        XCTAssertThrowsError(try context.macd([1, 2], range: -1...1)) {
            XCTAssertEqual($0 as? CalculationError, .invalidStartIndex(-1))
        }
        XCTAssertThrowsError(try context.macd([1, 2], range: 0...2)) {
            XCTAssertEqual($0 as? CalculationError, .invalidEndIndex(2))
        }
        XCTAssertThrowsError(try context.macd([1, .nan, 3])) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 1))
        }
        XCTAssertThrowsError(try context.openMACDAndFill(history: [1, .infinity, 3])) {
            XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: "inReal", index: 1))
        }
    }
}

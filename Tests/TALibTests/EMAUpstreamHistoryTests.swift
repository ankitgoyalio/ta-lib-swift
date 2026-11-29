import TALib
import XCTest

final class EMAUpstreamHistoryTests: XCTestCase {
    // EMA rows from test_ma.c, using the pinned reference close series.
    func testEMAReportsReferenceSamplesAndRanges() throws {
        let zero = CalculationContext.default
        let short = try zero.ema(upstreamDailyClose, period: 14, range: 1...1)
        XCTAssertNil(short.outputOffset)
        XCTAssertTrue(short.values.isEmpty)
        XCTAssertThrowsError(try zero.ema(upstreamDailyClose, period: 0)) {
            XCTAssertEqual($0 as? CalculationError, .invalidParameter(name: "optInTimePeriod"))
        }

        let cases: [(period: Int, bars: Int, start: Int, offset: Int, count: Int, samples: [Int: Double])] = [
            (2, 0, 0, 1, 251, [0: 93.15, 1: 93.96, 250: 108.21]),
            (10, 0, 0, 9, 243, [0: 93.22, 1: 93.75, 20: 86.46, 242: 108.97]),
            (2, 1, 0, 2, 250, [0: 93.969, 1: 94.720, 249: 108.216]),
            (10, 1, 0, 10, 242, [0: 93.753, 1: 94.389, 20: 86.243, 241: 108.975]),
            (2, 2, 0, 3, 249, [0: 94.720, 1: 94.093, 248: 108.216]),
            (10, 2, 0, 11, 241, [0: 94.389, 1: 95.136, 20: 86.403, 240: 108.975]),
            (10, 1, 249, 249, 3, [1: 109.017, 2: 108.809]),
            (10, 2, 249, 249, 3, [2: 108.875]),
            (10, 3, 249, 249, 3, [2: 108.902]),
        ]
        for (period, bars, start, offset, count, samples) in cases {
            let context = CalculationContext(emaStabilization: try Stabilization(bars: bars))
            let result = try context.ema(upstreamDailyClose, period: period, range: start...251)
            XCTAssertEqual(result.outputOffset, offset)
            XCTAssertEqual(result.values.count, count)
            XCTAssertTrue(result.values.allSatisfy(\.isFinite))
            for (index, sample) in samples {
                XCTAssertLessThan(index, result.values.count)
                if index < result.values.count {
                    XCTAssertEqual(result.values[index], sample, accuracy: 0.01)
                }
            }
        }
    }
}

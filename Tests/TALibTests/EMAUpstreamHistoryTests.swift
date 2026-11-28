import TALib
import XCTest

final class EMAUpstreamHistoryTests: XCTestCase {
    // EMA rows from test_ma.c, using the pinned reference close series.
    func testEMAReportsReferenceSamplesAndRanges() throws {
        let zero = CalculationContext.default
        let short = try zero.ema(close, period: 14, range: 1...1)
        XCTAssertNil(short.outputOffset)
        XCTAssertTrue(short.values.isEmpty)
        XCTAssertThrowsError(try zero.ema(close, period: 0)) {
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
            let result = try context.ema(close, period: period, range: start...251)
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

    // TA_SREF_close_daily_ref_0_PRIV from the pinned reference's test_data.c.
    private let close: [Double] = [
        91.5, 94.815, 94.375, 95.095, 93.78, 94.625, 92.53, 92.75, 90.315, 92.47,
        96.125, 97.25, 98.5, 89.875, 91, 92.815, 89.155, 89.345, 91.625, 89.875,
        88.375, 87.625, 84.78, 83, 83.5, 81.375, 84.44, 89.25, 86.375, 86.25,
        85.25, 87.125, 85.815, 88.97, 88.47, 86.875, 86.815, 84.875, 84.19, 83.875,
        83.375, 85.5, 89.19, 89.44, 91.095, 90.75, 91.44, 89, 91, 90.5,
        89.03, 88.815, 84.28, 83.5, 82.69, 84.75, 85.655, 86.19, 88.94, 89.28,
        88.625, 88.5, 91.97, 91.5, 93.25, 93.5, 93.155, 91.72, 90, 89.69,
        88.875, 85.19, 83.375, 84.875, 85.94, 97.25, 99.875, 104.94, 106, 102.5,
        102.405, 104.595, 106.125, 106, 106.065, 104.625, 108.625, 109.315, 110.5, 112.75,
        123, 119.625, 118.75, 119.25, 117.94, 116.44, 115.19, 111.875, 110.595, 118.125,
        116, 116, 112, 113.75, 112.94, 116, 120.5, 116.62, 117, 115.25,
        114.31, 115.5, 115.87, 120.69, 120.19, 120.75, 124.75, 123.37, 122.94, 122.56,
        123.12, 122.56, 124.62, 129.25, 131, 132.25, 131, 132.81, 134, 137.38,
        137.81, 137.88, 137.25, 136.31, 136.25, 134.63, 128.25, 129, 123.87, 124.81,
        123, 126.25, 128.38, 125.37, 125.69, 122.25, 119.37, 118.5, 123.19, 123.5,
        122.19, 119.31, 123.31, 121.12, 123.37, 127.37, 128.5, 123.87, 122.94, 121.75,
        124.44, 122, 122.37, 122.94, 124, 123.19, 124.56, 127.25, 125.87, 128.86,
        132, 130.75, 134.75, 135, 132.38, 133.31, 131.94, 130, 125.37, 130.13,
        127.12, 125.19, 122, 125, 123, 123.5, 120.06, 121, 117.75, 119.87,
        122, 119.19, 116.37, 113.5, 114.25, 110, 105.06, 107, 107.87, 107,
        107.12, 107, 91, 93.94, 93.87, 95.5, 93, 94.94, 98.25, 96.75,
        94.81, 94.37, 91.56, 90.25, 93.94, 93.62, 97, 95, 95.87, 94.06,
        94.62, 93.75, 98, 103.94, 107.87, 106.06, 104.5, 105, 104.19, 103.06,
        103.42, 105.27, 111.87, 116, 116.62, 118.28, 113.37, 109, 109.7, 109.25,
        107, 109.19, 110, 109.2, 110.12, 108, 108.62, 109.75, 109.81, 109,
        108.75, 107.87,
    ]
}

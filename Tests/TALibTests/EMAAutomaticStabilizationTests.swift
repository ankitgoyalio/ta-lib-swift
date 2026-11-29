import Foundation
import TALib
import XCTest

final class EMAAutomaticStabilizationTests: XCTestCase {
    // EMA's two-start convergence assertions from upstream test_auto_stabilization.c.
    func testAutomaticLevelsConvergeAcrossDifferentWarmupStarts() throws {
        let starts = [1, 2, 5, 33, 250, 1000]
        let baseline = CalculationContext.default
        let levels: [(setting: Stabilization, folds: Double)] = [
            (.automaticPrecision4, 10), (.automaticPrecision8, 19),
        ]
        for input in corpus() {
            for period in [2, 3, 30, 60] {
                let full = try baseline.ema(input, period: period)
                var tolerance = 1e-10
                var seedDifference = 0.0
                for start in starts {
                    let late = try baseline.ema(Array(input.dropFirst(start)), period: period)
                    let aligned = full.values.dropFirst(start)
                    XCTAssertEqual(aligned.count, late.values.count)
                    tolerance = max(tolerance, 1e-7 * (try XCTUnwrap(aligned.max()) - XCTUnwrap(aligned.min())))
                    seedDifference = max(seedDifference, try XCTUnwrap(zip(aligned, late.values).map { abs($0 - $1) }.max()))
                }
                XCTAssertGreaterThan(seedDifference, tolerance)

                for (setting, folds) in levels {
                    let context = CalculationContext(emaStabilization: setting)
                    let full = try context.ema(input, period: period)
                    var limit = exp(-(folds - 3)) * seedDifference
                    if setting == .automaticPrecision4 { limit = max(limit, tolerance) }

                    for start in starts {
                        let late = try context.ema(Array(input.dropFirst(start)), period: period)
                        XCTAssertEqual(full.outputOffset, late.outputOffset)
                        let aligned = full.values.dropFirst(start)
                        XCTAssertEqual(aligned.count, late.values.count)
                        XCTAssertGreaterThanOrEqual(aligned.count, 1024)
                        let difference = try XCTUnwrap(zip(aligned, late.values).map { abs($0 - $1) }.max())
                        XCTAssertLessThanOrEqual(difference, limit, "period \(period), start \(start), e-folds \(folds)")
                    }
                }
            }
        }
    }

    private func corpus() -> [[Double]] {
        (0..<3).map { series in
            var random = UInt32(12345 + 977 * series)
            var cents = 50_000
            func draw(_ span: Int) -> Int {
                random = random &* 1_664_525 &+ 1_013_904_223
                return Int((random >> 8) % UInt32(2 * span + 1)) - span
            }
            return (0..<8192).map { index in
                switch series {
                case 0: cents += draw(150)
                case 1: cents += (index / 1024 % 2 == 1 ? -40 : 40) + draw(60)
                default: cents += (index % 2 == 1 ? -120 : 120) + (index % 16 == 0 ? 3 : 0) + draw(4)
                }
                if cents < 20_000 { cents = 40_000 - cents }
                if cents > 90_000 { cents = 180_000 - cents }
                // The upstream corpus uses these draws to build high, low and volume.
                _ = draw(20)
                _ = draw(20)
                _ = draw(9000)
                return Double(cents) / 100
            }
        }
    }
}

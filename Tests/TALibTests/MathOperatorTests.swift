import TALib
import XCTest

final class MathOperatorTests: XCTestCase {
    let context = CalculationContext.default

    func testExtremaReturnAbsoluteIndicesAndMatchReferenceTies() throws {
        let input: [Double] = [5, 7, 7, 2, 2, 9]
        let batch = try context.minmaxindex(input, period: 3, range: 3...5)
        XCTAssertEqual(batch.outputOffset, 3)
        XCTAssertEqual(batch.values.minIdx, [3, 4, 4])
        XCTAssertEqual(batch.values.maxIdx, [2, 2, 5])
        let dynamic = try context.calculate(
            "MINMAXINDEX", inputs: ["inReal": .real(input)],
            parameters: ["optInTimePeriod": .integer(3)], range: 3...5
        )
        XCTAssertEqual(dynamic.outputOffset, 3)
        XCTAssertEqual(dynamic.values, ["outMinIdx": .integer([3, 4, 4]), "outMaxIdx": .integer([2, 2, 5])])

        let filled = try context.openMINMAXINDEXAndFill(history: Array(input.prefix(4)), period: 3)
        XCTAssertEqual(filled.result.outputOffset, 2)
        XCTAssertEqual(filled.result.values.maxIdx, [2, 2])
        var stream = filled.stream
        var copy = stream
        XCTAssertEqual(try stream.peek(2).minIdx, 4)
        XCTAssertEqual(try stream.update(2).minIdx, 4)
        XCTAssertEqual(try copy.update(10).maxIdx, 4)
        XCTAssertEqual(try stream.update(9).minIdx, 4)
    }

    // The reference batch block scan and the stream's cache rescan have
    // different signed-zero tie behavior.
    func testSignedZeroUsesTheMatchingExtremaTier() throws {
        let input = [0.0, -0.0]
        XCTAssertEqual(try context.max(input, period: 2).values.first?.bitPattern, (-0.0).bitPattern)
        var stream = try context.openMAX(history: input, period: 2)
        XCTAssertEqual(stream.value.bitPattern, 0.0.bitPattern)
        XCTAssertEqual(try stream.peek(-0.0).bitPattern, (-0.0).bitPattern)
        XCTAssertEqual(try stream.update(-0.0).bitPattern, (-0.0).bitPattern)
    }

    func testCumulativeAndRollingSumsSeedFromTheRequestedRange() throws {
        let input: [Double] = [8, 4, 1, 2, 3]
        let cumulative = try context.cumsum(input, range: 2...4)
        XCTAssertEqual(cumulative.outputOffset, 2)
        XCTAssertEqual(cumulative.values, [1, 3, 6])
        XCTAssertEqual(try context.sum(input, period: 3, range: 3...4).values, [7, 6])
        XCTAssertEqual(try context.avgdev([1, 4, 1], period: 3).values, [4.0 / 3.0])
    }
}

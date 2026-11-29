import TALib
import XCTest

final class ADDTests: XCTestCase {
    let context = CalculationContext.default

    func testExplicitRangeCanUseInputsWithDifferentTrailingLengths() throws {
        let result = try context.add([2, 3, 5], [7, 11, 13, 17], range: 1...2)
        XCTAssertEqual(result.outputOffset, 1)
        XCTAssertEqual(result.values, [14, 18])
    }

    func testCanonicalDynamicInputsAndEmptyRange() throws {
        let metadata = try XCTUnwrap(context.metadata(for: "ADD"))
        XCTAssertEqual(metadata.inputs.map(\.name), ["inReal0", "inReal1"])
        XCTAssertEqual(metadata.outputs.map(\.name), ["outReal"])
        XCTAssertTrue(metadata.supportsStreaming)
        XCTAssertEqual(context.addLookback(), 0)
        XCTAssertEqual(context.addDisplayShift(), 0)
        let empty = try context.add([], [])
        XCTAssertNil(empty.outputOffset)
        XCTAssertTrue(empty.values.isEmpty)
        let dynamic = try context.calculate(
            "ADD", inputs: ["inReal0": .real([2, 3, 5]), "inReal1": .real([7, 11, 13, 17])],
            range: 1...2
        )
        XCTAssertEqual(dynamic.outputOffset, 1)
        XCTAssertEqual(dynamic.values, ["outReal": .real([14, 18])])
        XCTAssertThrowsError(try context.add([2], [3, 4])) {
            XCTAssertEqual($0 as? CalculationError, .misalignedInput(series: "inReal1", expectedCount: 1, actualCount: 2))
        }
        XCTAssertThrowsError(try context.add([2, 3], [4], range: 0...1)) {
            XCTAssertEqual($0 as? CalculationError, .misalignedInput(series: "inReal1", expectedCount: 2, actualCount: 1))
        }
    }

    func testAlignedStreamRejectsBothNonFiniteObservationsBeforeUpdate() throws {
        let filled = try context.openADDAndFill([3, 5], [11, 13])
        XCTAssertEqual(filled.result.values, [14, 18])
        XCTAssertEqual(filled.result.outputOffset, 0)
        var stream = filled.stream
        var copy = stream
        XCTAssertEqual(try stream.peek(17, 19), 36)
        XCTAssertEqual(try stream.peek(7, 10), 17)
        XCTAssertEqual(try stream.peek(17, 19), 36)
        for (left, right, series) in [(Double.nan, 19.0, "inReal0"), (17.0, Double.infinity, "inReal1")] {
            XCTAssertThrowsError(try stream.update(left, right)) {
                XCTAssertEqual($0 as? CalculationError, .nonFiniteInput(series: series, index: 2))
            }
        }
        XCTAssertEqual(stream.outputRange, 0...1)
        XCTAssertEqual(stream.value, 18)
        XCTAssertEqual(try stream.update(17, 19), 36)
        XCTAssertEqual(try copy.update(7, 10), 17)
        XCTAssertEqual(stream.outputRange, 0...2)
        XCTAssertThrowsError(try context.openADD([], [])) {
            XCTAssertEqual($0 as? CalculationError, .insufficientHistory(required: 1, actual: 0))
        }
    }
}

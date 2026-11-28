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
}

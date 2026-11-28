import TALib
import XCTest

final class MathTransformTests: XCTestCase {
    let context = CalculationContext.default

    // Finite input can legitimately produce domain errors and overflow in libm.
    func testFiniteObservationsCanProduceNonFiniteResults() throws {
        let acos = try context.acos([-2, 0, 2])
        XCTAssertEqual(acos.outputOffset, 0)
        XCTAssertTrue(acos.values[0].isNaN)
        XCTAssertEqual(acos.values[1], Double.pi / 2, accuracy: 1e-14)
        XCTAssertTrue(acos.values[2].isNaN)

        let ln = try context.ln([0, -1, 1])
        XCTAssertEqual(ln.values[0], -.infinity)
        XCTAssertTrue(ln.values[1].isNaN)
        XCTAssertEqual(ln.values[2], 0)
        XCTAssertEqual(try context.exp([1000]).values, [.infinity])

        var stream = try context.openDIV([4], [2])
        XCTAssertEqual(try stream.peek(-1, 0), -.infinity)
        XCTAssertEqual(stream.value, 2)
        XCTAssertTrue(try stream.update(0, 0).isNaN)
        XCTAssertEqual(try stream.update(6, 2), 3)
    }

    func testPriceTransformsUseOnlyTheirDeclaredComponents() throws {
        let median = try context.medprice(high: [9, 11, 55], low: [3, 7], range: 1...1)
        XCTAssertEqual(median.outputOffset, 1)
        XCTAssertEqual(median.values, [9])
        let weighted = try context.wclprice(high: [9], low: [3], close: [7])
        XCTAssertEqual(weighted.values, [6.5])
        let average = try context.avgprice(open: [1], high: [9], low: [3], close: [7])
        XCTAssertEqual(average.values, [5])
        XCTAssertEqual(context.metadata(for: "MEDPRICE")?.inputs.map(\.name), ["inHigh", "inLow"])
        XCTAssertEqual(context.metadata(for: "WCLPRICE")?.inputs.map(\.name), ["inHigh", "inLow", "inClose"])
    }
}

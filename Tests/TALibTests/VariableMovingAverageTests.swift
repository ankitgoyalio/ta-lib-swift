import TALib
import Testing

@Test func variableMovingAverageClampsAndTruncatesEachPeriod() throws {
    let context = CalculationContext()
    let prices = [2.0, 4, 8, 16, 32, 64, 128]
    let periods = [1.0, 1, 2.8, 1, 1e100, -1e100, 2.2]
    let expected = [6.0, 16, 56.0 / 3, 64, 96]
    let batch = try context.mavp(prices, periods: periods, minPeriod: 1, maxPeriod: 3)
    #expect(batch.outputOffset == 2)
    #expect(batch.values == expected)

    let opened = try context.openMAVPAndFill(history: prices, periods: periods, minPeriod: 1, maxPeriod: 3)
    #expect(opened.result.values == expected)
    var stream = opened.stream
    var copy = stream
    #expect(try stream.peek(256, periods: 3) == 448.0 / 3)
    #expect(throws: CalculationError.nonFiniteInput(series: "inPeriods", index: 7)) {
        try stream.update(256, periods: .nan)
    }
    #expect(try stream.update(256, periods: 3) == 448.0 / 3)
    #expect(try copy.update(256, periods: 1) == 256)
}

@Test func variableMovingAverageRejectsInvertedBoundsBeforeUsingHistory() throws {
    let context = CalculationContext()
    #expect(throws: CalculationError.invalidParameter(name: "optInMinPeriod")) {
        try context.mavpLookback(minPeriod: 5, maxPeriod: 2)
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInMinPeriod")) {
        try context.mavp([], periods: [], minPeriod: 5, maxPeriod: 2)
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInMinPeriod")) {
        try context.openMAVP(history: [], periods: [], minPeriod: 5, maxPeriod: 2)
    }
}

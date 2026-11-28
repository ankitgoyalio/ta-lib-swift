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

@Test func variableMovingAverageFillMatchesTheFixedBatchAnchorAcrossTypes() throws {
    // The pinned MAVP stream/grouping assertions keep each period's seed
    // anchored to the first possible MAVP output, even if it is selected later.
    let context = CalculationContext(stabilization: [
        .ema: try Stabilization(bars: 2), .kama: try Stabilization(bars: 3),
        .mama: try Stabilization(bars: 1), .rma: try Stabilization(bars: 2),
        .t3: try Stabilization(bars: 3), .vidya: try Stabilization(bars: 2),
    ])
    let prices = upstreamDailyClose
    for type in MovingAverageType.allCases {
        for maxPeriod in [5, 16] {
            let periods = prices.indices.map { index in
                [1.25, Double(maxPeriod) - 0.25, 1e100, -1e100, 3.75][index % 5]
            }
            let batch = try context.mavp(prices, periods: periods, minPeriod: 1, maxPeriod: maxPeriod, maType: type)
            let filled = try context.openMAVPAndFill(
                history: prices, periods: periods, minPeriod: 1, maxPeriod: maxPeriod, maType: type
            )
            #expect(filled.result.outputOffset == batch.outputOffset, "\(type), max \(maxPeriod)")
            #expect(filled.result.values.map(\.bitPattern) == batch.values.map(\.bitPattern), "\(type), max \(maxPeriod)")
        }
    }
}

@Test func disabledVariableMovingAverageHandlesTheFullPeriodBand() throws {
    // Widest-band identity regression from test_mavp.c.
    let context = CalculationContext()
    let prices = [3.0, -0.0, 2.5, 4, 2]
    let periods = [10_000.0, 1e100, 5_000.75, -1e100, 1]
    let result = try context.mavp(prices, periods: periods, minPeriod: 1, maxPeriod: 10_000, maType: .disabled)
    #expect(result.outputOffset == 0)
    #expect(result.values.map(\.bitPattern) == prices.map(\.bitPattern))
    var stream = try context.openMAVP(history: prices, periods: periods, minPeriod: 1, maxPeriod: 10_000, maType: .disabled)
    #expect(try stream.update(-0.0, periods: 9_999.2).bitPattern == (-0.0).bitPattern)
    #expect(stream.outputRange == 0...5)
}

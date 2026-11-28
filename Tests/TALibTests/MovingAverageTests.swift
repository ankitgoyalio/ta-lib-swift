import TALib
import Testing

@Test func movingAverageIdentityPreservesTheRequestedRangeAndSignedZero() throws {
    let context = CalculationContext()
    let input = [5.0, -0.0, 3.0, 2.0]
    let disabled = try context.ma(input, period: 30, maType: .disabled, range: 1...2)
    #expect(disabled.outputOffset == 1)
    #expect(disabled.values.map(\.bitPattern) == [-0.0, 3.0].map(\.bitPattern))
    #expect(try context.maLookback(period: 1, maType: .mama) == 0)
    let filled = try context.openMAAndFill(history: input, period: 1, maType: .mama)
    #expect(filled.result.values.map(\.bitPattern) == input.map(\.bitPattern))
    #expect(try filled.stream.peek(-0.0).bitPattern == (-0.0).bitPattern)
}

@Test func movingAverageDispatchUsesChildAlignmentAndPinnedEnumValues() throws {
    let configuration = CalculationContext(stabilization: [.ema: try Stabilization(bars: 2)])
    let prices = (1...40).map(Double.init)
    let typed = try configuration.ma(prices, period: 3, maType: .dema, range: 10...12)
    #expect(typed.outputOffset == 10)
    #expect(try configuration.maLookback(period: 3, maType: .dema) == 8)
    #expect(typed.values == [11, 12, 13])

    let dynamic = try configuration.calculate(
        "MA", inputs: ["inReal": .real(prices)],
        parameters: ["optInTimePeriod": .integer(3), "optInMAType": .integer(3)], range: 10...12
    )
    #expect(dynamic.outputOffset == 10)
    #expect(dynamic.values["outReal"] == .real([11, 12, 13]))
    #expect(throws: CalculationError.invalidParameter(name: "optInMAType")) {
        try configuration.calculate(
            "MA", inputs: ["inReal": .real(prices)], parameters: ["optInMAType": .integer(16)]
        )
    }

    let options = configuration.metadata(for: "MA")?.parameters
    guard case let .integerList(choices) = options?.last?.bounds else {
        Issue.record("MA needs a discrete list of moving-average choices")
        return
    }
    #expect(choices.map(\.value) == MovingAverageType.allCases.map(\.rawValue))
    #expect(try configuration.ma(prices, period: 2, maType: .default).values.first == 1.5)
}

@Test func movingAveragesMatchPinnedReferenceHistory() throws {
    // Published rows from the pinned test_ma.c.
    let context = CalculationContext()
    let prices = upstreamDailyClose
    let cases: [(type: MovingAverageType, period: Int, offset: Int, first: Double, last: Double)] = [
        (.t3, 5, 24, 85.73, 108.88),
        (.trima, 10, 9, 93.6043, 109.1407),
        (.trima, 9, 8, 93.8176, 109.1312),
        (.kama, 10, 10, 92.6575, 109.294),
        (.wma, 30, 29, 88.567, 109.3413),
        (.dema, 14, 26, 83.096, 109.468),
        (.tema, 14, 39, 84.863, 108.419),
        (.mama, 10, 32, 85.3643, 110.1116),
    ]

    let median = zip(upstreamDailyHigh, upstreamDailyLow).map { ($0 + $1) / 2 }
    for (type, period, offset, expectedFirst, expectedLast) in cases {
        let input = type == .mama ? median : prices
        let result = try context.ma(input, period: period, maType: type)
        #expect(result.outputOffset == offset)
        #expect(result.values.count == 252 - offset)
        let first = try #require(result.values.first)
        let last = try #require(result.values.last)
        #expect(abs(first - expectedFirst) < 0.01)
        #expect(abs(last - expectedLast) < 0.01)
    }

    let result = try context.mama(median)
    #expect(result.outputOffset == 32)
    let firstFAMA = try #require(result.values.fama.first)
    let lastFAMA = try #require(result.values.fama.last)
    #expect(abs(firstFAMA - 81.88) < 0.01)
    #expect(abs(lastFAMA - 108.82) < 0.01)

    let short = try context.ma(prices, period: 14, maType: .kama, range: 1...1)
    #expect(short.outputOffset == nil)
    #expect(short.values.isEmpty)
}

@Test func weightedAverageReseedsOnThePinnedInterval() throws {
    // test_wma.c W2/W3 require the re-anchored bar to equal an independent range.
    let prices = upstreamDailyClose
    let context = CalculationContext()
    for period in [2, 4, 14] {
        let reseedBar = (period - 1) + 8 * period - 1
        let result = try context.wma(prices, period: period)
        let ranged = try context.wma(prices, period: period, range: reseedBar...reseedBar)
        #expect(result.values[8 * period - 1].bitPattern == ranged.values[0].bitPattern)
        let opened = try context.openWMA(history: Array(prices.prefix(reseedBar)), period: period)
        #expect(try opened.peek(prices[reseedBar]).bitPattern == ranged.values[0].bitPattern)
    }
}

@Test func runningMovingAverageMatchesAverageTrueRangeBitForBit() throws {
    // Differential invariant from the pinned test_rma.c.
    let context = CalculationContext(stabilization: [
        .rma: try Stabilization(bars: 3), .atr: try Stabilization(bars: 3),
    ])
    let high = upstreamDailyHigh
    let low = upstreamDailyLow
    let close = upstreamDailyClose
    let range = try context.trange(high: high, low: low, close: close)
    for period in [2, 5, 14, 30] {
        let average = try context.rma(range.values, period: period)
        let atr = try context.atr(high: high, low: low, close: close, period: period)
        #expect(try #require(average.outputOffset) + #require(range.outputOffset) == atr.outputOffset)
        #expect(average.values.map(\.bitPattern) == atr.values.map(\.bitPattern))
    }
}

@Test func onePeriodTriangularAverageUsesThePinnedZeroSign() throws {
    let context = CalculationContext()
    let prices = [-0.0, 4, -0.0]
    let trima = try context.trima(prices, period: 1)
    #expect(trima.values.map(\.bitPattern) == [0.0, 4, 0.0].map(\.bitPattern))
    var stream = try context.openTRIMA(history: [-0.0], period: 1)
    #expect(stream.value.bitPattern == 0.0.bitPattern)
    #expect(try stream.peek(-0.0).bitPattern == 0.0.bitPattern)
    #expect(try stream.update(-0.0).bitPattern == 0.0.bitPattern)
    #expect(try context.ma(prices, period: 1, maType: .trima).values[0].bitPattern == (-0.0).bitPattern)
}

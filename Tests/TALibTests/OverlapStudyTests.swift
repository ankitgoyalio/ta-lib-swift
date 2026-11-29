import TALib
import Testing

@Test func ichimokuKeepsSpansAlignedWithTheBarThatComputedThem() throws {
    let context = CalculationContext()
    let high = [4.0, 6, 5, 9, 8]
    let low = [1.0, 2, 3, 4, 5]
    let batch = try context.ichimoku(
        high: high, low: low, tenkanPeriod: 2, kijunPeriod: 3, senkouBPeriod: 2,
        range: 3...4
    )

    #expect(batch.outputOffset == 3)
    #expect(batch.values.tenkanSen == [6, 6.5])
    #expect(batch.values.kijunSen == [5.5, 6])
    #expect(batch.values.senkouSpanA == [5.75, 6.25])
    #expect(batch.values.senkouSpanB == [6, 6.5])
    let shifts = try (0..<4).map {
        try context.ichimokuDisplayShift(outputIndex: $0, tenkanPeriod: 2, kijunPeriod: 3, senkouBPeriod: 2)
    }
    #expect(shifts == [0, 0, 3, 3])
    let metadata = try #require(context.metadata(for: "ICHIMOKU"))
    #expect(metadata.outputs.map(\.supportsDisplayShift) == [false, false, true, true])

    var stream = try context.openICHIMOKU(
        high: Array(high.prefix(4)), low: Array(low.prefix(4)),
        tenkanPeriod: 2, kijunPeriod: 3, senkouBPeriod: 2
    )
    let preview = try stream.peek(high: high[4], low: low[4])
    #expect(preview.senkouSpanA == 6.25)
    #expect(stream.outputRange == 2...3)
    #expect(try stream.update(high: high[4], low: low[4]) == preview)

    let dynamic = try context.calculate(
        "ICHIMOKU", inputs: ["inHigh": .real(high), "inLow": .real(low)],
        parameters: ["optInTenkanPeriod": .integer(2), "optInKijunPeriod": .integer(3),
                     "optInSenkouBPeriod": .integer(2)], range: 3...4
    )
    #expect(dynamic.outputOffset == batch.outputOffset)
    #expect(dynamic.values["outSenkouSpanA"] == .real(batch.values.senkouSpanA))
}

@Test func bollingerBandsAlignAnEarlierMovingAverageWithTheDeviation() throws {
    let context = CalculationContext()
    let prices = (0..<70).map { 20 + Double(($0 * 17) % 29) / 4 }
    let average = try context.ma(prices, period: 40, maType: .mama)
    let deviation = try context.stddev(prices, period: 40)
    let bands = try context.bbands(prices, period: 40, maType: .mama)
    #expect(average.outputOffset == 32)
    #expect(bands.outputOffset == 39)
    #expect(bands.values.realMiddleBand == Array(average.values.dropFirst(7)))
    #expect(bands.values.realUpperBand == zip(bands.values.realMiddleBand, deviation.values).map { $0 + 2 * $1 })
    #expect(bands.values.realLowerBand == zip(bands.values.realMiddleBand, deviation.values).map { $0 - 2 * $1 })

    let ranged = try context.bbands(prices, period: 40, maType: .mama, range: 50...58)
    let rangedAverage = try context.ma(prices, period: 40, maType: .mama, range: 50...58)
    #expect(ranged.outputOffset == 50)
    #expect(ranged.values.realMiddleBand == rangedAverage.values)
}

@Test func trendlineMatchesPinnedDailyHistory() throws {
    let context = CalculationContext()
    let mid = try context.medprice(high: upstreamDailyHigh, low: upstreamDailyLow).values
    let trendline = try context.ht_trendline(mid, range: 0...251)
    #expect(trendline.outputOffset == 63)
    #expect(trendline.values.count == 189)
    // Rounded observations from test_1in_1out.c in the pinned C suite.
    for (index, expected) in [(0, 88.257), (186, 109.69), (187, 110.18), (188, 110.46)] {
        #expect(abs(trendline.values[index] - expected) <= 0.01)
    }
}

@Test func zigZagUsesAbsoluteIndicesAndReversesBeforeExtending() throws {
    let context = CalculationContext()
    // Pinned outside-bar case from test_zigzag.c.
    let high = [100.0, 100.5, 120, 120, 121, 121, 121, 121]
    let low = [100.0, 100, 90, 119, 120, 120, 120, 120]
    let batch = try context.zigzag(high: high, low: low)
    #expect(batch.outputOffset == 1)
    #expect(Array(batch.values.trend.prefix(2)) == [-1, 1])
    #expect(batch.values.zigZag[1] == 120)
    #expect(batch.values.pivotIdx[1] == 2)

    let flat = Array(repeating: 50.0, count: 64)
    let ranged = try context.zigzag(high: flat, low: flat, range: 17...63)
    #expect(ranged.outputOffset == 17)
    #expect(ranged.values.zigZag == Array(repeating: 50, count: 47))
    #expect(ranged.values.trend == Array(repeating: -1, count: 47))
    #expect(ranged.values.pivotIdx == Array(17...63))
}

@Test func zigZagPreservesPinnedSignedZeroExtremaAndLatestPivotIndex() throws {
    let context = CalculationContext()
    let fixtures: [(high: [Double], low: [Double], pivots: [Double], trend: Int)] = [
        ([0, 0, 0], [0, -0.0, 0], [-0.0], -1),
        ([0, 0, -0.0, 0, -0.0, 0], [0, 1, 1, 1, 1, 1], [-0.0, 0, 0, 0], 1),
    ]
    for fixture in fixtures {
        let batch = try context.zigzag(
            high: fixture.high, low: fixture.low, sensitivity: 5, minTrendLength: 2
        )
        let fill = try context.openZIGZAGAndFill(
            high: fixture.high, low: fixture.low, sensitivity: 5, minTrendLength: 2
        )
        for result in [batch, fill.result] {
            #expect(result.outputOffset == 2)
            #expect(result.values.zigZag.map(\.bitPattern) == fixture.pivots.map(\.bitPattern))
            #expect(result.values.pivotIdx == Array(2..<fixture.high.count))
            #expect(result.values.trend == Array(repeating: fixture.trend, count: fixture.pivots.count))
        }
    }
}

@Test func parabolicSARMatchesPinnedWilderFixture() throws {
    let high: [Double] = [
        51.12, 52.35, 52.1, 51.8, 52.1, 52.5, 52.8, 52.5, 53.5, 53.5, 53.8, 54.2,
        53.4, 53.5, 54.4, 55.2, 55.7, 57, 57.5, 58, 57.7, 58, 57.5, 57, 56.7, 57.5,
        56.70, 56, 56.20, 54.80, 55.50, 54.70, 54, 52.50, 51, 51.50, 51.70, 53,
    ]
    let low: [Double] = [
        50, 51.5, 51, 50.5, 51.25, 51.7, 51.85, 51.5, 52.3, 52.5, 53, 53.5, 52.5,
        52.1, 53, 54, 55, 56, 56.5, 57, 56.5, 57.3, 56.7, 56.3, 56.2, 56, 55.50,
        55, 54.90, 54, 54.50, 53.80, 53, 51.50, 50, 50.50, 50.20, 51.50,
    ]
    let context = CalculationContext()
    let result = try context.sar(high: high, low: low)
    let signed = try context.sarext(high: high, low: low)
    #expect(result.outputOffset == 1)
    #expect(result.values.count == 37)
    #expect(signed.values.map { abs($0) } == result.values)
    // Rounded observations from test_sar.c in the pinned C suite.
    for (index, expected) in [(0, 50.0), (1, 50.047), (4, 50.182), (35, 52.93), (36, 50.0)] {
        #expect(abs(result.values[index] - expected) <= 0.01)
    }
}

@Test func overlayPeriodsPreserveIdentityEmptyAndUnstableBehavior() throws {
    let context = CalculationContext()
    let prices = [-0.0, 2, 3, 4, 5]
    let zeroVolume = Array(repeating: 0.0, count: prices.count)
    let identity = try context.vwma(prices, volume: zeroVolume, period: 1)
    #expect(identity.values.map(\.bitPattern) == prices.map(\.bitPattern))
    let undefined = try context.vwma(prices, volume: zeroVolume, period: 2)
    #expect(undefined.outputOffset == 1)
    #expect(undefined.values.allSatisfy { $0.isNaN })
    let reset = try context.vwma(prices, volume: [0.21, 0, 0, 1, 0], period: 2)
    #expect(reset.values[1].isNaN)
    #expect(reset.values[2] == 4)

    let short = try context.ichimoku(high: prices, low: prices)
    #expect(short.outputOffset == nil)
    #expect(short.values.senkouSpanA.isEmpty)
    #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
        try context.frama(high: prices, low: prices, period: 3)
    }

    let automatic = CalculationContext(stabilization: [.atr: .automaticPrecision4])
    let fixed = try CalculationContext(stabilization: [.atr: Stabilization(bars: 7)])
    #expect(try automatic.ckspLookback(period: 10, stopPeriod: 9) ==
        automatic.atrLookback(period: 10) + 16)
    #expect(try fixed.ckspLookback(period: 10, stopPeriod: 9) ==
        fixed.atrLookback(period: 10) + 8)
}

@Test func ichimokuDisplayShiftMatchesThePinnedOutputOrder() throws {
    let context = CalculationContext()
    // The four period triples in test_ichimoku.c exercise each output.
    for (tenkan, kijun, senkouB) in [(9, 26, 52), (3, 5, 7), (2, 2, 2), (40, 100, 30)] {
        let shifts = try (0..<4).map {
            try context.ichimokuDisplayShift(
                outputIndex: $0, tenkanPeriod: tenkan, kijunPeriod: kijun, senkouBPeriod: senkouB
            )
        }
        #expect(shifts == [0, 0, kijun, kijun])
    }
    #expect(throws: CalculationError.invalidOutput(name: "4")) {
        try context.ichimokuDisplayShift(outputIndex: 4)
    }
}

@Test func bollingerStreamSeedsDeviationAtTheLaterMovingAverageOutput() throws {
    let context = CalculationContext()
    let prices = (0..<70).map { 20 + Double(($0 * 17) % 29) / 4 }
    let batch = try context.bbands(prices, period: 5, nbDevUp: 2.5, nbDevDn: 1.5, maType: .dema)
    let filled = try context.openBBANDSAndFill(
        history: prices, period: 5, nbDevUp: 2.5, nbDevDn: 1.5, maType: .dema
    )
    #expect(batch.outputOffset == 8)
    #expect(filled.result == batch)
}

@Test func keltnerChannelsSeedEachChildAtItsOwnLookback() throws {
    let high = Array(upstreamDailyHigh.prefix(100))
    let low = Array(upstreamDailyLow.prefix(100))
    let close = Array(upstreamDailyClose.prefix(100))
    let range = 35...45
    // Unequal settings from the pinned KC composition assertion.
    for (emaBars, atrBars) in [(0, 30), (30, 0)] {
        let context = try CalculationContext(stabilization: [
            .ema: Stabilization(bars: emaBars), .atr: Stabilization(bars: atrBars),
        ])
        let typical = try context.typprice(high: high, low: low, close: close).values
        let middle = try context.ema(typical, period: 5, range: range)
        let atr = try context.atr(high: high, low: low, close: close, period: 3, range: range)
        let channel = try context.kc(high: high, low: low, close: close, period: 5, atrPeriod: 3, range: range)

        #expect(channel.outputOffset == 35)
        #expect(channel.values.realMiddleBand == middle.values)
        #expect(channel.values.realUpperBand == zip(middle.values, atr.values).map { $0 + $1 * 2 })
        #expect(channel.values.realLowerBand == zip(middle.values, atr.values).map { $0 - $1 * 2 })
    }
}

import TALib
import Testing

@Test func squeezeMomentumAlignsItsPriceAndTrueRangeLegs() throws {
    let context = CalculationContext()
    let high = [2.0, 3, 4, 5, 6]
    let low = [0.0, 1, 2, 3, 4]
    let close = [1.0, 2, 3, 4, 5]
    let batch = try context.sqzmom(high: high, low: low, close: close, bBPeriod: 2, kCPeriod: 2)
    #expect(batch.outputOffset == 2)
    #expect(batch.values.momentum == [0.5, 0.5, 0.5])
    #expect(batch.values.squeeze == [3, 3, 3])
    let stream = try context.openSQZMOM(
        high: Array(high.prefix(4)), low: Array(low.prefix(4)), close: Array(close.prefix(4)),
        bBPeriod: 2, kCPeriod: 2
    )
    let next = try stream.peek(high: 6, low: 4, close: 5)
    #expect(next.momentum == batch.values.momentum.last)
    #expect(next.squeeze == batch.values.squeeze.last)
}

@Test(arguments: [(bb: 14, kc: 20), (bb: 40, kc: 5)])
func squeezeMomentumMatchesPinnedCompositionOnAnExplicitRange(periods: (bb: Int, kc: Int)) throws {
    // The independent TA_BBANDS / TRANGE / SMA / MIDPRICE / LINEARREG
    // composition in upstream test_sqzmom.c.
    let context = CalculationContext()
    let high = upstreamDailyHigh
    let low = upstreamDailyLow
    let close = upstreamDailyClose
    let range = 60...125
    let lag = periods.kc - 1
    let stage = (range.lowerBound - lag)...range.upperBound

    let bands = try context.bbands(close, period: periods.bb, range: range).values
    let tr = try context.trange(high: high, low: low, close: close, range: stage).values
    let width = try context.sma(tr, period: periods.kc).values
    let midpoint = try context.midprice(high: high, low: low, period: periods.kc, range: stage).values
    let centre = try context.sma(close, period: periods.kc, range: stage).values
    let residuals = stage.enumerated().map { offset, bar in close[bar] - (midpoint[offset] + centre[offset]) * 0.5 }
    let momentum = try context.linearreg(residuals, period: periods.kc).values
    let levels = width.indices.map { index in
        let upper = bands.realUpperBand[index]
        let lower = bands.realLowerBand[index]
        let middle = centre[index + lag]
        let width = width[index]
        if lower > middle - width && upper < middle + width { return 3 }
        if lower > middle - 1.5 * width && upper < middle + 1.5 * width { return 2 }
        if lower > middle - 2 * width && upper < middle + 2 * width { return 1 }
        if lower < middle - 2 * width && upper > middle + 2 * width { return -1 }
        return 0
    }

    let actual = try context.sqzmom(
        high: high, low: low, close: close, bBPeriod: periods.bb, kCPeriod: periods.kc, range: range
    )
    #expect(actual.outputOffset == range.lowerBound)
    #expect(actual.values.momentum.map(\.bitPattern) == momentum.map(\.bitPattern))
    #expect(actual.values.squeeze == levels)

    let dynamic = try context.calculate(
        "SQZMOM", inputs: ["inHigh": .real(high), "inLow": .real(low), "inClose": .real(close)],
        parameters: ["optInBBPeriod": .integer(periods.bb), "optInKCPeriod": .integer(periods.kc)], range: range
    )
    #expect(dynamic.values["outMomentum"] == .real(momentum))
    #expect(dynamic.values["outSqueeze"] == .integer(levels))
}

@Test func squeezeMomentumRejectsInvertedFactorsEvenWithEmptyInput() {
    let context = CalculationContext()
    #expect(throws: CalculationError.invalidParameter(name: "optInFactorNarrow")) {
        try context.sqzmom(high: [], low: [], close: [], factorNormal: 1, factorNarrow: 1.5)
    }
}

import TALib
import Testing

@Test func connorsRSIMatchesPinnedStreakFixture() throws {
    // The pinned test_crsi.c streak tape exercises reversals, ties, and rank changes.
    let prices = [
        100.0, 99, 101, 102.5, 102.5, 104, 103, 101.5, 101.5, 100.5,
        102, 103.5, 105, 105, 104, 104.5, 103, 103, 104.5, 106,
    ]
    let oracle: [UInt64] = [
        0x405371c71c71c71c, 0x4045082082082081, 0x4051570ea73806e5,
        0x40394f0329161f9b, 0x4028ac8186510688, 0x404f2e5f45e38fe3,
        0x40409a45269149a5, 0x4054573c8f364708, 0x40526eaf705de3b9,
        0x404ed423de31285b, 0x4043d56e5f0ef5e7, 0x4032ac011a38ee57,
        0x4052c750a223ff28, 0x403060a0a2dd0688, 0x40448fc97adbaf4b,
        0x4054f48ec0d8ee2d, 0x4052de784444c755,
    ]
    let context = CalculationContext()
    let batch = try context.crsi(prices, period: 2, streakPeriod: 2, rankPeriod: 2)
    #expect(batch.outputOffset == 3)
    #expect(batch.values.count == oracle.count)
    for (value, bits) in zip(batch.values, oracle) {
        let external = Double(bitPattern: bits)
        #expect(abs(value - external) <= 1e-12 * max(1, abs(external)))
    }
    let expected = batch.values.map(\.bitPattern)

    let opened = try context.openCRSIAndFill(history: Array(prices.prefix(9)), period: 2, streakPeriod: 2, rankPeriod: 2)
    #expect(opened.result.outputOffset == 3)
    #expect(opened.result.values.map(\.bitPattern) == Array(expected.prefix(6)))
    var stream = opened.stream
    for index in 9..<prices.count {
        #expect(try stream.peek(prices[index]).bitPattern == expected[index - 3])
        #expect(try stream.update(prices[index]).bitPattern == expected[index - 3])
    }
}

@Test func kdjUsesStochasticOutputsWithRangedAndDefaultWilderSmoothing() throws {
    let input = (0..<45).map { 10 + Double(($0 * 17) % 13) * 0.3 }
    let high = input.map { $0 + 2 }
    let low = input.map { $0 - 1 }
    let context = CalculationContext()
    let range = 19...40
    let kdj = try context.kdj(high: high, low: low, close: input,
                              slowKMAType: .default, slowDMAType: .default, range: range)
    let stochastic = try context.stoch(high: high, low: low, close: input, fastKPeriod: 9,
                                       slowKMAType: .rma, slowDMAType: .rma, range: range)
    #expect(kdj.outputOffset == range.lowerBound)
    #expect(kdj.outputOffset == stochastic.outputOffset)
    #expect(kdj.values.k.map(\.bitPattern) == stochastic.values.slowK.map(\.bitPattern))
    #expect(kdj.values.d.map(\.bitPattern) == stochastic.values.slowD.map(\.bitPattern))
    let projection = zip(stochastic.values.slowK, stochastic.values.slowD).map { (3 * $0 - 2 * $1).bitPattern }
    #expect(kdj.values.j.map(\.bitPattern) == projection)
}

@Test func macdextMatchesMACDForRangedEMAWithAutomaticStabilization() throws {
    let context = CalculationContext(emaStabilization: .automaticPrecision4)
    let prices = (0..<450).map { 100 + Double(($0 * 17) % 31) * 0.3 }
    let range = 331...403
    let macd = try context.macd(prices, fastPeriod: 21, slowPeriod: 8, signalPeriod: 5, range: range)
    let extended = try context.macdext(prices, fastPeriod: 21, fastMAType: .ema,
                                       slowPeriod: 8, slowMAType: .ema, signalPeriod: 5,
                                       signalMAType: .ema, range: range)
    #expect(extended.outputOffset == macd.outputOffset)
    #expect(extended.values.line.map(\.bitPattern) == macd.values.line.map(\.bitPattern))
    #expect(extended.values.signal.map(\.bitPattern) == macd.values.signal.map(\.bitPattern))
    #expect(extended.values.histogram.map(\.bitPattern) == macd.values.histogram.map(\.bitPattern))
}

@Test func fractalConfirmsAnIntegerPivotBeforeApplyingDisplayShift() throws {
    let context = CalculationContext()
    let high = [2.0, 3, 9, 6, 6, 6]
    let low = [1.0, 2, -3, 3, 3, 3]
    let result = try context.calculate("FRACTAL", inputs: ["inHigh": .real(high), "inLow": .real(low)])
    #expect(result.outputOffset == 4)
    #expect(result.values["outSwingHigh"] == .integer([100, 0]))
    #expect(result.values["outSwingLow"] == .integer([100, 0]))
    #expect(try context.fractalDisplayShift(outputIndex: 0) == -2)
    #expect(try context.fractalDisplayShift(outputIndex: 1) == -2)
}

@Test func elderRayPeriodOneSubtractsTheOriginalSignedClose() throws {
    let context = CalculationContext()
    let prices = [-0.0]
    let batch = try context.eri(high: prices, low: prices, close: prices, period: 1)
    #expect(batch.outputOffset == 0)
    #expect(batch.values.bullPower.map(\.bitPattern) == [0])
    #expect(batch.values.bearPower.map(\.bitPattern) == [0])
    let stream = try context.openERI(high: prices, low: prices, close: prices, period: 1)
    #expect(stream.value.bullPower.bitPattern == 0)
    #expect(stream.value.bearPower.bitPattern == 0)
}

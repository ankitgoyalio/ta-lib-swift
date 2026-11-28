import TALib
import Testing

@Test func onBalanceVolumeAnchorsToTheRangeAndPreservesZeroVolumeUpdates() throws {
    let context = CalculationContext.default
    let prices: [Double] = [8, 9, 8, 8, 10]
    let volume: [Double] = [40, 5, 0, 2, 7]
    let batch = try context.obv(prices, volume: volume, range: 1...4)
    #expect(batch.outputOffset == 1)
    #expect(batch.values == [5, 5, 5, 12])
    let opened = try context.openOBVAndFill(Array(prices.prefix(3)), volume: Array(volume.prefix(3)))
    #expect(opened.result.values == [40, 45, 45])
    var stream = opened.stream
    #expect(try stream.peek(8, volume: 2) == 45)
    #expect(try stream.update(10, volume: 7) == 52)
    #expect(throws: CalculationError.misalignedInput(series: "inVolume", expectedCount: 5, actualCount: 1)) {
        try context.obv(prices, volume: [40])
    }
    #expect(try context.obv(prices, volume: [40, 5], range: 0...1).values == [40, 45])
    #expect(throws: CalculationError.misalignedInput(series: "inVolume", expectedCount: 2, actualCount: 1)) {
        try context.openOBV([8, 9], volume: [40])
    }
}

@Test func vwapStartsAtTheRequestedAnchorAndCarriesForwardAcrossZeroVolume() throws {
    let context = CalculationContext.default
    let prices: [Double] = [100, 6, 12, 36, 20]
    let volume: [Double] = [9, 0, 2, 0, 2]
    let result = try context.vwap(high: prices, low: prices, close: prices, volume: volume, range: 1...4)
    #expect(result.outputOffset == 1)
    #expect(result.values == [0, 12, 12, 16])

    var stream = try context.openVWAP(high: [6], low: [6], close: [6], volume: [0])
    #expect(throws: CalculationError.nonFiniteInput(series: "inVolume", index: 1)) {
        try stream.update(high: 12, low: 12, close: 12, volume: .infinity)
    }
    #expect(stream.outputRange == 0...0)
    #expect(try stream.peek(high: 12, low: 12, close: 12, volume: 2) == 12)
    #expect(stream.value == 0)
    #expect(try stream.update(high: 12, low: 12, close: 12, volume: 2) == 12)
}

@Test func percentageVolumeOscillatorUsesTheSelectedAverageAndSwapsPeriods() throws {
    let context = CalculationContext.default
    let volume: [Double] = [1, 9, 3, 17, 5, 25]
    let ema = try context.pvo(volume: volume, fastPeriod: 2, slowPeriod: 5)
    let swapped = try context.pvo(volume: volume, fastPeriod: 5, slowPeriod: 2, maType: .default)
    let disabled = try context.pvo(volume: volume, fastPeriod: 2, slowPeriod: 5, maType: .disabled)
    #expect(ema.outputOffset == 4)
    #expect(ema.values == swapped.values)
    #expect(disabled.outputOffset == 0)
    #expect(disabled.values == [0, 0, 0, 0, 0, 0])
    #expect(try context.pvoDisplayShift(fastPeriod: 2, slowPeriod: 5, maType: .wma) == 0)

    for type in [MovingAverageType.sma, .ema, .wma, .trima, .hma] {
        let lookback = try context.pvoLookback(fastPeriod: 2, slowPeriod: 5, maType: type)
        let zeros = Array(repeating: 0.0, count: lookback + 1)
        let opened = try context.openPVOAndFill(volume: zeros, fastPeriod: 2, slowPeriod: 5, maType: type)
        #expect(opened.result.outputOffset == lookback)
        #expect(opened.result.values == [0])
        #expect(try opened.stream.peek(volume: 0) == 0)
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInMAType")) {
        try context.calculate("PVO", inputs: ["inVolume": .real(volume)], parameters: ["optInMAType": .integer(500)])
    }
}

@Test func cumulativeVolumeIndicatorsUseTheReferencePriceAndVolumeGuards() throws {
    let context = CalculationContext.default
    let close: [Double] = [10, 20, 0, 10, 20]
    let volume: [Double] = [10, 5, 4, 3, 6]
    #expect(try context.nvi(close: close, volume: volume).values == [1000, 2000, 0, 0, 0])
    #expect(try context.pvi(close: close, volume: volume).values == [1000, 1000, 1000, 1000, 2000])
    #expect(try context.pvt(close: close, volume: volume).values == [0, 5, 1, 1, 7])
    #expect(try context.marketfi(high: [3, 4, 5], low: [1, 2, 3], volume: [2, 0, 4]).values == [1, 0, 0.5])
    #expect(try context.ad(high: [4, 2, 3], low: [2, 2, 1], close: [4, 1, 1], volume: [2, 4, 1]).values == [2, 2, 1])
}

@Test func rollingVolumeIndicatorsFollowTheirOwnZeroVolumeRules() throws {
    let context = CalculationContext.default
    let high: [Double] = [3, 5, 7, 7]
    let low: [Double] = [1, 3, 5, 7]
    let volume: [Double] = [2, 2, 0, 0]
    let emv = try context.emv(high: high, low: low, volume: volume, period: 2, volumeDivisor: 1)
    #expect(emv.outputOffset == 2)
    #expect(emv.values == [1, 0])
    let cmf = try context.openCMFAndFill(high: high, low: low, close: high, volume: volume, period: 2)
    #expect(cmf.result.outputOffset == 1)
    #expect(cmf.result.values == [1, 1, 0])
    #expect(try cmf.stream.peek(high: 7, low: 5, close: 5, volume: 8) == -1)

    let rvol = try context.rvol(volume: [1, 3, 0, 0, 4, 0], period: 2)
    #expect(rvol.outputOffset == 2)
    #expect(rvol.values == [0, 0, .infinity, 0])
    #expect(try context.openRVOL(volume: [0, 0, 0], period: 2).value.isNaN)
}

@Test func forceIndexPeriodOneKeepsNegativeZeroAndLongerPeriodsSmoothTheForce() throws {
    let context = CalculationContext.default
    let close: [Double] = [4, 6, 5, 8]
    let volume: [Double] = [1, 2, 0, 4]
    let raw = try context.efi(close: close, volume: volume, period: 1)
    #expect(raw.outputOffset == 1)
    #expect(raw.values.map(\.bitPattern) == [4.0, -0.0, 12.0].map(\.bitPattern))
    let opened = try context.openEFIAndFill(close: close, volume: volume, period: 2)
    #expect(opened.result.outputOffset == 2)
    #expect(opened.result.values.first == 2)
    #expect(abs(opened.stream.value - 8.666666666666666) < 1e-14)
}

@Test func klingerVolumeOscillatorKeepsTrendOnThePinnedTieSeries() throws {
    // The pinned test_kvo_tie series changes range even when H+L+C ties.
    let bars = 0..<72
    let close = bars.map { index in
        index.isMultiple(of: 3) ? 300.0 : 300.0 + (index / 12 % 2 == 0 ? -3 : 3)
    }
    let high = bars.map { close[$0] + Double(1 + $0 % 5) }
    let low = bars.map { close[$0] - Double(1 + $0 % 5) }
    let volume = bars.map { 1000.0 + 17 * Double($0 % 7) }
    let context = CalculationContext.default
    let result = try context.kvo(high: high, low: low, close: close, volume: volume,
                                 fastPeriod: 5, slowPeriod: 11, signalPeriod: 3)
    #expect(result.outputOffset == 11)
    #expect(result.values.kvo.count == 61)
    #expect(abs(result.values.kvo[0] + 7824.355571948191) < 1e-10)
    #expect(abs(result.values.signal[1] + 141.04069716360337) < 1e-10)
    let named = try context.calculate(
        "KVO", inputs: ["inHigh": .real(high), "inLow": .real(low), "inClose": .real(close), "inVolume": .real(volume)],
        parameters: ["optInFastPeriod": .integer(5), "optInSlowPeriod": .integer(11), "optInSignalPeriod": .integer(3)]
    )
    #expect(named.outputOffset == result.outputOffset)
    #expect(named.values == ["outKVO": .real(result.values.kvo), "outKVOSignal": .real(result.values.signal)])
    #expect(context.metadata(for: "KVO")?.outputs.map(\.name) == ["outKVO", "outKVOSignal"])

    let fixed = CalculationContext(emaStabilization: try Stabilization(bars: 7))
    #expect(try fixed.kvoLookback(fastPeriod: 5, slowPeriod: 11, signalPeriod: 3) == 18)
    #expect(try fixed.adoscLookback(fastPeriod: 2, slowPeriod: 5) == 11)
    let forward = try context.adosc(high: high, low: low, close: high, volume: volume, fastPeriod: 3, slowPeriod: 5)
    let reversed = try context.adosc(high: high, low: low, close: high, volume: volume, fastPeriod: 5, slowPeriod: 3)
    #expect(forward.values == reversed.values.map { -$0 })
}

@Test func percentageVolumeOscillatorMatchesPinnedBatchAndStreamForEveryAverage() throws {
    // TA_PVO(2, 95) and TA_PVO_OpenAndFill through bar 54, followed by
    // Peek and Update at bar 55, from the pinned C library.
    let expected: [(type: MovingAverageType, lookback: Int, first: Double, next: Double)] = [
        (.sma,       4,  0x1.4de3295dd7d0ap+5,  0),
        (.ema,       4,  0x1.f0661dc8afdd5p+1, -0x1.7c16e90e2421cp+6),
        (.wma,       4,  0x1.141414141413ep+3,  0),
        (.dema,      8, -0x1.c53bbff665a8ep+1, -0x1.6cfbde4fae255p+6),
        (.tema,     12,  0x1.4a52c86bafdbdp+3, -0x1.89532c4b0a94bp+5),
        (.trima,     4,  0x1.0d65f0ec014fcp+5,  0),
        (.kama,      5,  0x1.48d8d586e050ap+7, -0x1.762195197fcfap+5),
        (.mama,     32,  0,                    0),
        (.t3,       24,  0x1.287525da6e567p+3, -0x1.5e4ed5ecc2afbp+6),
        (.hma,       5,  0x1.7e3f55d11a594p+5,  0),
        (.disabled,  0,  0,                    0),
        (.default,   4,  0x1.f0661dc8afdd5p+1, -0x1.7c16e90e2421cp+6),
        (.zlema,     6,  0,                   -0x1.9p+6),
        (.rma,       4,  0x1.b93e535d0e18fp+0, -0x1.524a26c29756ap+6),
        (.vidya,     4,  0x1.5997729fadc2ap+4,  0x1.33747ee478c7cp+5),
        (.alma,      4,  0x1.5a49a1ba65885p+4,  0),
    ]
    let context = CalculationContext.default
    let volume = (0..<96).map { (45..<64).contains($0) ? 0 : Double(($0 * 13) % 41) + 0.25 }
    for row in expected {
        let lookback = try context.pvoLookback(fastPeriod: 3, slowPeriod: 5, maType: row.type)
        #expect(lookback == row.lookback)
        let result = try context.pvo(volume: volume, fastPeriod: 3, slowPeriod: 5, maType: row.type, range: 2...95)
        #expect(result.outputOffset == max(2, lookback))
        #expect(result.values.first?.bitPattern == row.first.bitPattern, "Batch MA \(row.type)")
        let history = Array(volume.prefix(55))
        let opened = try context.openPVOAndFill(volume: history, fastPeriod: 3, slowPeriod: 5, maType: row.type)
        #expect(opened.result.outputOffset == lookback)
        #expect(opened.result.values.count == history.count - lookback)
        var stream = opened.stream
        #expect(try stream.peek(volume: volume[55]).bitPattern == row.next.bitPattern, "Peek MA \(row.type)")
        #expect(try stream.update(volume: volume[55]).bitPattern == row.next.bitPattern, "Update MA \(row.type)")
    }
}

@Test func volumeOscillatorsMatchPinnedAutomaticStabilizationLookbacks() throws {
    let precision4 = CalculationContext(emaStabilization: .automaticPrecision4)
    let precision8 = CalculationContext(emaStabilization: .automaticPrecision8)
    #expect(try precision4.adoscLookback(fastPeriod: 2, slowPeriod: 5) == 34)
    #expect(try precision8.adoscLookback(fastPeriod: 2, slowPeriod: 5) == 57)
    #expect(try precision4.kvoLookback(fastPeriod: 5, slowPeriod: 11, signalPeriod: 3) == 127)
    #expect(try precision8.kvoLookback(fastPeriod: 5, slowPeriod: 11, signalPeriod: 3) == 193)
}

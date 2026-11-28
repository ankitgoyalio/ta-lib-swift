import TALib
import Testing

@Test func averageDayRangeAlignsWithTheRequestedPrices() throws {
    let context = CalculationContext.default
    let high: [Double] = [5, 10, 7, 11]
    let low: [Double] = [4, 6, 5, 5]
    let result = try context.adr(high: high, low: low, period: 2, range: 2...3)
    #expect(result.outputOffset == 2)
    #expect(result.values == [3, 4])
    let opened = try context.openADRAndFill(high: Array(high.prefix(3)), low: Array(low.prefix(3)), period: 2)
    #expect(opened.result.outputOffset == 1)
    #expect(opened.result.values == [2.5, 3])
    var stream = opened.stream
    #expect(try stream.peek(high: 11, low: 5) == 4)
    #expect(try stream.update(high: 11, low: 5) == 4)
}

@Test func bandWidthAndPercentBUseRoundedBandsAndTheirOwnZeroGuards() throws {
    let context = CalculationContext.default
    let prices: [Double] = [1, 3, 5, 7, 9]
    let width = try context.bbw(prices, period: 2, nbDevUp: 1, nbDevDn: 2, range: 2...3)
    let position = try context.percentb(prices, period: 2, nbDevUp: 1, nbDevDn: 2, range: 2...3)
    #expect(width.outputOffset == 2)
    #expect(width.values == [75, 50])
    #expect(position.outputOffset == 2)
    #expect(position.values == [1, 1])

    #expect(try context.bbw([1, -1], period: 2).values == [0])
    #expect(try context.percentb([1, 3], period: 2, nbDevUp: 0, nbDevDn: 0).values == [0.5])
    #expect(try context.bbwLookback() == 19)
    #expect(try context.percentbLookback() == 19)
    #expect(try context.bbwDisplayShift(period: 2, maType: .dema) == 0)
    #expect(try context.percentbDisplayShift(period: 2, maType: .dema) == 0)
    let dynamic = try context.calculate(
        "PERCENTB", inputs: ["inReal": .real(prices)],
        parameters: ["optInTimePeriod": .integer(2), "optInNbDevUp": .real(1), "optInNbDevDn": .real(2)],
        range: 2...3
    )
    #expect(dynamic.outputOffset == position.outputOffset)
    #expect(dynamic.values["outReal"] == .real(position.values))
    #expect(throws: CalculationError.invalidParameter(name: "optInMAType")) {
        try context.calculate("BBW", inputs: ["inReal": .real(prices)], parameters: ["optInMAType": .integer(500)])
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInNbDevDn")) {
        try context.bbwLookback(nbDevDn: .infinity)
    }
    #expect(throws: CalculationError.invalidParameter(name: "optInTimePeriod")) {
        try context.percentbLookback(period: 1)
    }
}

@Test func bandMeasuresHonorMovingAverageHistoryBeyondTheDeviationWindow() throws {
    let context = CalculationContext.default
    let prices: [Double] = [1, 7, 2, 8, 3, 9, 4, 10]
    let period = 3
    let lookback = try context.bbandsLookback(period: period, maType: .dema)
    #expect(lookback == 4)
    #expect(try context.bbwLookback(period: period, maType: .dema) == lookback)
    #expect(try context.percentbLookback(period: period, maType: .dema) == lookback)

    let width = try context.bbw(prices, period: period, maType: .dema, range: 5...6)
    let position = try context.percentb(prices, period: period, maType: .dema, range: 5...6)
    #expect(width.outputOffset == 5)
    #expect(position.outputOffset == 5)
    let bands = try context.bbands(prices, period: period, maType: .dema, range: 5...6).values
    #expect(width.values == (0..<2).map {
        (bands.realUpperBand[$0] - bands.realLowerBand[$0]) / bands.realMiddleBand[$0] * 100
    })
    #expect(position.values == (0..<2).map {
        (prices[5 + $0] - bands.realLowerBand[$0]) / (bands.realUpperBand[$0] - bands.realLowerBand[$0])
    })

    let history = Array(prices.prefix(6))
    let opened = try context.openPERCENTBAndFill(history: history, period: period, maType: .dema)
    #expect(opened.result.outputOffset == lookback)
    #expect(opened.result.values.count == 2)
    var stream = opened.stream
    let forming = try stream.peek(4)
    #expect(try stream.peek(4) == forming)
    #expect(try stream.update(4) == forming)
}

@Test func chaikinVolatilityUsesTheLaggedSmoothedSpreadAndAnExactZeroGuard() throws {
    let context = CalculationContext.default
    let high: [Double] = [0, 0, 0, 4, 8]
    let low = Array(repeating: 0.0, count: high.count)
    let result = try context.cvi(high: high, low: low, period: 3, rocPeriod: 1)
    #expect(result.outputOffset == 3)
    #expect(result.values == [0, 150])

    let history = try context.openCVIAndFill(
        high: high.map { $0 * 1e-20 }, low: low, period: 3, rocPeriod: 1
    )
    #expect(history.result.outputOffset == 3)
    #expect(history.result.values[0] == 0)
    #expect(abs(history.result.values[1] - 150) < 1e-12)
}

@Test func massIndexSeedsBothAveragesAfterTheirOwnStabilization() throws {
    let context = CalculationContext(stabilization: [.ema: try Stabilization(bars: 2)])
    let high: [Double] = [4, 2, 4, 8, 6, 8, 4, 3, 6, 7, 4, 7]
    let low = Array(repeating: 0.0, count: high.count)
    let lookback = try context.massiLookback(fastPeriod: 3, slowPeriod: 2)
    #expect(lookback == 9)
    let flat = try context.openMASSIAndFill(high: high, low: high, fastPeriod: 3, slowPeriod: 2)
    #expect(flat.result.outputOffset == 9)
    #expect(flat.result.values == [2, 2, 2])

    let start = 10
    let result = try context.massi(high: high, low: low, fastPeriod: 3, slowPeriod: 2, range: start...11)
    #expect(result.outputOffset == start)
    // Hexadecimal literals preserve the pinned C results with EMA stabilization set to two bars.
    #expect(result.values == [0x1.01b8aaf7ec5e4p+1, 0x1.004293e6bf049p+1])

    let cvi = try context.cvi(high: high, low: low, period: 3, rocPeriod: 2, range: 8...11)
    #expect(cvi.outputOffset == 8)
    #expect(cvi.values == [
        -0x1.b45d1745d1745p+2, 0x1.552d2d2d2d2d3p+5,
        -0x1.d44aed44aed44p+0, -0x1.8be054741fab9p-1,
    ])
}

@Test func rogersSatchellRebuildsQuietWindowsAndScalesAfterTheRoot() throws {
    let context = CalculationContext.default
    let opened = try context.openROGERSSATCHELLAndFill(
        open: [2, 2], high: [4, 2], low: [1, 2], close: [2, 2], period: 2, annualization: 4
    )
    #expect(opened.result.outputOffset == 1)
    #expect(abs(opened.result.values[0] - 1.3862943611198906) < 1e-15)
    var stream = opened.stream
    #expect(try stream.peek(open: 0, high: 2, low: 1, close: 2) == 0)
    #expect(try stream.update(open: 2, high: 2, low: 2, close: 2) == 0)
    #expect(try context.rogerssatchell(
        open: [1], high: [2], low: [2], close: [4], period: 1, annualization: 1
    ).values == [0])
}

@Test func relativeVolatilityClassifiesTiesAndRefinesTwoIndependentPriceLegs() throws {
    let context = CalculationContext.default
    let high: [Double] = [2, 4, 4, 2]
    let low = [1.0, 1, 1, 1]
    let rvi = try context.rvi(high, period: 1, stdDevPeriod: 2)
    #expect(rvi.outputOffset == 1)
    #expect(rvi.values == [100, 50, 0])

    let opened = try context.openRVIRAndFill(high: high, low: low, period: 1, stdDevPeriod: 2)
    #expect(opened.result.outputOffset == 1)
    #expect(opened.result.values == [75, 50, 25])
    var stream = opened.stream
    #expect(throws: CalculationError.nonFiniteInput(series: "inLow", index: 4)) {
        try stream.update(high: 4, low: .nan)
    }
    #expect(stream.value == 25)
    #expect(try stream.peek(high: 4, low: 2) == 100)
    #expect(try stream.update(high: 4, low: 2) == 100)
}

@Test func refinedRelativeVolatilityInheritsRVIStabilization() throws {
    let context = CalculationContext(stabilization: [.rvi: try Stabilization(bars: 2)])
    let prices: [Double] = [2, 4, 2, 2, 4]
    #expect(try context.rviLookback(period: 2, stdDevPeriod: 2) == 4)
    #expect(try context.rvirLookback(period: 2, stdDevPeriod: 2) == 4)
    let result = try context.rvir(high: prices, low: prices, period: 2, stdDevPeriod: 2, range: 1...4)
    #expect(result.outputOffset == 4)
    #expect(result.values == [100 * (0.625 / 0.75)])
}

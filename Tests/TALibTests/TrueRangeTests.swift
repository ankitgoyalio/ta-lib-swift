import TALib
import Testing

@Test func trueRangeAndAverageTrueRangePreserveAlignmentAndGaps() throws {
    let context = CalculationContext.default
    let high: [Double] = [10, 14, 12, 13, 11]
    let low: [Double] = [8, 12, 10, 11, 9]
    let close: [Double] = [9, 13, 11, 12, 10]

    let ranges = try context.trange(high: high, low: low, close: close, range: 2...4)
    #expect(ranges.outputOffset == 2)
    #expect(ranges.values == [3, 2, 3])
    let atr = try context.openATRAndFill(high: high, low: low, close: close, period: 2)
    #expect(atr.result.outputOffset == 2)
    #expect(atr.result.values == [4, 3, 3])
    var stream = atr.stream
    #expect(try stream.peek(high: 16, low: 14, close: 15) == 4.5)
    #expect(try stream.update(high: 13, low: 11, close: 12) == 3)
}

@Test func normalizedTrueRangeUsesItsOwnStabilizationAndKeepsPeriodOneUnscaled() throws {
    let context = CalculationContext(stabilization: [.natr: .automaticPrecision4])
    #expect(try context.natrLookback(period: 2) == 22)
    #expect(try context.atrLookback(period: 2) == 2)
    let high: [Double] = [10, 14, 12, 13]
    let low: [Double] = [8, 12, 10, 11]
    let close: [Double] = [9, 13, 0, 12]
    let raw = try context.openNATRAndFill(high: high, low: low, close: close, period: 1)
    #expect(raw.result.values == [5, 3, 13])
    let normalized = try CalculationContext.default.natr(high: high, low: low, close: close, period: 2)
    #expect(normalized.values == [0, (8.5 / 12) * 100])
}

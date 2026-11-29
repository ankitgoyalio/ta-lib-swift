import TALib
import Testing

@Test func dpoDisplayShiftIsIndependentOfOutputOffset() throws {
    let context = CalculationContext()
    let prices = [2.0, 4, 8, 16, 32]
    #expect(try context.dpoLookback(period: 2) == 2)
    #expect(try context.dpoDisplayShift(period: 2) == -2)
    let batch = try context.dpo(prices, period: 2, range: 3...4)
    #expect(batch.outputOffset == 3)
    #expect(batch.values == [-8, -16])
    var stream = try context.openDPO(history: Array(prices.prefix(3)), period: 2)
    #expect(try stream.peek(16) == -8)
    #expect(try stream.update(16) == -8)
    #expect(try stream.update(32) == -16)
}

@Test(arguments: [2, 3, 4, 5, 6, 20, 21, 100])
func dpoUsesThePinnedSMASeedForRangedBatches(period: Int) throws {
    let prices = (0..<140).map { 1.25 + Double(($0 * 17) % 31) * 0.1 }
    let context = CalculationContext()
    let range = 108...132
    let displacement = period / 2 + 1
    let average = try context.sma(prices, period: period, range: range)
    let dpo = try context.dpo(prices, period: period, range: range)
    #expect(dpo.outputOffset == average.outputOffset)
    let expected = zip(range, average.values).map { (prices[$0 - displacement] - $1).bitPattern }
    #expect(dpo.values.map(\.bitPattern) == expected)
}

import TALib
import Testing

@Test func rsiUsesNeutralValueForFlatHistoryAndRetainsSmallChanges() throws {
    let context = CalculationContext()
    let prices = [Double](repeating: 1e-20, count: 5)
    let batch = try context.rsi(prices, period: 2)
    #expect(batch.outputOffset == 2)
    #expect(batch.values == [50, 50, 50])

    var stream = try context.openRSI(history: prices, period: 2)
    #expect(stream.value == 50)
    #expect(try stream.peek(2e-20) == 100)
    #expect(try stream.update(0) == 0)
}
